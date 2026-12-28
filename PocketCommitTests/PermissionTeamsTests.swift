import XCTest
@testable import PocketCommit

final class PermissionTeamsTests: XCTestCase {

    private func decode<T: Decodable>(_ type: T.Type,
                                      _ json: String) throws -> T {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(T.self, from: Data(json.utf8))
    }

    // MARK: - 权限档位判定

    func testLevelPrefersRoleName() {
        // role_name 更细：permission=write 但角色是 maintain，按维护者算
        XCTAssertEqual(PermissionLogic.level(permission: "write",
                                             roleName: "maintain"), .maintain)
        XCTAssertEqual(PermissionLogic.level(permission: "read",
                                             roleName: "triage"), .triage)
        XCTAssertEqual(PermissionLogic.level(permission: "admin",
                                             roleName: "admin"), .admin)
    }

    func testLevelFallsBackAndUnknown() {
        XCTAssertEqual(PermissionLogic.level(permission: "write",
                                             roleName: nil), .write)
        XCTAssertEqual(PermissionLogic.level(permission: "none",
                                             roleName: nil), .none)
        XCTAssertEqual(PermissionLogic.level(permission: nil,
                                             roleName: nil), .none)
        // 自定义角色认不出：保留原文，不冒充别的档位
        XCTAssertEqual(PermissionLogic.level(permission: "read",
                                             roleName: "security-manager"),
                       .read)
        XCTAssertEqual(PermissionLogic.level(permission: "custom-x",
                                             roleName: nil),
                       .unknown("custom-x"))
        XCTAssertNil(PermissionLogic.titleKey(for: .unknown("custom-x")))
    }

    func testCapabilitiesByLevel() {
        let admin = PermissionLogic.capabilities(for: .admin)
        XCTAssertTrue(admin.allSatisfy(\.allowed))
        let read = PermissionLogic.capabilities(for: .read)
        XCTAssertEqual(read.filter(\.allowed).count, 2)
        let none = PermissionLogic.capabilities(for: .none)
        XCTAssertTrue(none.allSatisfy { !$0.allowed })
        // 推送能力从 write 起，管理设置只有 admin
        let write = PermissionLogic.capabilities(for: .write)
        XCTAssertTrue(write.first { $0.titleKey == "推送代码到仓库" }?.allowed == true)
        XCTAssertTrue(write.first { $0.titleKey == "管理协作者与仓库设置" }?.allowed == false)
        let triage = PermissionLogic.capabilities(for: .triage)
        XCTAssertTrue(triage.first { $0.titleKey == "推送代码到仓库" }?.allowed == false)
    }

    func testPermissionResultDecode() throws {
        let json = """
        {"permission":"write","role_name":"maintain",
         "user":{"id":1,"login":"octocat","avatar_url":"https://example.com/a.png"}}
        """
        let result = try decode(CollaboratorPermissionResult.self, json)
        XCTAssertEqual(result.user?.login, "octocat")
        XCTAssertEqual(PermissionLogic.level(permission: result.permission,
                                             roleName: result.roleName),
                       .maintain)
        let bare = try decode(CollaboratorPermissionResult.self,
                              #"{"permission":"none"}"#)
        XCTAssertNil(bare.user)
        XCTAssertEqual(PermissionLogic.level(permission: bare.permission,
                                             roleName: bare.roleName), .none)
    }

    func testCheckableUsername() {
        XCTAssertTrue(PermissionLogic.isCheckableUsername("octocat"))
        XCTAssertTrue(PermissionLogic.isCheckableUsername(" Liu-bits "))
        XCTAssertFalse(PermissionLogic.isCheckableUsername(""))
        XCTAssertFalse(PermissionLogic.isCheckableUsername("a b"))
        XCTAssertFalse(PermissionLogic.isCheckableUsername("a/b"))
        XCTAssertFalse(PermissionLogic.isCheckableUsername(
            String(repeating: "a", count: 40)))
    }

    // MARK: - 组织团队

    func testTeamDecode() throws {
        let json = """
        [{"id":1,"name":"Core","slug":"core","description":"核心组",
          "privacy":"closed","permission":"push",
          "html_url":"https://github.com/orgs/acme/teams/core",
          "members_count":5,"repos_count":3,
          "parent":{"id":9,"name":"All","slug":"all"}},
         {"id":2,"name":"Secret","slug":"secret","privacy":"secret"}]
        """
        let teams = try decode([OrgTeam].self, json)
        XCTAssertEqual(teams[0].membersCount, 5)
        XCTAssertEqual(teams[0].parent?.name, "All")
        XCTAssertFalse(teams[0].isSecret)
        XCTAssertTrue(teams[1].isSecret)
        XCTAssertNil(teams[1].permission)
    }

    func testTeamSortAndMerge() throws {
        let json = """
        [{"id":2,"name":"zeta","slug":"zeta","privacy":"secret"},
         {"id":1,"name":"Beta","slug":"beta","privacy":"closed"},
         {"id":3,"name":"alpha","slug":"alpha","privacy":"closed"}]
        """
        let teams = try decode([OrgTeam].self, json)
        XCTAssertEqual(TeamLogic.sorted(teams).map(\.id), [3, 1, 2])
        let merged = TeamLogic.merged(teams, teams)
        XCTAssertEqual(merged.count, 3)
    }

    func testTeamPermissionTitleKey() {
        XCTAssertEqual(TeamLogic.permissionTitleKey("pull"), "只读")
        XCTAssertEqual(TeamLogic.permissionTitleKey("push"), "可推送")
        XCTAssertEqual(TeamLogic.permissionTitleKey("admin"), "管理员")
        XCTAssertNil(TeamLogic.permissionTitleKey("custom"))
        XCTAssertNil(TeamLogic.permissionTitleKey(nil))
    }
}
