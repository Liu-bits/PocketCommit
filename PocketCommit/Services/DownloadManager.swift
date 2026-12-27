import Foundation
import SwiftUI

struct DownloadRecord: Codable, Identifiable, Hashable {
    var id: UUID = UUID()
    var fileName: String
    var sourceDescription: String   // 如 "Actions 产物 · build #12" / "Release v1.0"
    var sizeBytes: Int64
    var savedPath: String
    var finishedAt: Date
}

struct ActiveDownload: Identifiable {
    let id: UUID
    var fileName: String
    var sourceDescription: String
    var progress: Double = 0
    var bytesWritten: Int64 = 0
    var bytesExpected: Int64 = 0
    var isPaused = false
    var errorMessage: String?
}

/// 下载管理：选保存路径（文件 App / iCloud Drive 文件夹）、进度、暂停/继续
/// （resumeData）、产物 zip 自动解压只留 IPA、下载记录。
@MainActor
final class DownloadManager: NSObject, ObservableObject {
    @Published private(set) var active: [ActiveDownload] = []
    @Published private(set) var records: [DownloadRecord] = []
    /// 用户选定的保存文件夹（安全作用域书签持久化）
    @Published private(set) var destinationName: String?

    private var session: URLSession!
    private var tasks: [UUID: URLSessionDownloadTask] = [:]
    private var resumeDataStore: [UUID: Data] = [:]
    private var requests: [UUID: URLRequest] = [:]
    private var extractIPAFlags: [UUID: Bool] = [:]
    private var taskIDsByTask: [Int: UUID] = [:]

