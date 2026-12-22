import SwiftUI

struct ApprovalsView: View {
    @EnvironmentObject var store: AdminStore
    @State private var pending: [AdminUser] = []
    @State private var rejected: [AdminUser] = []
    @State private var loading = true
    @State private var error: String?

    var body: some View {
        PageScroll {
            if loading && pending.isEmpty && rejected.isEmpty {
                LoadingCard()
            } else if let error {
                ErrorBanner(message: error)
            } else {
                Card {
                    CardHeader(title: "待审核注册（\(pending.count)）", desc: "通过后账号状态变为「正常」，教师可立即在 App 登录；拒绝后对方无法登录。")
                    if pending.isEmpty {
                        EmptyRow(text: "暂无待审核的注册申请")
                    } else {
                        userTable(pending, showApprove: true, showReject: true)
                    }
                }
                Card {
                    CardHeader(title: "已拒绝（\(rejected.count)）", desc: "如误操作，可直接重新通过审核或删除账号。")
                    if rejected.isEmpty {
                        EmptyRow(text: "暂无被拒绝的申请")
                    } else {
                        userTable(rejected, showApprove: true, showReject: false)
                    }
                }
            }
        }
        .task(id: store.reloadTick) {
            await load()
        }
    }

    private func userTable(_ users: [AdminUser], showApprove: Bool, showReject: Bool) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Text("姓名 / 账号").frame(maxWidth: .infinity, alignment: .leading)
                Text("学校").frame(width: 150, alignment: .leading)
                Text("角色").frame(width: 64, alignment: .leading)
                Text("注册时间").frame(width: 130, alignment: .leading)
                Text("操作").frame(width: 170, alignment: .leading)
            }
            .font(.system(size: 12))
            .foregroundStyle(FS.text2)
            .padding(.vertical, 8)
            ForEach(users) { user in
                Rectangle().fill(FS.border).frame(height: 0.5)
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(user.name)
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(FS.text)
                        Text("\(user.login) · ID \(user.id)")
                            .font(.system(size: 11))
                            .foregroundStyle(FS.text3)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    Text(user.schoolName ?? "—")
                        .font(.system(size: 12))
                        .foregroundStyle(FS.text2)
                        .lineLimit(1)
                        .frame(width: 150, alignment: .leading)
                    RoleBadge(role: user.role)
                        .frame(width: 64, alignment: .leading)
                    Text(fmtDate(user.createdAt))
                        .font(.system(size: 12))
                        .foregroundStyle(FS.text2)
                        .frame(width: 130, alignment: .leading)
                    HStack(spacing: 6) {
                        if showApprove {
                            FSButton(title: "通过", kind: .success, small: true) {
                                Task { await approve(user) }
                            }
                        }
                        if showReject {
                            FSButton(title: "拒绝", kind: .danger, small: true) {
                                Task { await reject(user) }
                            }
                        }
                        FSButton(title: "删除", kind: .danger, small: true) {
                            Task { await remove(user) }
                        }
                    }
                    .frame(width: 170, alignment: .leading)
                }
                .padding(.vertical, 9)
            }
        }
    }

    private func load() async {
        guard store.isAuthenticated else { return }
        loading = true
        error = nil
        do {
            let p: [AdminUser] = try await store.api.request("GET", "/api/admin/users?status=pending")
            let r: [AdminUser] = try await store.api.request("GET", "/api/admin/users?status=rejected")
            pending = p
            rejected = r
            store.pendingCount = p.count
        } catch {
            if (error as? APIError)?.statusCode != 401 {
                self.error = error.localizedDescription
            }
        }
        loading = false
    }

    private func approve(_ user: AdminUser) async {
        do {
            let _: AdminUser = try await store.api.request("PATCH", "/api/admin/users/\(user.id)", body: ["status": "active"])
            store.showToast("已通过「\(user.name)」的注册申请", kind: .ok)
            await load()
        } catch {
            store.showToast(error.localizedDescription, kind: .err)
        }
    }

    private func reject(_ user: AdminUser) async {
        let ok = await store.confirm(
            title: "拒绝注册申请",
            message: "确认拒绝用户「\(user.name)」的注册申请吗？对方将无法登录。",
            confirmTitle: "拒绝申请"
        )
        guard ok else { return }
        do {
            let _: AdminUser = try await store.api.request("PATCH", "/api/admin/users/\(user.id)", body: ["status": "rejected"])
            store.showToast("已拒绝该注册申请", kind: .ok)
            await load()
        } catch {
            store.showToast(error.localizedDescription, kind: .err)
        }
    }

    private func remove(_ user: AdminUser) async {
        let ok = await store.confirm(
            title: "删除用户",
            message: "确认删除用户「\(user.name)」吗？其创建的班级与作文数据也会一并删除，操作不可恢复。",
            confirmTitle: "确认删除"
        )
        guard ok else { return }
        do {
            try await store.api.requestNoContent("DELETE", "/api/admin/users/\(user.id)")
            store.showToast("用户已删除", kind: .ok)
            await load()
        } catch {
            store.showToast(error.localizedDescription, kind: .err)
        }
    }
}
