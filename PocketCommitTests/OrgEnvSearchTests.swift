import XCTest
@testable import PocketCommit

final class OrganizationDecodeTests: XCTestCase {

    private func decoder() -> JSONDecoder {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }

    func testOrgListItemDecodes() throws {
        // GET /user/orgs 的单项只有部分字段
        let org = try decoder().decode(Organization.self, from: Data("""
        {"login":"acme","id":7,"avatar_url":"https://github.com/acme.png",
         "description":"We build things","html_url":"https://github.com/acme"}
        """.utf8))
        XCTAssertEqual(org.login, "acme")
        XCTAssertEqual(org.displayName, "acme")
        XCTAssertNil(org.publicRepos)
    }

    func testOrgDetailDecodes() throws {
        let org = try decoder().decode(Organization.self, from: Data("""
        {"login":"acme","id":7,"name":"Acme Inc","description":"d",
         "blog":"https://acme.example","location":"Tokyo","email":null,
         "public_repos":42,"followers":10,"following":1,
         "created_at":"2020-01-02T03:04:05Z",
         "avatar_url":null,"html_url":"https://github.com/acme"}
        """.utf8))
        XCTAssertEqual(org.displayName, "Acme Inc")
        XCTAssertEqual(org.publicRepos, 42)
        XCTAssertNotNil(org.createdAt)
    }
}

final class EnvironmentDecodeTests: XCTestCase {

    private func decoder() -> JSONDecoder {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }

    func testEnvironmentsResponseDecodes() throws {
        let resp = try decoder().decode(ActionsEnvironmentsResponse.self, from: Data("""
        {"total_count":2,"environments":[
          {"id":1,"name":"production","html_url":"https://github.com/a/b/settings/environments/1",
           "created_at":"2026-01-01T00:00:00Z","updated_at":"2026-01-02T00:00:00Z",
           "protection_rules":[{"id":9,"type":"required_reviewers"}],
           "deployment_branch_policy":{"protected_branches":true,"custom_branch_policies":false}},
          {"id":2,"name":"staging","html_url":null,
           "created_at":"2026-01-01T00:00:00Z","updated_at":"2026-01-01T00:00:00Z",
           "protection_rules":[],
           "deployment_branch_policy":null}
        ]}
        """.utf8))
        XCTAssertEqual(resp.environments.count, 2)
        XCTAssertTrue(resp.environments[0].hasProtection)
        XCTAssertFalse(resp.environments[1].hasProtection)
    }

    func testEnvironmentNameValidation() {
        XCTAssertTrue(DangerZoneLogic.isValidEnvironmentName("production"))
        XCTAssertTrue(DangerZoneLogic.isValidEnvironmentName("prod cn"))
        XCTAssertFalse(DangerZoneLogic.isValidEnvironmentName(""))
        XCTAssertFalse(DangerZoneLogic.isValidEnvironmentName("  "))
        XCTAssertFalse(DangerZoneLogic.isValidEnvironmentName("a/b"))
        XCTAssertFalse(DangerZoneLogic.isValidEnvironmentName(String(repeating: "x", count: 256)))
    }
}

final class DangerZoneLogicTests: XCTestCase {

    func testDeleteConfirmationNeedsExactFullName() {
        XCTAssertTrue(DangerZoneLogic.isDeleteConfirmed(
            input: "Liu-bits/PocketCommit", fullName: "Liu-bits/PocketCommit"))
        XCTAssertTrue(DangerZoneLogic.isDeleteConfirmed(
            input: "  Liu-bits/PocketCommit ", fullName: "Liu-bits/PocketCommit"))
        XCTAssertFalse(DangerZoneLogic.isDeleteConfirmed(
            input: "PocketCommit", fullName: "Liu-bits/PocketCommit"))
        XCTAssertFalse(DangerZoneLogic.isDeleteConfirmed(
            input: "liu-bits/pocketcommit", fullName: "Liu-bits/PocketCommit"))
        XCTAssertFalse(DangerZoneLogic.isDeleteConfirmed(
            input: "", fullName: "Liu-bits/PocketCommit"))
    }