    private var recordsURL: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("downloads.json")
    }
    private let bookmarkKey = "download-destination-bookmark"

    override init() {
        super.init()
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 60
        session = URLSession(configuration: config, delegate: self, delegateQueue: nil)
        loadRecords()
        destinationName = resolveDestination()?.lastPathComponent
    }

    // MARK: - 保存路径

    @discardableResult
    func setDestination(_ url: URL) -> Bool {
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }
        guard let bookmark = try? url.bookmarkData(options: .minimalBookmark,
                                                    includingResourceValuesForKeys: nil,
                                                    relativeTo: nil) else {
            return false
        }
        UserDefaults.standard.set(bookmark, forKey: bookmarkKey)
        destinationName = url.lastPathComponent
        return true
    }

    func resolveDestination() -> URL? {
        guard let bookmark = UserDefaults.standard.data(forKey: bookmarkKey) else { return nil }
        var stale = false
        guard let url = try? URL(resolvingBookmarkData: bookmark,
                                 options: [],
                                 relativeTo: nil,
                                 bookmarkDataIsStale: &stale) else { return nil }
        if stale { setDestination(url) }   // 文件夹被移动过，刷新书签
        return url
    }

    var hasDestination: Bool { resolveDestination() != nil }

    // MARK: - 下载控制

    /// 同一文件已在下载/暂停时不重复开，避免两份同时写同一个目标文件。
    @discardableResult
    func start(request: URLRequest, fileName: String, source: String, extractIPA: Bool) -> Bool {
        if active.contains(where: { $0.fileName == fileName && $0.sourceDescription == source }) {
            return false
        }
        let id = UUID()
        requests[id] = request
        extractIPAFlags[id] = extractIPA
        active.append(ActiveDownload(id: id, fileName: fileName, sourceDescription: source))
        let task = session.downloadTask(with: request)
        tasks[id] = task
        taskIDsByTask[task.taskIdentifier] = id
        task.resume()
        return true
    }

    func pause(_ id: UUID) {
        guard let task = tasks[id] else { return }
        tasks[id] = nil
        // 先同步标记暂停：resumeData 回调是异步的，不先标记的话
        // 用户立刻点继续会再开一个任务，回调回来又把状态改回暂停
        if let idx = active.firstIndex(where: { $0.id == id }) {
            active[idx].isPaused = true
        }
        task.cancel(byProducingResumeData: { [weak self] data in
            Task { @MainActor in
                guard let self, self.tasks[id] == nil,
                      self.active.contains(where: { $0.id == id && $0.isPaused })
                else { return }
                self.resumeDataStore[id] = data
            }
        })
    }

    func resume(_ id: UUID) {
        guard tasks[id] == nil,
              active.contains(where: { $0.id == id && $0.isPaused }) else { return }
        let task: URLSessionDownloadTask
        if let data = resumeDataStore[id] {
            task = session.downloadTask(withResumeData: data)
            resumeDataStore[id] = nil
        } else if let request = requests[id] {
            task = session.downloadTask(with: request)
        } else { return }
        tasks[id] = task
        taskIDsByTask[task.taskIdentifier] = id
        if let idx = active.firstIndex(where: { $0.id == id }) {
            active[idx].isPaused = false
            active[idx].errorMessage = nil
        }
        task.resume()
    }

    func cancel(_ id: UUID) {
        if let task = tasks[id] {
            taskIDsByTask[task.taskIdentifier] = nil
            task.cancel()
        }
        tasks[id] = nil
        resumeDataStore[id] = nil
        requests[id] = nil
        extractIPAFlags[id] = nil
        active.removeAll { $0.id == id }
    }

    func removeRecord(_ record: DownloadRecord) {
        records.removeAll { $0.id == record.id }
        saveRecords()
    }

    func clearRecords() {
        records = []
        saveRecords()
    }

    // MARK: - 完成处理

    fileprivate func handleFinished(id: UUID, tempURL: URL) {
        guard let idx = active.firstIndex(where: { $0.id == id }) else { return }
        let item = active[idx]
        let extractIPA = extractIPAFlags[id] ?? false

        // 先把临时文件挪到沙盒暂存，避免回调返回后被系统删掉
        let staging = FileManager.default.temporaryDirectory
            .appendingPathComponent("pc-download-\(id.uuidString)")
        try? FileManager.default.removeItem(at: staging)
        do {
            try FileManager.default.moveItem(at: tempURL, to: staging)
        } catch {
            active[idx].errorMessage = String(format: NSLocalizedString("保存临时文件失败：%@", comment: ""), error.localizedDescription)
            return
        }

        Task.detached(priority: .userInitiated) { [weak self] in
            let result = Self.finalize(staging: staging, fileName: item.fileName,
                                       extractIPA: extractIPA,
                                       destination: await self?.resolveDestination())
            await MainActor.run {
                guard let self else { return }
                // 解压保存期间用户点了取消：不留记录，刚写好的文件也删掉
                guard self.active.contains(where: { $0.id == id }) else {
                    if case .success(let saved) = result {
                        try? FileManager.default.removeItem(at: saved.url)
                    }
                    return
                }
                switch result {
                case .success(let saved):
                    self.records.insert(DownloadRecord(
                        fileName: saved.name,
                        sourceDescription: item.sourceDescription,
                        sizeBytes: saved.size,
                        savedPath: saved.url.path,
                        finishedAt: Date()), at: 0)
                    self.saveRecords()
                    self.active.removeAll { $0.id == id }
                    self.requests[id] = nil
                    self.extractIPAFlags[id] = nil
                case .failure(let error):
                    // 保存失败：标成暂停并保留请求，用户点继续能重试，
                    // 不能留一个点了没反应的暂停按钮
                    if let i = self.active.firstIndex(where: { $0.id == id }) {
                        self.active[i].errorMessage = error.localizedDescription
                        self.active[i].isPaused = true
                    }
                }
            }
        }
    }

    private struct SavedFile { let name: String; let url: URL; let size: Int64 }

    /// 解压（需要时）并写入用户选定的文件夹；没选过则存 App 文档目录。
    private nonisolated static func finalize(staging: URL, fileName: String,
                                             extractIPA: Bool,
                                             destination: URL?) -> Result<SavedFile, Error> {
        do {
            // 文件名只取最后一段：资产名里带 / 不能写到子目录甚至跳出去
            var finalName = (fileName as NSString).lastPathComponent
            if finalName.isEmpty || finalName == "." || finalName == ".." {
                finalName = "download"
            }
            var finalData: Data? = nil

            if extractIPA {
                let zipData = try Data(contentsOf: staging)
                if let ipa = try ZipExtractor.extractIPA(from: zipData) {
                    finalName = ipa.name
                    finalData = ipa.data
                } else {
                    // 产物里没有 IPA：原样保存 zip，并把名字改回 .zip 提醒用户
                    if !finalName.lowercased().hasSuffix(".zip") {
                        finalName = (finalName as NSString).deletingPathExtension + ".zip"
                    }
                }
            }

            let destDir: URL
            var accessing = false
            if let destination {
                destDir = destination
                accessing = destination.startAccessingSecurityScopedResource()
            } else {
                destDir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            }
            defer { if accessing { destDir.stopAccessingSecurityScopedResource() } }

            var target = destDir.appendingPathComponent(finalName)
            // 同名不覆盖，自动加序号
            var counter = 1
            while FileManager.default.fileExists(atPath: target.path) {
                let base = (finalName as NSString).deletingPathExtension
                let ext = (finalName as NSString).pathExtension
                let name = ext.isEmpty ? "\(base) (\(counter))" : "\(base) (\(counter)).\(ext)"
                target = destDir.appendingPathComponent(name)
                counter += 1
            }

            if let finalData {
                try finalData.write(to: target, options: [.atomic])
            } else {
                try FileManager.default.copyItem(at: staging, to: target)
            }
            try? FileManager.default.removeItem(at: staging)
            let size = (try? FileManager.default.attributesOfItem(atPath: target.path)[.size] as? NSNumber)?
                .int64Value ?? 0
            return .success(SavedFile(name: target.lastPathComponent, url: target, size: size))
        } catch {
            return .failure(error)
        }
    }

    private func loadRecords() {
        guard let data = try? Data(contentsOf: recordsURL),
              let decoded = try? JSONDecoder().decode([DownloadRecord].self, from: data) else { return }
        records = decoded
    }
    private func saveRecords() {
        guard let data = try? JSONEncoder().encode(records) else { return }
        try? data.write(to: recordsURL, options: [.atomic])
    }
}

