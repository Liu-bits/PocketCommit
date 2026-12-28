import XCTest
@testable import PocketCommit

final class RepoSecurityTests: XCTestCase {

    private func decode<T: Decodable>(_ type: T.Type,
                                      _ json: String) throws -> T {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(T.self, from: Data(json.utf8))
    }

    // MARK: - FUNDING.yml

    func testFundingParseBasicAndList() {
        let content = """
        # 赞助配置
        github: [alice, bob]
        patreon: alice-dev
        custom: ["https://example.com/donate"]
        ko_fi: 'alice'
        """
        let links = FundingParser.parse(content)
        XCTAssertEqual(links.map(\.platform),
                       ["github", "github", "patreon", "custom", "ko_fi"])
        XCTAssertEqual(links.map(\.value),
                       ["alice", "bob", "alice-dev",
                        "https://example.com/donate", "alice"])
    }

    func testFundingParseBlockListAndDedupe() {
        let content = """
        github:
          - alice
          - alice
        open_collective: my-project # 行尾注释
        unknown_platform: whatever
        """
        let links = FundingParser.parse(content)
        XCTAssertEqual(links.count, 3)
        XCTAssertEqual(links[0].value, "alice")
        XCTAssertEqual(links[1].value, "my-project")
        // 未知平台保留但不编链接
        XCTAssertNil(links[2].url)
    }

    func testFundingURLs() {
        XCTAssertEqual(
            FundingParser.url(platform: "github", value: "alice")?
                .absoluteString,
            "https://github.com/sponsors/alice")
        XCTAssertEqual(
            FundingParser.url(platform: "liberapay", value: "alice")?
                .absoluteString,
            "https://liberapay.com/alice/donate")
        XCTAssertEqual(
            FundingParser.url(platform: "tidelift", value: "npm/pkg")?
                .absoluteString,
            "https://tidelift.com/funding/github/npm/pkg")
        XCTAssertEqual(
            FundingParser.url(platform: "custom",
                              value: "https://example.com/x")?
                .absoluteString,
            "https://example.com/x")
        XCTAssertNil(FundingParser.url(platform: "custom", value: "not-a-url"))
        XCTAssertNil(FundingParser.url(platform: "github", value: "  "))
    }

    func testSponsorshipDecodePrivate() throws {
        let json = """
        {"createdAt":"2026-01-01T00:00:00Z","privacyLevel":"PRIVATE",
         "isActive":true,"sponsorEntity":null,
         "tier":{"name":"Supporter","monthlyPriceInDollars":5,
                 "isOneTime":false}}
        """
        let entry = try decode(SponsorshipEntry.self, json)
        XCTAssertTrue(entry.isPrivate)
        XCTAssertEqual(entry.tier?.monthlyPriceInDollars, 5)
        let info = SponsorInfo(isSponsorable: true, totalCount: 1,
                               entries: [entry])
        XCTAssertEqual(info.activeEntries.count, 1)
    }

    // MARK: - Dependabot 警报

    func testDependabotAlertDecode() throws {
        let json = """
        {"number":7,"state":"open",
         "dependency":{"package":{"ecosystem":"npm","name":"lodash"},
                       "manifest_path":"package-lock.json",
                       "scope":"runtime"},
         "security_advisory":{"ghsa_id":"GHSA-xxxx","cve_id":"CVE-2026-1",
                              "summary":"原型污染","severity":"high",
                              "cvss":{"score":7.2,
                                      "vector_string":"CVSS:3.1/AV:N"}},
         "security_vulnerability":{
            "package":{"ecosystem":"npm","name":"lodash"},
            "severity":"high","vulnerable_version_range":"< 4.17.21",
            "first_patched_version":{"identifier":"4.17.21"}},
         "html_url":"https://github.com/a/b/security/dependabot/7",
         "created_at":"2026-01-02T00:00:00Z"}
        """
        let alert = try decode(DependabotAlert.self, json)
        XCTAssertTrue(alert.isOpen)
        XCTAssertEqual(alert.severity, "high")
        XCTAssertEqual(alert.packageName, "lodash")
        XCTAssertEqual(alert.ecosystem, "npm")
        XCTAssertEqual(alert.securityVulnerability?
            .firstPatchedVersion?.identifier, "4.17.21")
    }

    func testSeverityRankAndSorting() throws {
        XCTAssertGreaterThan(SecurityLogic.severityRank("critical"),
                             SecurityLogic.severityRank("high"))
        XCTAssertEqual(SecurityLogic.severityRank("moderate"),
                       SecurityLogic.severityRank("medium"))
        XCTAssertEqual(SecurityLogic.severityRank(nil), 0)
        XCTAssertEqual(SecurityLogic.severityRank("weird"), 0)

        func alert(_ number: Int, _ state: String,
                   _ severity: String) throws -> DependabotAlert {
            try decode(DependabotAlert.self, """
            {"number":\(number),"state":"\(state)",
             "security_vulnerability":{"severity":"\(severity)"}}
            """)
        }
        let alerts = [try alert(1, "fixed", "critical"),
                      try alert(2, "open", "low"),
                      try alert(3, "open", "critical"),
                      try alert(4, "dismissed", "high")]
        let sorted = SecurityLogic.sortedAlerts(alerts)
        // 未关闭在前（critical 先于 low），已关闭在后
        XCTAssertEqual(sorted.map(\.number), [3, 2, 1, 4])
        XCTAssertEqual(SecurityLogic.openCount(alerts), 2)
        XCTAssertEqual(SecurityLogic.urgentOpenCount(alerts), 1)
    }

