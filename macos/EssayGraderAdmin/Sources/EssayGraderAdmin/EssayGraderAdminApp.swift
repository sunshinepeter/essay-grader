import SwiftUI

@main
struct EssayGraderAdminApp: App {
    @StateObject private var store = AdminStore()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(store)
                .frame(minWidth: 1120, minHeight: 720)
                .preferredColorScheme(.light)
        }
        .defaultSize(width: 1360, height: 880)
        .windowToolbarStyle(.unified(showsTitle: false))
        .commands {
            CommandGroup(replacing: .newItem) {}
        }
    }
}

struct RootView: View {
    @EnvironmentObject var store: AdminStore

    var body: some View {
        ZStack {
            FS.bg.ignoresSafeArea()
            if store.isCheckingSession {
                VStack(spacing: 12) {
                    ProgressView()
                        .controlSize(.large)
                    Text("正在验证登录状态…")
                        .font(.system(size: 13))
                        .foregroundStyle(FS.text2)
                }
            } else if store.isAuthenticated {
                ShellView()
            } else {
                LoginView()
            }
        }
        .overlay(alignment: .topTrailing) {
            if let toast = store.toast {
                ToastBanner(message: toast)
                    .padding(.top, 16)
                    .padding(.trailing, 20)
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .zIndex(10)
            }
        }
        .animation(.easeOut(duration: 0.18), value: store.toast)
        .sheet(item: $store.confirmRequest) { request in
            ConfirmSheet(request: request)
                .environmentObject(store)
        }
        .task {
            await store.bootstrap()
        }
    }
}
