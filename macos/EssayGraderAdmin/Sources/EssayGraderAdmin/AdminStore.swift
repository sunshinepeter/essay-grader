import SwiftUI

enum ToastKind {
    case ok, err, info

    var color: Color {
        switch self {
        case .ok: return Color(hex: 0x1B7F33)
        case .err: return Color(hex: 0xC73A3E)
        case .info: return FS.text
        }
    }
}

struct ToastMessage: Identifiable, Equatable {
    let id = UUID()
    let text: String
    let kind: ToastKind
}

struct ConfirmRequest: Identifiable {
    let id = UUID()
    let title: String
    let message: String
    let confirmTitle: String
    let destructive: Bool
    let typedText: String?
}

enum AdminPage: String, CaseIterable, Identifiable {
    case overview, approvals, users, classes, data, quota, llm, server

    var id: String { rawValue }

    var title: String {
        switch self {
        case .overview: return "概览"
        case .approvals: return "注册审核"
        case .users: return "用户与权限"
        case .classes: return "班级管理"
        case .data: return "数据中心"
        case .quota: return "额度管理"
        case .llm: return "AI 模型配置"
        case .server: return "服务器配置"
        }
    }

    var subtitle: String {
        switch self {
        case .overview: return "后台运行状态与待办事项"
        case .approvals: return "审核新注册教师账号，通过后才可登录使用"
        case .users: return "管理账号角色、启用状态、密码与删除账号"
        case .classes: return "查看后台全部班级、学生与作文任务"
        case .data: return "浏览与清理后台班级、任务、提交、模板与导出数据"
        case .quota: return "以人民币计价的 AI 批改额度开关、默认额度与用户额度"
        case .llm: return "配置服务端批改所调用的大模型与 OCR Provider"
        case .server: return "调整服务端参数并查看运行信息"
        }
    }

    var icon: String {
        switch self {
        case .overview: return "square.grid.2x2"
        case .approvals: return "checkmark.seal"
        case .users: return "person.2"
        case .classes: return "rectangle.3.group"
        case .data: return "cylinder.split.1x2"
        case .quota: return "yensign.circle"
        case .llm: return "sparkles"
        case .server: return "gearshape"
        }
    }

    var group: Int {
        switch self {
        case .overview, .approvals, .users, .classes, .data: return 0
        case .quota, .llm, .server: return 1
        }
    }
}

@MainActor
final class AdminStore: ObservableObject {
    @Published var serverURL: String
    @Published var isAuthenticated = false
    @Published var isCheckingSession = true
    @Published var me: AuthUser?
    @Published var page: AdminPage = .overview
    @Published var pendingCount = 0
    @Published var reloadTick = 0
    @Published var toast: ToastMessage?
    @Published var confirmRequest: ConfirmRequest?
    @Published var loginError: String?
    @Published var loginBusy = false

    let api: APIClient
    private var confirmContinuation: CheckedContinuation<Bool, Never>?

    private static let tokenKey = "admin_access_token"
    private static let serverKey = "admin_server_url"

    init() {
        let saved = UserDefaults.standard.string(forKey: Self.serverKey) ?? "http://127.0.0.1:8000"
        let url = URL(string: saved) ?? URL(string: "http://127.0.0.1:8000")!
        self.serverURL = saved
        self.api = APIClient(baseURL: url)
        self.api.onUnauthorized = { [weak self] in
            self?.handleUnauthorized()
        }
    }

    func bootstrap() async {
        isCheckingSession = true
        defer { isCheckingSession = false }
        guard let token = KeychainStore.read(Self.tokenKey), !token.isEmpty else {
            return
        }
        api.token = token
        do {
            let user: AuthUser = try await api.request("GET", "/api/auth/me")
            guard user.isAdmin else {
                throw APIError(statusCode: 403, message: "该账号不是管理员")
            }
            me = user
            isAuthenticated = true
            await refreshPendingCount()
        } catch {
            handleUnauthorized()
        }
    }

    @discardableResult
    func login(login: String, password: String, server: String) async -> Bool {
        let trimmed = Self.normalizeServer(server)
        guard let url = URL(string: trimmed), let scheme = url.scheme?.lowercased(),
              ["http", "https"].contains(scheme), url.host != nil else {
            loginError = "请输入有效的服务器地址，例如 http://127.0.0.1:8000"
            return false
        }
        loginBusy = true
        loginError = nil
        defer { loginBusy = false }
        api.baseURL = url
        api.token = nil
        do {
            let result: LoginResponse = try await api.request(
                "POST",
                "/api/auth/login",
                body: ["login": login, "password": password],
                authorized: false
            )
            guard result.user.isAdmin else {
                loginError = "该账号不是管理员，无法登录后台"
                return false
            }
            api.token = result.accessToken
            KeychainStore.save(result.accessToken, forKey: Self.tokenKey)
            UserDefaults.standard.set(trimmed, forKey: Self.serverKey)
            serverURL = trimmed
            me = result.user
            page = .overview
            isAuthenticated = true
            await refreshPendingCount()
            return true
        } catch {
            loginError = error.localizedDescription
            return false
        }
    }

    func logout() {
        api.token = nil
        KeychainStore.delete(Self.tokenKey)
        isAuthenticated = false
        me = nil
        page = .overview
        pendingCount = 0
        loginError = nil
    }

    func handleUnauthorized() {
        if confirmContinuation != nil { resolveConfirm(false) }
        api.token = nil
        KeychainStore.delete(Self.tokenKey)
        isAuthenticated = false
        me = nil
        page = .overview
        pendingCount = 0
    }

    private static func normalizeServer(_ raw: String) -> String {
        var value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.isEmpty { value = "http://127.0.0.1:8000" }
        if !value.contains("://") { value = "http://" + value }
        while value.hasSuffix("/") { value.removeLast() }
        return value
    }

    func refreshPendingCount() async {
        guard isAuthenticated else { return }
        do {
            let users: [AdminUser] = try await api.request("GET", "/api/admin/users?status=pending")
            pendingCount = users.count
        } catch {
            // Badge refresh failures are non-fatal.
        }
    }

    func showToast(_ text: String, kind: ToastKind = .info) {
        let message = ToastMessage(text: text, kind: kind)
        toast = message
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 3_200_000_000)
            if self?.toast?.id == message.id {
                self?.toast = nil
            }
        }
    }

    func confirm(
        title: String,
        message: String,
        confirmTitle: String = "确认删除",
        destructive: Bool = true,
        typedText: String? = nil
    ) async -> Bool {
        if confirmContinuation != nil { resolveConfirm(false) }
        return await withCheckedContinuation { continuation in
            confirmContinuation = continuation
            confirmRequest = ConfirmRequest(
                title: title,
                message: message,
                confirmTitle: confirmTitle,
                destructive: destructive,
                typedText: typedText
            )
        }
    }

    func resolveConfirm(_ value: Bool) {
        confirmRequest = nil
        let continuation = confirmContinuation
        confirmContinuation = nil
        continuation?.resume(returning: value)
    }
}
