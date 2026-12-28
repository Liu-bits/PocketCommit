import Foundation

// MARK: - 协作者邀请链接 / 待处理邀请
//
// GitHub 没有「生成邀请链接」的接口：邀请是发给指定用户的，
// 对方在 GitHub 通知/邮件里接受。邀请对象带 html_url 时
// 可以把这个链接发给对方提醒他去接受；接口没给链接就不编造。
// 「重新邀请」也没有专用接口，做法是再 PUT 一次协作者邀请。

enum InvitationLogic {
    /// 待接受邀请排序：没过期的在前（新邀请在前），已过期的沉底。
    static func sorted(_ invitations: [RepoInvitation]) -> [RepoInvitation] {
        invitations.sorted {
            let aExpired = $0.expired == true
            let bExpired = $1.expired == true
            if aExpired != bExpired { return !aExpired }
            let aDate = $0.createdAt ?? .distantPast
            let bDate = $1.createdAt ?? .distantPast
            if aDate != bDate { return aDate > bDate }
            return $0.id > $1.id
        }
    }

    /// 邀请对象 permissions（read/write/admin/triage/maintain）
    /// → 邀请表单的权限档位；认不出返回 nil，不猜。
    static func collaboratorPermission(
        fromPermissions raw: String?) -> CollaboratorPermission? {
        switch raw?.lowercased() {
        case "read", "pull": return .pull
        case "triage": return .triage
        case "write", "push": return .push
        case "maintain": return .maintain
        case "admin": return .admin
        default: return nil
        }
    }

    /// 发给对方提醒接受的分享文案。链接只用接口返回的 html_url，
    /// 没有链接时只发文字说明去 GitHub 通知里接受，不拼假链接。
    static func shareText(repoFullName: String,
                          inviteeLogin: String?,
                          permissionText: String,
                          htmlURL: URL?) -> String {
        let who = inviteeLogin.map { "@\($0) " } ?? ""
        var text = String(format: NSLocalizedString(
            "%@我邀请你成为 %@ 的协作者（%@），请在 GitHub 里接受邀请。",
            comment: ""), who, repoFullName, permissionText)
        if let htmlURL {
            text += "\n" + htmlURL.absoluteString
        }
        return text
    }

    /// 汇总：待接受数 / 已过期数。
    static func summary(_ invitations: [RepoInvitation])
        -> (pending: Int, expired: Int) {
        let expired = invitations.filter { $0.expired == true }.count
        return (invitations.count - expired, expired)
    }
}