extension DownloadManager: URLSessionDownloadDelegate {
    nonisolated func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                                didWriteData bytesWritten: Int64,
                                totalBytesWritten: Int64,
                                totalBytesExpectedToWrite: Int64) {
        let taskID = downloadTask.taskIdentifier
        Task { @MainActor in
            guard let id = self.taskIDsByTask[taskID],
                  let idx = self.active.firstIndex(where: { $0.id == id }) else { return }
            self.active[idx].bytesWritten = totalBytesWritten
            self.active[idx].bytesExpected = totalBytesExpectedToWrite
            if totalBytesExpectedToWrite > 0 {
                let ratio = Double(totalBytesWritten) / Double(totalBytesExpectedToWrite)
                self.active[idx].progress = ratio.isFinite ? min(max(ratio, 0), 1) : 0
            }
        }
    }

    nonisolated func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                                didFinishDownloadingTo location: URL) {
        // 检查 HTTP 状态：错误页不能当文件存
        if let http = downloadTask.response as? HTTPURLResponse,
           !(200..<300).contains(http.statusCode) {
            let taskID = downloadTask.taskIdentifier
            Task { @MainActor in
                guard let id = self.taskIDsByTask[taskID],
                      let idx = self.active.firstIndex(where: { $0.id == id }) else { return }
                self.active[idx].errorMessage = String(format: NSLocalizedString("下载失败：GitHub 返回 %lld，产物可能已过期", comment: ""), http.statusCode)
                self.active[idx].isPaused = true
            }
            return
        }
        // 必须在回调内同步挪走临时文件
        let copy = FileManager.default.temporaryDirectory
            .appendingPathComponent("pc-raw-\(UUID().uuidString)")
        do { try FileManager.default.moveItem(at: location, to: copy) }
        catch {
            let taskID = downloadTask.taskIdentifier
            let message = error.localizedDescription
            Task { @MainActor in
                guard let id = self.taskIDsByTask[taskID],
                      let idx = self.active.firstIndex(where: { $0.id == id }) else { return }
                self.active[idx].errorMessage = String(
                    format: NSLocalizedString("保存临时文件失败：%@", comment: ""), message)
                self.active[idx].isPaused = true
            }
            return
        }
        let taskID = downloadTask.taskIdentifier
        Task { @MainActor in
            guard let id = self.taskIDsByTask[taskID] else { return }
            self.handleFinished(id: id, tempURL: copy)
        }
    }

    nonisolated func urlSession(_ session: URLSession, task: URLSessionTask,
                                didCompleteWithError error: Error?) {
        guard let error else { return }
        let nsError = error as NSError
        // 主动暂停/取消不算错误
        if nsError.domain == NSURLErrorDomain && nsError.code == NSURLErrorCancelled { return }
        let taskID = task.taskIdentifier
        Task { @MainActor in
            guard let id = self.taskIDsByTask[taskID],
                  let idx = self.active.firstIndex(where: { $0.id == id }) else { return }
            self.active[idx].errorMessage = String(format: NSLocalizedString("下载中断：%@，可点继续", comment: ""), error.localizedDescription)
            self.active[idx].isPaused = true
        }
    }
}

func formatBytes(_ bytes: Int64) -> String {
    ByteCountFormatter.string(fromByteCount: max(bytes, 0), countStyle: .file)
}
