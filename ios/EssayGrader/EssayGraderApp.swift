import SwiftUI

@main
struct EssayGraderApp: App {
    @StateObject private var app = AppState()

    init() {
        FS.configureAppearance()
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(app)
                .tint(FS.primary)
        }
    }
}

struct RootView: View {
    @EnvironmentObject var app: AppState
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        Group {
            if app.isBootstrapping {
                VStack(spacing: 16) {
                    FeishuIconBadge(icon: "square.and.pencil", color: FS.primary, size: 56)
                    ProgressView()
                        .tint(FS.primary)
                    Text("正在连接…")
                        .font(.subheadline)
                        .foregroundStyle(FS.textSecondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .feishuPage()
            } else if app.isLoggedIn || app.canUseAppWithoutLogin {
                MainView()
            } else {
                LoginView()
            }
        }
        .task { await app.bootstrap() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active, app.isLoggedIn {
                Task { await app.syncIfNeeded() }
            }
        }
        .alert("直连大模型模式", isPresented: $app.showDirectModeNotice) {
            Button("我已了解") { app.acknowledgeDirectModeNotice() }
        } message: {
            Text("直连模式下，作文原文会从本机直接发送到你配置的大模型供应商，不再经过学校服务器；任务与批改结果先保存在本机，登录并连通学校服务器后会自动同步到服务器。请勿在共用设备（iPad / iPhone）上保存个人 API Key，离开时可到「设置 → AI 模型」一键清除。有数据不出境 / 不出校要求的学校请指定合规供应商或改用服务端统一网关。")
        }
    }
}

struct MainView: View {
    @EnvironmentObject var app: AppState

    var body: some View {
        VStack(spacing: 0) {
            if !app.modeBadge.isEmpty {
                modeBar
            }
            if app.isSyncing {
                syncBar
            }
            TabView {
                TaskListView()
                    .tabItem { Label("任务", systemImage: "doc.text.fill") }
                StatsHomeView()
                    .tabItem { Label("学情", systemImage: "chart.bar.fill") }
                SettingsView()
                    .tabItem { Label("设置", systemImage: "gearshape.fill") }
            }
            .tint(FS.primary)
        }
        .onAppear { app.refreshPendingSyncCount() }
    }

    private var syncBar: some View {
        HStack(spacing: 8) {
            ProgressView()
                .controlSize(.mini)
                .tint(FS.primary)
            Text("正在同步本地数据到服务器…")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(FS.primary)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(FS.primarySoft)
    }

    private var modeBar: some View {
        HStack(spacing: 8) {
            Image(systemName: app.connectionMode == .serverOnly ? "wifi.slash" : "bolt.horizontal.circle.fill")
                .font(.system(size: 12, weight: .semibold))
            Text("\(app.modeBadge)：\(modeBarDetail)")
                .font(.system(size: 12, weight: .medium))
                .lineLimit(2)
            Spacer(minLength: 0)
        }
        .foregroundStyle(FS.warning)
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(FS.warningSoft)
    }

    private var modeBarDetail: String {
        let base: String
        switch app.connectionMode {
        case .directOnly: base = "本机直连大模型批改，数据保存在本机，登录并连通服务器后自动同步"
        case .auto: base = "服务器不可达，已切换为本机直连大模型批改"
        case .serverOnly: base = "仅可录入与暂存本地草稿，联网后再批改并同步"
        }
        guard app.pendingSyncCount > 0 else { return base }
        return "\(base)（待同步 \(app.pendingSyncCount) 项）"
    }
}
