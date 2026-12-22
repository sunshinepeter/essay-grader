import SwiftUI

private enum UserSheet: Identifiable {
    case create
    case edit(AdminUser)

    var id: String {
        switch self {
        case .create: return "create"
        case .edit(let user): return "edit-\(user.id)"
        }
    }
}

struct UsersView: View {
    @EnvironmentObject var store: AdminStore
    @State private var users: [AdminUser] = []
    @State private var loading = true
    @State private var error: String?
    @State private var query = ""
    @State private var roleFilter = ""
    @State private var statusFilter = ""
    @State private var sheet: UserSheet?

    private var filteredUsers: [AdminUser] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return users.filter { user in
            if !roleFilter.isEmpty && user.role != roleFilter { return false }
            if !statusFilter.isEmpty && (user.status ?? "active") != statusFilter { return false }
            if q.isEmpty { return true }
            return user.name.lowercased().contains(q)
                || user.login.lowercased().contains(q)
                || (user.schoolName ?? "").lowercased().contains(q)
        }
    }

    var body: some View {
        PageScroll {
            if loading && users.isEmpty {
                LoadingCard()
            } else if let error {
                ErrorBanner(message: error)
            } else {
                Card {
                    CardHeader(
                        title: "全部用户（\(users.count)）",
                        desc: "管理员可调整角色与权限、重置密码、停用或删除账号；不能修改或删除当前登录账号。"
                    ) {
                        FSButton(title: "新增用户", systemImage: "plus", kind: .primary, small: true) {
                            sheet = .create
                        }
                    }

                    HStack(spacing: 10) {
                        TextField("搜索姓名、账号或学校", text: $query)
                            .fsField()
                            .frame(width: 260)
                        Picker("", selection: $roleFilter) {
                            Text("全部角色").tag("")
                            Text("管理员").tag("admin")
                            Text("教师").tag("teacher")
                        }
                        .labelsHidden()
                        .pickerStyle(.menu)
                        .frame(width: 120)
                        Picker("", selection: $statusFilter) {
                            Text("全部状态").tag("")
                            Text("正常").tag("active")
                            Text("待审核").tag("pending")
                            Text("已停用").tag("disabled")
                            Text("已拒绝").tag("rejected")
                        }
                        .labelsHidden()
                        .pickerStyle(.menu)
                        .frame(width: 120)
                        Spacer()
                        Text("显示 \(filteredUsers.count) 条")
                            .font(.system(size: 12))
                            .foregroundStyle(FS.text3)
                    }
                    .padding(.bottom, 10)

                    if filteredUsers.isEmpty {
                        EmptyRow(text: "没有符合条件的用户")
                    } else {
                        VStack(spacing: 0) {
                            HStack(spacing: 10) {
                                Text("姓名 / 账号").frame(maxWidth: .infinity, alignment: .leading)
                                Text("学校").frame(width: 120, alignment: .leading)
                                Text("角色").frame(width: 64, alignment: .leading)
                                Text("状态").frame(width: 64, alignment: .leading)
                                Text("班级").frame(width: 42, alignment: .leading)
                                Text("注册时间").frame(width: 118, alignment: .leading)
                                Text("操作").frame(width: 210, alignment: .leading)
                            }
                            .font(.system(size: 12))
                            .foregroundStyle(FS.text2)
                            .padding(.vertical, 8)

                            ForEach(filteredUsers) { user in
                                Rectangle().fill(FS.border).frame(height: 0.5)
                                row(user)
                            }
                        }
                    }
                }
            }
        }
        .task(id: store.reloadTick) {
            await load()
        }
        .sheet(item: $sheet) { item in
            UserFormSheet(
                user: {
                    if case .edit(let user) = item { return user }
                    return nil
                }(),
                isSelf: {
                    if case .edit(let user) = item { return user.id == store.me?.id }
                    return false
                }(),
                onSaved: {
                    Task {
                        await load()
                        await store.refreshPendingCount()
                    }
                }
            )
            .environmentObject(store)
        }
    }

    private func row(_ user: AdminUser) -> some View {
        let isSelf = user.id == store.me?.id
        let status = user.status ?? "active"
        return HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(user.name)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(FS.text)
                    if isSelf {
                        FSBadge(text: "当前", foreground: FS.primary, background: FS.primarySoft, small: true)
                    }
                }
                Text("\(user.login) · ID \(user.id)")
                    .font(.system(size: 11))
                    .foregroundStyle(FS.text3)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Text(user.schoolName ?? "—")
                .font(.system(size: 12))
                .foregroundStyle(FS.text2)
                .lineLimit(1)
                .frame(width: 120, alignment: .leading)
            RoleBadge(role: user.role)
                .frame(width: 64, alignment: .leading)
            StatusBadge(status: status)
                .frame(width: 64, alignment: .leading)
            Text("\(user.classCount ?? 0)")
                .font(.system(size: 13))
                .foregroundStyle(FS.text)
                .frame(width: 42, alignment: .leading)
            Text(fmtDate(user.createdAt))
                .font(.system(size: 12))
                .foregroundStyle(FS.text2)
                .frame(width: 118, alignment: .leading)
            HStack(spacing: 5) {
                if status == "pending" && !isSelf {
                    FSButton(title: "通过", kind: .success, small: true) {
                        Task { await approve(user) }
                    }
                    FSButton(title: "拒绝", kind: .danger, small: true) {
                        Task { await reject(user) }
                    }
                }
                FSButton(title: "编辑", kind: .ghost, small: true) {
                    sheet = .edit(user)
                }
                if !isSelf {
                    FSButton(title: "删除", kind: .danger, small: true) {
                        Task { await remove(user) }
                    }
                }
            }
            .frame(width: 210, alignment: .leading)
        }
        .padding(.vertical, 9)
    }

    private func load() async {
        guard store.isAuthenticated else { return }
        loading = true
        error = nil
        do {
            users = try await store.api.request("GET", "/api/admin/users")
            store.pendingCount = users.filter { ($0.status ?? "") == "pending" }.count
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
            message: "确认拒绝用户「\(user.name)」的注册申请吗？",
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

struct UserFormSheet: View {
    @EnvironmentObject var store: AdminStore
    @Environment(\.dismiss) private var dismiss
    let user: AdminUser?
    let isSelf: Bool
    let onSaved: () -> Void

    @State private var name = ""
    @State private var login = ""
    @State private var password = ""
    @State private var role = "teacher"
    @State private var status = "active"
    @State private var error: String?
    @State private var saving = false
    @State private var loaded = false

    private var isEdit: Bool { user != nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text(isEdit ? "编辑用户 · \(user?.name ?? "")" : "新增用户")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(FS.text)
                Spacer()
            }

            VStack(alignment: .leading, spacing: 12) {
                LabeledField(title: "姓名") {
                    TextField("例如：王老师", text: $name)
                        .fsField()
                }
                if isEdit {
                    LabeledField(title: "账号") {
                        TextField("", text: $login)
                            .fsField()
                            .disabled(true)
                            .opacity(0.65)
                    }
                } else {
                    LabeledField(title: "账号") {
                        TextField("2-64 个字符", text: $login)
                            .fsField()
                    }
                }
                HStack(alignment: .top, spacing: 12) {
                    LabeledField(title: "角色 / 权限") {
                        Picker("", selection: $role) {
                            Text("教师").tag("teacher")
                            Text("管理员").tag("admin")
                        }
                        .labelsHidden()
                        .pickerStyle(.segmented)
                        .disabled(isSelf)
                    }
                    LabeledField(title: "账号状态") {
                        Picker("", selection: $status) {
                            Text("正常").tag("active")
                            Text("待审核").tag("pending")
                            Text("已停用").tag("disabled")
                            Text("已拒绝").tag("rejected")
                        }
                        .labelsHidden()
                        .pickerStyle(.menu)
                        .disabled(isSelf)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                if isSelf {
                    NoticeBanner(message: "当前登录账号不可在此修改角色、状态或密码。")
                } else {
                    LabeledField(
                        title: isEdit ? "重置密码（留空则不修改）" : "初始密码",
                        hint: "密码至少 6 位；管理员重置后请及时告知用户。"
                    ) {
                        SecureField(isEdit ? "留空则保持原密码" : "至少 6 位", text: $password)
                            .fsField()
                    }
                }
                if let error {
                    ErrorBanner(message: error)
                }
            }

            HStack(spacing: 10) {
                Spacer()
                FSButton(title: "取消", kind: .ghost) {
                    dismiss()
                }
                FSButton(title: saving ? "保存中…" : (isEdit ? "保存修改" : "创建用户"), kind: .primary, disabled: saving) {
                    Task { await save() }
                }
            }
        }
        .padding(24)
        .frame(width: 480)
        .background(FS.card)
        .onAppear {
            guard !loaded else { return }
            loaded = true
            if let user {
                name = user.name
                login = user.login
                role = user.role
                status = user.status ?? "active"
            }
        }
    }

    private func save() async {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else {
            error = "请填写姓名"
            return
        }
        saving = true
        error = nil
        defer { saving = false }
        do {
            if let user {
                var body: [String: Any] = ["name": trimmedName]
                if !isSelf {
                    body["role"] = role
                    body["status"] = status
                }
                let trimmedPassword = password.trimmingCharacters(in: .whitespacesAndNewlines)
                if !isSelf && !trimmedPassword.isEmpty {
                    guard trimmedPassword.count >= 6 else {
                        error = "密码至少 6 位"
                        return
                    }
                    body["password"] = trimmedPassword
                }
                let _: AdminUser = try await store.api.request("PATCH", "/api/admin/users/\(user.id)", body: body)
                store.showToast("用户信息已更新", kind: .ok)
            } else {
                let trimmedLogin = login.trimmingCharacters(in: .whitespacesAndNewlines)
                guard trimmedLogin.count >= 2 else {
                    error = "账号至少 2 个字符"
                    return
                }
                guard password.count >= 6 else {
                    error = "密码至少 6 位"
                    return
                }
                let body: [String: Any] = [
                    "name": trimmedName,
                    "login": trimmedLogin,
                    "password": password,
                    "role": role
                ]
                let _: AdminUser = try await store.api.request("POST", "/api/admin/users", body: body)
                store.showToast("用户已创建", kind: .ok)
            }
            onSaved()
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }
}
