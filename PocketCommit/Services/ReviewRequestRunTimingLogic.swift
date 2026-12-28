import Foundation

// MARK: - PR 请求审查者

/// GET /pulls/{n}/requested_reviewers 的返回：个人与团队分开。
struct RequestedReviewers: Codable, Hashable {
    let users: [GitHubUser]
    let teams: [RequestedTeam]

    struct RequestedTeam: Codable, Identifiable, Hashable {
        let id: Int
        let name: String
        let slug: String
        let description: String?
        let privacy: String?
    }
}

enum ReviewRequestLogic {
    /// 能不能请求某人审查：不能请求 PR 作者本人（GitHub 422），
    /// 已经在待审查名单里的不用重复请求，大小写不敏感。
    static func canRequest(login: String, authorLogin: String?,
                           alreadyRequested: [String]) -> Bool {
        let target = login.trimmingCharacters(in: .whitespaces)
        guard !target.isEmpty else { return false }
        if let authorLogin,
           target.caseInsensitiveCompare(authorLogin) == .orderedSame {
            return false
        }
        return !alreadyRequested.contains {
            $0.caseInsensitiveCompare(target) == .orderedSame
        }
    }

    /// 从协作者里筛出可请求的人：去掉作者与已请求，按 login 排序去重。
    static func candidates(collaborators: [Collaborator], authorLogin: String?,
                           alreadyRequested: [String]) -> [Collaborator] {
        var seen = Set<String>()
        return collaborators
            .filter { canRequest(login: $0.login, authorLogin: authorLogin,
                                 alreadyRequested: alreadyRequested) }
            .filter { seen.insert($0.login.lowercased()).inserted }
            .sorted { $0.login.caseInsensitiveCompare($1.login) == .orderedAscending }
    }

    /// 手输用户名校验：GitHub 用户名规则的宽松版（字母数字与连字符，
    /// 不以连字符开头结尾、无连续连字符、1-39 字符）。
    static func isValidUsername(_ raw: String) -> Bool {
        let name = raw.trimmingCharacters(in: .whitespaces)
        guard (1...39).contains(name.count),
              !name.hasPrefix("-"), !name.hasSuffix("-"),
              !name.contains("--") else { return false }
        return name.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" }
            && name.allSatisfy { $0.isASCII }
    }

    /// 团队 slug 校验：小写字母数字与连字符（GitHub slug 规则）。
    static func isValidTeamSlug(_ raw: String) -> Bool {
        let slug = raw.trimmingCharacters(in: .whitespaces)
        guard !slug.isEmpty, slug.count <= 100,
              !slug.hasPrefix("-"), !slug.hasSuffix("-") else { return false }
        return slug.allSatisfy {
            ($0.isLowercase && $0.isLetter) || $0.isNumber || $0 == "-"
        } && slug.allSatisfy { $0.isASCII }
    }
}

// MARK: - Actions 运行耗时

/// 一次运行的时间拆解：排队等待与真正执行分开算。
/// GitHub 不直接给排队时长，用「第一个 job 开始 - 运行创建」近似；
/// 没有 job 开始时间时排队为 nil，不编造。
struct RunTiming: Equatable {
    let queueSeconds: TimeInterval?
    let executionSeconds: TimeInterval?
    let totalSeconds: TimeInterval?
    /// 最慢的 job（名字与秒数），并列取先出现的。
    let slowestJobName: String?
    let slowestJobSeconds: TimeInterval?
    /// 最慢的 step（job 名 · step 名与秒数）。
    let slowestStepName: String?
    let slowestStepSeconds: TimeInterval?
    /// 已完成 job 的执行秒数合计（并行 job 会重复计，只作工作量参考）。
    let summedJobSeconds: TimeInterval
}

enum RunTimingLogic {
    static func duration(start: Date?, end: Date?, now: Date) -> TimeInterval? {
        guard let start else { return nil }
        let finish = end ?? now
        let seconds = finish.timeIntervalSince(start)
        return seconds >= 0 ? seconds : nil
    }

    static func timing(run: WorkflowRun, jobs: [WorkflowJob],
                       now: Date = Date()) -> RunTiming {
        let firstStart = jobs.compactMap(\.startedAt).min()
        let queue = firstStart.map { max(0, $0.timeIntervalSince(run.createdAt)) }
        let total = duration(start: run.createdAt,
                             end: run.isRunning ? nil : run.updatedAt, now: now)
        let execution: TimeInterval?
        if let firstStart {
            let lastEnd = jobs.compactMap(\.completedAt).max()
            execution = duration(start: firstStart,
                                 end: run.isRunning ? nil : (lastEnd ?? run.updatedAt),
                                 now: now)
        } else {
            execution = nil
        }

        var slowestJob: (name: String, seconds: TimeInterval)?
        var summed: TimeInterval = 0
        var slowestStep: (name: String, seconds: TimeInterval)?
        for job in jobs {
            if let seconds = duration(start: job.startedAt, end: job.completedAt,
                                      now: now),
               job.completedAt != nil {
                summed += seconds
                if slowestJob == nil || seconds > slowestJob!.seconds {
                    slowestJob = (job.name, seconds)
                }
            }
            for step in job.steps ?? [] {
                guard step.completedAt != nil,
                      let seconds = duration(start: step.startedAt,
                                             end: step.completedAt, now: now)
                else { continue }
                if slowestStep == nil || seconds > slowestStep!.seconds {
                    slowestStep = ("\(job.name) · \(step.name)", seconds)
                }
            }
        }
        return RunTiming(queueSeconds: queue, executionSeconds: execution,
                         totalSeconds: total,
                         slowestJobName: slowestJob?.name,
                         slowestJobSeconds: slowestJob?.seconds,
                         slowestStepName: slowestStep?.name,
                         slowestStepSeconds: slowestStep?.seconds,
                         summedJobSeconds: summed)
    }

    /// 单个 job/step 的耗时秒数（未开始 nil，运行中按 now 算）。
    static func jobSeconds(_ job: WorkflowJob, now: Date = Date()) -> TimeInterval? {
        duration(start: job.startedAt, end: job.completedAt, now: now)
    }

    static func stepSeconds(_ step: JobStep, now: Date = Date()) -> TimeInterval? {
        duration(start: step.startedAt, end: step.completedAt, now: now)
    }

    /// 秒数人话：45秒 / 3分20秒 / 1小时05分。负数与 NaN 按 0。
    static func formatSeconds(_ raw: TimeInterval) -> String {
        let total = raw.isFinite ? max(0, Int(raw.rounded())) : 0
        if total < 60 {
            return String(format: NSLocalizedString("%lld秒", comment: ""), total)
        }
        if total < 3600 {
            return String(format: NSLocalizedString("%lld分%02lld秒", comment: ""),
                          total / 60, total % 60)
        }
        return String(format: NSLocalizedString("%lld小时%02lld分", comment: ""),
                      total / 3600, (total % 3600) / 60)
    }

    /// 排队占总时长比例（0-1），算不出返回 nil。
    static func queueFraction(_ timing: RunTiming) -> Double? {
        guard let queue = timing.queueSeconds,
              let total = timing.totalSeconds, total > 0 else { return nil }
        return min(1, max(0, queue / total))
    }
}
