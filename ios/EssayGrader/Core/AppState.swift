import Foundation
import SwiftUI

enum AppConfig {
    static let defaultServerURL = "https://essaygrader.serveousercontent.com"
}

enum ConnectionMode: String, CaseIterable, Identifiable {
    case auto
    case serverOnly
    case directOnly

    var id: String { rawValue }

    var title: String {
        switch self {
        case .auto: return "自动（优先服务端，不可达时直连）"
        case .serverOnly: return "仅服务端"
        case .directOnly: return "仅直连大模型"
        }
    }

    var shortTitle: String {
        switch self {
        case .auto: return "自动"
        case .serverOnly: return "仅服务端"
        case .directOnly: return "仅直连"
        }
    }
}

struct LLMConfig: Equatable {
    var baseURL: String = ""
    var apiKey: String = ""
    var model: String = ""

    var isConfigured: Bool {
        !baseURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        !apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        !model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

enum LLMConfigStore {
    private static let baseURLKey = "llmBaseURL"
    private static let modelKey = "llmModel"
    private static let apiKeyKey = "llmAPIKey"

    static func load() -> LLMConfig {
        LLMConfig(
            baseURL: UserDefaults.standard.string(forKey: baseURLKey) ?? "https://api.deepseek.com/v1",
            apiKey: KeychainStore.get(apiKeyKey) ?? "",
            model: UserDefaults.standard.string(forKey: modelKey) ?? "deepseek-chat"
        )
    }

    static func save(_ cfg: LLMConfig) {
        UserDefaults.standard.set(cfg.baseURL.trimmingCharacters(in: .whitespacesAndNewlines), forKey: baseURLKey)
        UserDefaults.standard.set(cfg.model.trimmingCharacters(in: .whitespacesAndNewlines), forKey: modelKey)
        let key = cfg.apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if key.isEmpty {
            KeychainStore.delete(apiKeyKey)
        } else {
            KeychainStore.set(key, forKey: apiKeyKey)
        }
    }

    static func clearAPIKey() {
        KeychainStore.delete(apiKeyKey)
    }
}

@MainActor
final class AppState: ObservableObject {
    @Published var user: User?
    @Published var serverURL: String
    @Published var connectionMode: ConnectionMode
    @Published var isBootstrapping = true
    @Published var isOffline = false
    @Published var llmConfig: LLMConfig
    @Published var showDirectModeNotice = false
    @Published var isSyncing = false
    @Published var lastSyncMessage: String?
    @Published var lastSyncFailed = false
    @Published var pendingSyncCount = 0
    @Published var quotaStatus: QuotaStatus?

    let api: APIClient
    let offline: OfflineStore
    private var syncTask: Task<Void, Never>?

    private static let cachedUserKey = "cachedUserJSON"
    private static let cachedQuotaKey = "cachedQuotaStatusJSON"
    private static let directModeNoticeKey = "directModeNoticeAcknowledged"

    init() {
        let stored = UserDefaults.standard.string(forKey: "serverURL") ?? ""
        let isStale = stored.isEmpty
            || stored.hasPrefix("http://127.0.0.1")
            || stored.hasPrefix("http://localhost")
            || (stored != AppConfig.defaultServerURL && (
                stored.contains(".serveousercontent.com")
                || stored.contains(".lhr.life")
                || stored.contains(".pinggy-free.link")
                || stored.contains(".free.pinggy.net")
            ))
        let url = isStale ? AppConfig.defaultServerURL : stored
        self.serverURL = url
        self.connectionMode = ConnectionMode(rawValue: UserDefaults.standard.string(forKey: "connectionMode") ?? "auto") ?? .auto
        self.llmConfig = LLMConfigStore.load()
        self.api = APIClient(baseURL: url)
        self.offline = OfflineStore()
        if let data = UserDefaults.standard.data(forKey: Self.cachedQuotaKey) {
            self.quotaStatus = try? JSONDecoder().decode(QuotaStatus.self, from: data)
        }
        self.api.onTokensRefreshed = { access, refresh in
            KeychainStore.set(access, forKey: "accessToken")
            KeychainStore.set(refresh, forKey: "refreshToken")
        }
        self.api.onUnauthorized = { [weak self] in
            self?.clearSession(keepOfflineData: true)
        }
    }

    var isLoggedIn: Bool { user != nil }

    /// True when the app can talk to the school server right now.
    var isOnline: Bool { !isOffline && isLoggedIn }

    /// Direct / offline mode: pages stay the same, all data reads/writes go to the local store.
    var usesLocalData: Bool { !isOnline }

    /// Direct-only mode can be used without a server account.
    var canUseAppWithoutLogin: Bool { connectionMode == .directOnly }

    /// True when there is a logged-in server session that can receive locally-created data.
    var canSyncToServer: Bool {
        isOnline && connectionMode != .directOnly && KeychainStore.get("accessToken") != nil
    }

    var modeBadge: String {
        switch connectionMode {
        case .directOnly: return "直连模式"
        case .auto: return isOffline ? "直连模式" : ""
        case .serverOnly: return isOffline ? "离线（仅草稿）" : ""
        }
    }

    /// 「仅服务端」mode never calls an LLM from the device; other modes allow direct correction when offline.
    var allowsDirectLLM: Bool { connectionMode != .serverOnly }

    var activeRubricFallback: [RubricDimension] { DirectLLMClient.defaultDimensions }

    var quotaExceeded: Bool { quotaStatus?.isExceeded == true }

    var quotaBlockedMessage: String? {
        guard let status = quotaStatus, status.isExceeded else { return nil }
        return "AI 批改额度已用完（已用 \(fmtCNY(status.usedCny, digits: 4)) / 额度 \(fmtCNY(status.quotaCny, digits: 4))，按人民币计价）。请联系管理员调整额度或关闭额度限制。"
    }

    /// Pulls the current RMB quota status from the server (best effort; keeps cached status on failure).
    func refreshQuotaStatus() async {
        guard isLoggedIn, connectionMode != .directOnly else { return }
        do {
            let status = try await api.quotaStatus()
            applyQuotaStatus(status)
        } catch {
            // Quota refresh failures are non-fatal; server-side enforcement still applies.
        }
    }

    private func applyQuotaStatus(_ status: QuotaStatus) {
        quotaStatus = status
        if let data = try? JSONEncoder().encode(status) {
            UserDefaults.standard.set(data, forKey: Self.cachedQuotaKey)
        }
    }

    /// Adds an estimated direct-mode cost to the cached quota status; the server remains authoritative after sync.
    func noteLocalDirectUsage(_ usage: TokenUsagePayload?) {
        guard let usage, usage.hasTokens, let current = quotaStatus else { return }
        let cost = Double(usage.promptTokens ?? 0) / 1_000_000 * current.inputPriceCnyPerMillion
            + Double(usage.completionTokens ?? 0) / 1_000_000 * current.outputPriceCnyPerMillion
        guard cost > 0 else { return }
        let used = ((current.usedCny + cost) * 1_000_000).rounded() / 1_000_000
        let remaining = max(0, ((current.quotaCny - used) * 1_000_000).rounded() / 1_000_000)
        applyQuotaStatus(
            QuotaStatus(
                enabled: current.enabled,
                quotaCny: current.quotaCny,
                customQuotaCny: current.customQuotaCny,
                defaultQuotaCny: current.defaultQuotaCny,
                usedCny: used,
                remainingCny: remaining,
                exceeded: used >= current.quotaCny - 1e-9,
                inputPriceCnyPerMillion: current.inputPriceCnyPerMillion,
                outputPriceCnyPerMillion: current.outputPriceCnyPerMillion
            )
        )
    }

    func persistServerURL(_ url: String) {
        let trimmed = url.trimmingCharacters(in: .whitespacesAndNewlines)
        serverURL = trimmed
        UserDefaults.standard.set(trimmed, forKey: "serverURL")
        api.baseURL = trimmed
    }

    func setConnectionMode(_ mode: ConnectionMode) {
        connectionMode = mode
        UserDefaults.standard.set(mode.rawValue, forKey: "connectionMode")
        if mode == .directOnly {
            isOffline = true
            if !UserDefaults.standard.bool(forKey: Self.directModeNoticeKey) {
                showDirectModeNotice = true
            }
        } else {
            Task { await refreshConnectivity() }
        }
    }

    func acknowledgeDirectModeNotice() {
        UserDefaults.standard.set(true, forKey: Self.directModeNoticeKey)
        showDirectModeNotice = false
    }

    func saveLLM(_ cfg: LLMConfig) {
        llmConfig = cfg
        LLMConfigStore.save(cfg)
    }

    func bootstrap() async {
        isBootstrapping = true
        defer { isBootstrapping = false }
        if connectionMode == .directOnly {
            isOffline = true
            return
        }
        let reachable = await api.checkHealth()
        if reachable {
            isOffline = false
            api.baseURL = serverURL
            if let access = KeychainStore.get("accessToken"), let refresh = KeychainStore.get("refreshToken") {
                api.setTokens(access: access, refresh: refresh)
                do {
                    let me = try await api.me()
                    user = me
                    cacheUser(me)
                    await refreshQuotaStatus()
                    scheduleSync()
                } catch {
                    api.setTokens(access: nil, refresh: nil)
                }
            }
        } else {
            isOffline = true
            // Offline in auto / server-only mode: allow entering with the cached account to work on local drafts.
            if connectionMode != .directOnly, let cached = loadCachedUser() {
                user = cached
            }
        }
    }

    func login(login: String, password: String) async throws {
        api.baseURL = serverURL
        let token = try await api.login(login: login, password: password)
        adopt(token)
    }

    /// Returns a pending-approval message when the server requires admin review, or nil when logged in.
    @discardableResult
    func register(name: String, login: String, password: String, schoolName: String) async throws -> String? {
        api.baseURL = serverURL
        let result = try await api.register(name: name, login: login, password: password, schoolName: schoolName)
        if let access = result.accessToken, let refresh = result.refreshToken, let user = result.user {
            adopt(TokenResponse(accessToken: access, refreshToken: refresh, tokenType: result.tokenType ?? "bearer", user: user))
            return nil
        }
        return result.message ?? "注册申请已提交，请等待管理员审核通过后登录"
    }

    private func adopt(_ token: TokenResponse) {
        KeychainStore.set(token.accessToken, forKey: "accessToken")
        KeychainStore.set(token.refreshToken, forKey: "refreshToken")
        cacheUser(token.user)
        user = token.user
        isOffline = false
        Task { await refreshQuotaStatus() }
        scheduleSync()
    }

    func enterDirectMode() {
        setConnectionMode(.directOnly)
        isOffline = true
    }

    /// Refresh whether the server is reachable. Called when views appear / pull to refresh.
    @discardableResult
    func refreshConnectivity() async -> Bool {
        if connectionMode == .directOnly {
            isOffline = true
            return false
        }
        let reachable = await api.checkHealth()
        if reachable {
            api.baseURL = serverURL
            if let access = KeychainStore.get("accessToken"), let refresh = KeychainStore.get("refreshToken") {
                api.setTokens(access: access, refresh: refresh)
            }
            if user == nil, let cached = loadCachedUser() {
                user = cached
            }
            isOffline = false
            await syncIfNeeded()
            await refreshQuotaStatus()
        } else {
            isOffline = true
        }
        return reachable
    }

    // MARK: - Local -> server sync

    func refreshPendingSyncCount() {
        pendingSyncCount = offline.pendingSyncCount()
    }

    private func scheduleSync() {
        guard canSyncToServer else {
            refreshPendingSyncCount()
            return
        }
        Task { await self.syncIfNeeded() }
    }

    func syncIfNeeded() async {
        refreshPendingSyncCount()
        guard canSyncToServer else { return }
        if let existing = syncTask {
            await existing.value
            return
        }
        guard pendingSyncCount > 0 else { return }
        let task = Task { await self.performSync() }
        syncTask = task
        await task.value
        syncTask = nil
    }

    private func performSync() async {
        isSyncing = true
        lastSyncFailed = false
        defer {
            isSyncing = false
            refreshPendingSyncCount()
        }
        do {
            let count = try await LocalSyncManager(api: api, offline: offline, user: user).run()
            if count > 0 {
                lastSyncMessage = "已同步 \(count) 项本地数据到服务器"
                lastSyncFailed = false
            } else {
                lastSyncMessage = "本地没有待同步的数据"
            }
            await refreshQuotaStatus()
        } catch {
            lastSyncMessage = "同步失败：\(error.localizedDescription)（联网后会继续自动重试）"
            lastSyncFailed = true
        }
    }

    func logout() {
        clearSession(keepOfflineData: true)
    }

    private func clearSession(keepOfflineData: Bool) {
        api.setTokens(access: nil, refresh: nil)
        KeychainStore.delete("accessToken")
        KeychainStore.delete("refreshToken")
        UserDefaults.standard.removeObject(forKey: Self.cachedUserKey)
        UserDefaults.standard.removeObject(forKey: Self.cachedQuotaKey)
        quotaStatus = nil
        if !keepOfflineData {
            offline.wipeAll()
        }
        user = nil
    }

    private func cacheUser(_ u: User) {
        if let data = try? JSONEncoder().encode(u) {
            UserDefaults.standard.set(data, forKey: Self.cachedUserKey)
        }
    }

    private func loadCachedUser() -> User? {
        guard let data = UserDefaults.standard.data(forKey: Self.cachedUserKey) else { return nil }
        return try? JSONDecoder().decode(User.self, from: data)
    }
}
