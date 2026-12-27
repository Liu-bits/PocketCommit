import XCTest
@testable import PocketCommit

final class CollaboratorInviteTests: XCTestCase {

    private func decoder() -> JSONDecoder {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }

    func testInvitationDecodes() throws {
        let invitation = try decoder().decode(RepoInvitation.self, from: Data("""
        {"id":42,
         "invitee":{"id":7,"login":"octocat","avatar_url":"https://github.com/octocat.png"},
         "inviter":{"id":1,"login":"owner"},
         "permissions":"write","created_at":"2026-12-28T00:00:00Z","expired":false}
        """.utf8))
        XCTAssertEqual(invitation.id, 42)
        XCTAssertEqual(invitation.invitee?.login, "octocat")
        XCTAssertEqual(invitation.expired, false)
        XCTAssertNotNil(invitation.createdAt)
    }

    func testInvitationMinimalDecodes() throws {
        // 字段缺失也不能崩：invitee/permissions 都可空
        let invitation = try decoder().decode(RepoInvitation.self, from: Data("""
        {"id":1}
        """.utf8))
        XCTAssertNil(invitation.invitee)
        XCTAssertNil(invitation.permissions)
    }

    func testPermissionCasesMatchGitHubValues() {
        XCTAssertEqual(CollaboratorPermission.allCases.map(\.rawValue),
                       ["pull", "triage", "push", "maintain", "admin"])
    }

    func testUsernameValidation() {
        XCTAssertTrue(InputValidation.isValidGitHubUsername("octocat"))
        XCTAssertTrue(InputValidation.isValidGitHubUsername("a-b-c1"))
        XCTAssertTrue(InputValidation.isValidGitHubUsername("  octocat  "))
        XCTAssertFalse(InputValidation.isValidGitHubUsername(""))
        XCTAssertFalse(InputValidation.isValidGitHubUsername("-octocat"))
        XCTAssertFalse(InputValidation.isValidGitHubUsername("octocat-"))
        XCTAssertFalse(InputValidation.isValidGitHubUsername("octo--cat"))
        XCTAssertFalse(InputValidation.isValidGitHubUsername("octo cat"))
        XCTAssertFalse(InputValidation.isValidGitHubUsername("octo_cat"))
        XCTAssertFalse(InputValidation.isValidGitHubUsername(
            String(repeating: "a", count: 40)))
    }
}

final class BranchProtectionTests: XCTestCase {

    private func decoder() -> JSONDecoder {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }

    func testBranchProtectedFlagDecodes() throws {
        let branches = try decoder().decode([Branch].self, from: Data("""
        [{"name":"main","commit":{"sha":"abc"},"protected":true},
         {"name":"dev","commit":{"sha":"def"},"protected":false},
         {"name":"old","commit":{"sha":"ghi"}}]
        """.utf8))
        XCTAssertTrue(branches[0].isProtected)
        XCTAssertFalse(branches[1].isProtected)
        XCTAssertFalse(branches[2].isProtected)   // 缺失按未保护
    }

    func testFullProtectionDecodesAndSummarizes() throws {
        let protection = try decoder().decode(BranchProtection.self, from: Data("""
        {"required_status_checks":{"strict":true,"contexts":["ci"],
          "checks":[{"context":"build","app_id":1},{"context":"test","app_id":null}]},
         "enforce_admins":{"enabled":true},
         "required_pull_request_reviews":{"dismiss_stale_reviews":true,
          "require_code_owner_reviews":true,
          "required_approving_review_count":2,
          "require_last_push_approval":false},
         "restrictions":{"users":[{"login":"alice"}],
          "teams":[{"slug":"core"}],"apps":[{"name":"ci-bot"}]},
         "required_linear_history":{"enabled":true},
         "allow_force_pushes":{"enabled":false},
         "allow_deletions":{"enabled":false},
         "block_creations":{"enabled":false},
         "required_conversation_resolution":{"enabled":true},
         "lock_branch":{"enabled":false},
         "allow_fork_syncing":{"enabled":true}}
        """.utf8))
        XCTAssertEqual(protection.requiredPullRequestReviews?
            .requiredApprovingReviewCount, 2)
        // checks 新格式优先于 contexts 旧格式
        XCTAssertEqual(protection.requiredStatusChecks?.requiredContexts,
                       ["build", "test"])
        XCTAssertEqual(protection.restrictions?.actorNames,
                       ["alice", "core", "ci-bot"])
        XCTAssertEqual(protection.enabledFeatures,
                       ["pr_reviews", "status_checks", "enforce_admins",
                        "restrictions", "linear_history",
                        "conversation_resolution", "forbid_force_push",
                        "forbid_deletion", "fork_syncing"])
    }