    func testTransferOwnerValidation() {
        XCTAssertTrue(DangerZoneLogic.isValidTransferOwner("octocat"))
        XCTAssertTrue(DangerZoneLogic.isValidTransferOwner("my-org1"))
        XCTAssertFalse(DangerZoneLogic.isValidTransferOwner(""))
        XCTAssertFalse(DangerZoneLogic.isValidTransferOwner("-bad"))
        XCTAssertFalse(DangerZoneLogic.isValidTransferOwner("bad-"))
        XCTAssertFalse(DangerZoneLogic.isValidTransferOwner("a--b"))
        XCTAssertFalse(DangerZoneLogic.isValidTransferOwner("has space"))
        XCTAssertFalse(DangerZoneLogic.isValidTransferOwner("中文名"))
        XCTAssertFalse(DangerZoneLogic.isValidTransferOwner(
            String(repeating: "a", count: 40)))
    }
}

final class GlobalSearchDecodeTests: XCTestCase {

    private func decoder() -> JSONDecoder {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }

    func testSearchUsersDecodes() throws {
        let resp = try decoder().decode(SearchUsersResponse.self, from: Data("""
        {"total_count":1,"incomplete_results":false,"items":[
          {"login":"octocat","id":1,"avatar_url":"https://github.com/octocat.png",
           "html_url":"https://github.com/octocat","type":"User"}]}
        """.utf8))
        XCTAssertEqual(resp.items.first?.login, "octocat")
    }

    func testSearchIssuesDecodesAndParsesRepo() throws {
        let resp = try decoder().decode(SearchIssuesResponse.self, from: Data("""
        {"total_count":2,"items":[
          {"id":11,"number":3,"title":"Bug","body":null,"state":"open",
           "labels":[],"user":{"login":"octocat","id":1},"comments":2,
           "created_at":"2026-01-01T00:00:00Z","updated_at":"2026-01-02T00:00:00Z",
           "html_url":"https://github.com/acme/app/issues/3",
           "repository_url":"https://api.github.com/repos/acme/app"},
          {"id":12,"number":4,"title":"Feat","body":"x","state":"closed",
           "labels":[{"id":1,"name":"enhancement","color":"a2eeef"}],
           "user":null,"comments":0,
           "created_at":"2026-01-01T00:00:00Z","updated_at":"2026-01-02T00:00:00Z",
           "html_url":"https://github.com/acme/app/pull/4",
           "pull_request":{"url":"https://api.github.com/repos/acme/app/pulls/4"},
           "repository_url":"https://api.github.com/repos/acme/app"}
        ]}
        """.utf8))
        XCTAssertEqual(resp.items.count, 2)
        XCTAssertFalse(resp.items[0].isPullRequest)
        XCTAssertTrue(resp.items[1].isPullRequest)
        XCTAssertEqual(resp.items[0].repoFullName, "acme/app")
        XCTAssertEqual(resp.items[0].asIssue.number, 3)
        XCTAssertEqual(resp.items[1].labels.first?.name, "enhancement")
    }

    func testRepositoryURLParser() {
        XCTAssertEqual(RepositoryURLParser.fullName(
            fromRepositoryURL: "https://api.github.com/repos/owner/repo"), "owner/repo")
        XCTAssertEqual(RepositoryURLParser.fullName(
            fromRepositoryURL: "https://api.github.com/repos/owner/repo/"), "owner/repo")
        XCTAssertNil(RepositoryURLParser.fullName(
            fromRepositoryURL: "https://api.github.com/users/owner"))
        XCTAssertNil(RepositoryURLParser.fullName(fromRepositoryURL: ""))
        XCTAssertNil(RepositoryURLParser.fullName(
            fromRepositoryURL: "https://api.github.com/repos/onlyowner"))
    }

    func testSearchScopesCoverFourKinds() {
        XCTAssertEqual(GlobalSearchScope.allCases.count, 4)
    }
}
