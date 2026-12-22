import SwiftUI

private struct StatSpec: Identifiable {
    let id = UUID()
    let label: String
    let value: String
    let sub: String
    let color: Color
}

struct OverviewView: View {
    @EnvironmentObject var store: AdminStore
    @State private var overview: OverviewResponse?
    @State private var pending: [AdminUser] = []
    @State private var loading = true
    @State private var error: String?

    var body: some View {
        PageScroll {
            if loading && overview == nil {
                LoadingCard()
            } else if let error {
                ErrorBanner(message: error)
            } else if let overview {
                content(overview)
            }
        }
        .task(id: store.reloadTick) {
            await load()
        }
    }

    @ViewBuilder
    private func content(_ data: OverviewResponse) -> some View {
        let c = data.counts
        let stats: [StatSpec] = [
            StatSpec(label: "待审核用户", value: "\(c.pendingUsers)", sub: "点击「注册审核」处理", color: FS.warning),
            StatSpec(label: "全部用户", value: "\(c.users)", sub: "其中活跃 \(c.activeUsers) 人", color: FS.primary),
            StatSpec(label: "管理员", value: "\(c.admins)", sub: "可访问后台", color: FS.purple),
            StatSpec(label: "学校", value: "\(c.schools)", sub: "含个人学校", color: FS.cyan),
            StatSpec(label: "班级", value: "\(c.classes)", sub: "后台全部班级", color: FS.primary),
            StatSpec(label: "学生", value: "\(c.students)", sub: "班级花名册", color: FS.cyan),
            StatSpec(label: "作文任务", value: "\(c.tasks)", sub: "全部学校", color: FS.purple),
            StatSpec(label: "作文提交", value: "\(c.submissions)", sub: "批改结果 \(c.results) 份", color: FS.primary),
            StatSpec(label: "评分模板", value: "\(c.rubrics)", sub: "含全局模板", color: FS.warning),
            StatSpec(label: "导出文件", value: "\(c.exports)", sub: "PDF / CSV", color: FS.success),
            StatSpec(label: "审计日志", value: "\(c.auditLogs)", sub: "后台操作留痕", color: FS.text2),
            StatSpec(label: "存储占用", value: fmtBytes(data.storage.storageBytes), sub: "\(data.storage.storageFiles) 个文件", color: FS.cyan),
        ]

        LazyVGrid(columns: [GridItem(.adaptive(minimum: 168), spacing: 12)], spacing: 12) {
            ForEach(stats) { item in
                StatCard(label: item.label, value: item.value, sub: item.sub, color: item.color)
            }
        }

        Card {
            CardHeader(title: "待审核注册", desc: "新注册教师账号需审核通过后才可登录") {
                FSButton(title: "查看全部", kind: .secondary, small: true) {
                    store.page = .approvals
                }
            }
            if pending.isEmpty {
                EmptyRow(text: "当前没有待审核的注册申请")
            } else {
                VStack(spacing: 0) {
                    HStack(spacing: 10) {
                        Text("姓名").frame(maxWidth: .infinity, alignment: .leading)
                        Text("账号").frame(width: 120, alignment: .leading)
                        Text("学校").frame(width: 130, alignment: .leading)
                        Text("注册时间").frame(width: 130, alignment: .leading)
                        Text("操作").frame(width: 140, alignment: .leading)
                    }
                    .font(.system(size: 12))
                    .foregroundStyle(FS.text2)
                    .padding(.vertical, 8)
                    ForEach(pending.prefix(5)) { user in
                        Rectangle().fill(FS.border).frame(height: 0.5)
                        HStack(spacing: 10) {
                            Text(user.name)
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(FS.text)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            Text(user.login)
                                .font(.system(size: 13))
                                .foregroundStyle(FS.text)
                                .frame(width: 120, alignment: .leading)
                            Text(user.schoolName ?? "—")
                                .font(.system(size: 12))
                                .foregroundStyle(FS.text2)
                                .lineLimit(1)
                                .frame(width: 130, alignment: .leading)
                            Text(fmtDate(user.createdAt))
                                .font(.system(size: 12))
                                .foregroundStyle(FS.text2)
                                .frame(width: 130, alignment: .leading)
                            HStack(spacing: 6) {
                                FSButton(title: "通过", kind: .success, small: true) {
                                    Task { await approve(user) }
                                }
                                FSButton(title: "拒绝", kind: .danger, small: true) {
                                    Task { await reject(user) }
                                }
                            }
                            .frame(width: 140, alignment: .leading)
                        }
                        .padding(.vertical, 9)
                    }
                }
            }
        }

        Card {
            CardHeader(title: "最近操作", desc: "最新 12 条审计日志")
            if data.recentAudit.isEmpty {
                EmptyRow(text: "暂无操作记录")
            } else {
                VStack(spacing: 0) {
                    HStack(spacing: 10) {
                        Text("时间").frame(width: 130, alignment: .leading)
                        Text("操作人").frame(width: 110, alignment: .leading)
                        Text("动作").frame(width: 180, alignment: .leading)
                        Text("对象").frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .font(.system(size: 12))
                    .foregroundStyle(FS.text2)
                    .padding(.vertical, 8)
                    ForEach(data.recentAudit) { log in
                        Rectangle().fill(FS.border).frame(height: 0.5)
                        HStack(spacing: 10) {
                            Text(fmtDate(log.createdAt))
                                .font(.system(size: 12))
                                .foregroundStyle(FS.text2)
                                .frame(width: 130, alignment: .leading)
                            Text(log.userName)
                                .font(.system(size: 13))
                                .frame(width: 110, alignment: .leading)
                            FSBadge(text: log.action, small: true)
                                .frame(width: 180, alignment: .leading)
                            Text(log.target.isEmpty ? "—" : log.target)
                                .font(.system(size: 12))
                                .foregroundStyle(FS.text2)
                                .lineLimit(1)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .padding(.vertical, 8)
                    }
                }
            }
        }
    }

    private func load() async {
        loading = true
        error = nil
        do {
            let data: OverviewResponse = try await store.api.request("GET", "/api/admin/overview")
            let pendingUsers: [AdminUser] = try await store.api.request("GET", "/api/admin/users?status=pending")
            overview = data
            pending = pendingUsers
            store.pendingCount = pendingUsers.count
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
            message: "确认拒绝用户「\(user.name)」的注册申请吗？对方将无法登录，可稍后在用户管理中改回正常。",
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
}