    func testEmptyProtectionHasNoFeatures() throws {
        // 规则存在但全关：allow_* 为 true 不算保护
        let protection = try decoder().decode(BranchProtection.self, from: Data("""
        {"required_status_checks":null,"enforce_admins":{"enabled":false},
         "required_pull_request_reviews":null,"restrictions":null,
         "required_linear_history":{"enabled":false},
         "allow_force_pushes":{"enabled":true},
         "allow_deletions":{"enabled":true},
         "lock_branch":{"enabled":false}}
        """.utf8))
        XCTAssertTrue(protection.enabledFeatures.isEmpty)
    }

    func testStatusChecksFallsBackToContexts() throws {
        let protection = try decoder().decode(BranchProtection.self, from: Data("""
        {"required_status_checks":{"strict":false,"contexts":["ci"],"checks":[]}}
        """.utf8))
        XCTAssertEqual(protection.requiredStatusChecks?.requiredContexts, ["ci"])
    }
}

final class WebhookTests: XCTestCase {

    private func decoder() -> JSONDecoder {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }

    func testHookDecodes() throws {
        let hooks = try decoder().decode([RepoHook].self, from: Data("""
        [{"id":9,"name":"web","active":true,"events":["push","pull_request"],
          "config":{"url":"https://example.com/hook?x=1",
                    "content_type":"json","insecure_ssl":"0"},
          "created_at":"2026-01-01T00:00:00Z",
          "updated_at":"2026-01-02T00:00:00Z",
          "last_response":{"code":200,"status":"active","message":"OK"}},
         {"id":10,"name":"web","active":false,"events":["push"],
          "config":{"url":"https://ci.example.org/build"},
          "last_response":{"code":500,"status":"active","message":"boom"}},
         {"id":11,"name":"web","active":true,"events":[],
          "config":{"url":"not a url"},
          "last_response":{"code":null,"status":"unused","message":null}}]
        """.utf8))
        XCTAssertEqual(hooks.count, 3)
        XCTAssertTrue(hooks[0].isActive)
        XCTAssertEqual(hooks[0].displayHost, "example.com")
        XCTAssertEqual(hooks[0].lastResponse?.isSuccess, true)
        XCTAssertFalse(hooks[1].isActive)
        XCTAssertEqual(hooks[1].lastResponse?.hasDelivered, true)
        XCTAssertEqual(hooks[1].lastResponse?.isSuccess, false)
        XCTAssertEqual(hooks[2].lastResponse?.hasDelivered, false)
        // 解析不了的地址原样显示，不吞掉
        XCTAssertEqual(hooks[2].displayHost, "not a url")
    }
}

final class DeploymentTests: XCTestCase {

    private func decoder() -> JSONDecoder {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }

    func testDeploymentDecodes() throws {
        let deployments = try decoder().decode([Deployment].self, from: Data("""
        [{"id":5,"sha":"0123456789abcdef","ref":"main","task":"deploy",
          "environment":"production","description":"release",
          "creator":{"id":1,"login":"owner"},
          "created_at":"2026-12-28T00:00:00Z",
          "updated_at":"2026-12-28T00:01:00Z",
          "transient_environment":false,"production_environment":true},
         {"id":6,"sha":null,"ref":null,"environment":"  ",
          "creator":null,"created_at":null}]
        """.utf8))
        XCTAssertEqual(deployments[0].shortSHA, "0123456")
        XCTAssertEqual(deployments[0].environmentName, "production")
        XCTAssertEqual(deployments[0].productionEnvironment, true)
        XCTAssertEqual(deployments[1].shortSHA, "")
        XCTAssertFalse(deployments[1].environmentName.isEmpty)  // 空环境名有兜底
    }

    func testDeploymentStatusDecodesAndClassifies() throws {
        let statuses = try decoder().decode([DeploymentStatus].self, from: Data("""
        [{"id":1,"state":"success","description":"done",
          "environment":"production",
          "environment_url":"https://example.com",
          "log_url":"https://example.com/logs/1",
          "created_at":"2026-12-28T00:02:00Z",
          "creator":{"id":1,"login":"owner"}},
         {"id":2,"state":"in_progress","description":null,
          "environment_url":null,"log_url":null,"created_at":null},
         {"id":3,"state":"weird_new_state"}]
        """.utf8))
        XCTAssertTrue(statuses[0].isTerminal)
        XCTAssertNotNil(statuses[0].environmentUrl)
        XCTAssertFalse(statuses[1].isTerminal)
        XCTAssertEqual(statuses[1].stateIcon,
                       "arrow.triangle.2.circlepath.circle.fill")
        // 未知状态原样显示，不崩不吞
        XCTAssertEqual(statuses[2].stateText, "weird_new_state")
        XCTAssertFalse(statuses[2].isTerminal)
    }
}