    func testSecurityAdvisoryDecode() throws {
        let json = """
        {"ghsa_id":"GHSA-yyyy","cve_id":null,"summary":"测试公告",
         "severity":"critical","state":"published",
         "published_at":"2026-01-03T00:00:00Z",
         "vulnerabilities":[{"package":{"ecosystem":"pip","name":"requests"},
                              "vulnerable_version_range":"< 2.32.0",
                              "patched_versions":"2.32.0"}]}
        """
        let advisory = try decode(RepoSecurityAdvisory.self, json)
        XCTAssertTrue(advisory.isPublished)
        XCTAssertEqual(advisory.vulnerabilities?.first?.patchedVersions,
                       "2.32.0")
    }

    // MARK: - 规则集

    func testRulesetSummaryInheritedAndSorting() throws {
        let json = """
        [{"id":1,"name":"停用的","target":"branch",
          "source_type":"Repository","enforcement":"disabled"},
         {"id":2,"name":"组织规则","target":"branch",
          "source_type":"Organization","source":"my-org",
          "enforcement":"active"},
         {"id":3,"name":"评估的","target":"tag",
          "source_type":"Repository","enforcement":"evaluate"}]
        """
        let rulesets = try decode([RulesetSummary].self, json)
        XCTAssertTrue(rulesets[1].isInherited)
        XCTAssertFalse(rulesets[0].isInherited)
        XCTAssertEqual(RulesetLogic.sorted(rulesets).map(\.id), [2, 3, 1])
        XCTAssertEqual(RulesetLogic.activeCount(rulesets), 1)
    }

    func testRulesetDetailDecode() throws {
        let json = """
        {"id":2,"name":"保护 main","target":"branch",
         "source_type":"Organization","source":"my-org",
         "enforcement":"active","current_user_can_bypass":"never",
         "conditions":{"ref_name":{"include":["~DEFAULT_BRANCH"],
                                   "exclude":[]}},
         "rules":[
           {"type":"pull_request","parameters":{
              "required_approving_review_count":2,
              "require_code_owner_review":true,
              "allowed_merge_methods":["squash","rebase"]}},
           {"type":"required_status_checks","parameters":{
              "required_status_checks":[{"context":"build",
                                          "integration_id":123}],
              "strict_required_status_checks_policy":true}},
           {"type":"non_fast_forward"}],
         "bypass_actors":[{"actor_id":5,"actor_type":"Team",
                            "bypass_mode":"pull_request"}],
         "_links":{"html":{"href":"https://github.com/orgs/my-org/settings/rules/2"}}}
        """
        let detail = try decode(RulesetDetail.self, json)
        XCTAssertTrue(detail.isInherited)
        XCTAssertEqual(detail.conditions?.refName?.include,
                       ["~DEFAULT_BRANCH"])
        XCTAssertEqual(detail.rules?.count, 3)
        XCTAssertEqual(detail.rules?.first?.parameters?
            .requiredApprovingReviewCount, 2)
        XCTAssertEqual(detail.rules?[1].parameters?
            .requiredStatusChecks?.first?.context, "build")
        XCTAssertNil(detail.rules?[2].parameters)
        XCTAssertEqual(detail.bypassActors?.first?.actorType, "Team")
        XCTAssertEqual(detail.htmlUrl?.absoluteString,
                       "https://github.com/orgs/my-org/settings/rules/2")
    }

    func testRulesetDetailUnknownRuleParameters() throws {
        // 未知规则类型/未知参数不能让整个详情解码失败
        let json = """
        {"id":9,"name":"未来规则","enforcement":"active",
         "rules":[{"type":"some_future_rule",
                    "parameters":{"brand_new_field":true,
                                  "nested":{"a":1}}}]}
        """
        let detail = try decode(RulesetDetail.self, json)
        XCTAssertEqual(detail.rules?.first?.type, "some_future_rule")
    }

    // MARK: - 依赖图

    func testDependencyManifestDecodeAndLogic() throws {
        let json = """
        [{"filename":"package.json","blobPath":"package.json",
          "dependenciesCount":3,
          "dependencies":{"totalCount":3,"nodes":[
            {"packageName":"react","requirements":"^18.0.0",
             "packageManager":"npm","hasDependencies":true,
             "repository":{"nameWithOwner":"facebook/react",
                           "url":"https://github.com/facebook/react"}},
            {"packageName":"lodash","requirements":"^4.17.21",
             "packageManager":"npm","hasDependencies":false,
             "repository":null}]}},
         {"filename":"Package.swift","blobPath":"Package.swift",
          "dependenciesCount":1,
          "dependencies":{"totalCount":1,"nodes":[
            {"packageName":"swift-argument-parser",
             "requirements":"from: 1.0.0","packageManager":"SwiftPM",
             "hasDependencies":false,"repository":null}]}}]
        """
        let manifests = try decode([DependencyManifest].self, json)
        XCTAssertEqual(DependencyLogic.totalDependencies(manifests), 4)
        XCTAssertTrue(manifests[0].isTruncated)
        XCTAssertFalse(manifests[1].isTruncated)
        let managers = DependencyLogic.managerCounts(manifests)
        XCTAssertEqual(managers.first?.manager, "npm")
        XCTAssertEqual(managers.first?.count, 2)
        XCTAssertEqual(managers.last?.manager, "SwiftPM")
    }
}
