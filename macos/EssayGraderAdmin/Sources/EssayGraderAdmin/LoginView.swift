import SwiftUI

struct LoginView: View {
    @EnvironmentObject var store: AdminStore
    @State private var server = ""
    @State private var login = ""
    @State private var password = ""
    @State private var didAppear = false
    @State private var showServer = false

    private var canSubmit: Bool {
        !store.loginBusy
            && !login.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !password.isEmpty
    }

    var body: some View {
        ZStack {
            LinearGradient(
                colors: [Color(hex: 0xEEF3FF), FS.bg, Color(hex: 0xEEF7F6)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            .ignoresSafeArea()

            VStack(spacing: 16) {
                Card(padding: 28) {
                    VStack(alignment: .leading, spacing: 18) {
                        HStack(spacing: 14) {
                            ZStack {
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .fill(LinearGradient(colors: [FS.primary, Color(hex: 0x5B8CFF)], startPoint: .topLeading, endPoint: .bottomTrailing))
                                    .frame(width: 52, height: 52)
                                Text("杏")
                                    .font(.system(size: 24, weight: .bold))
                                    .foregroundStyle(.white)
                            }
                            VStack(alignment: .leading, spacing: 3) {
                                Text("杏坛点睛")
                                    .font(.system(size: 22, weight: .bold))
                                    .foregroundStyle(FS.text)
                                Text("后台管理客户端")
                                    .font(.system(size: 13))
                                    .foregroundStyle(FS.text2)
                            }
                        }

                        VStack(alignment: .leading, spacing: 14) {
                            LabeledField(title: "管理员账号") {
                                TextField("请输入管理员账号", text: $login)
                                    .fsField()
                                    .onSubmit { Task { await submit() } }
                            }
                            LabeledField(title: "密码") {
                                SecureField("请输入密码", text: $password)
                                    .fsField()
                                    .onSubmit { Task { await submit() } }
                            }
                            if let error = store.loginError {
                                ErrorBanner(message: error)
                            }
                            FSButton(
                                title: store.loginBusy ? "登录中…" : "登录后台",
                                kind: .primary,
                                disabled: !canSubmit,
                                fullWidth: true
                            ) {
                                Task { await submit() }
                            }
                        }

                        DisclosureGroup(isExpanded: $showServer) {
                            LabeledField(title: "服务器地址", hint: "默认连接本机服务，也可填写公网或局域网地址") {
                                TextField("http://127.0.0.1:8000", text: $server)
                                    .fsField()
                            }
                            .padding(.top, 8)
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "server.rack")
                                    .font(.system(size: 12, weight: .medium))
                                    .foregroundStyle(FS.text2)
                                Text("服务器地址")
                                    .font(.system(size: 12, weight: .medium))
                                    .foregroundStyle(FS.text2)
                                Text(server.isEmpty ? store.serverURL : server)
                                    .font(.system(size: 11))
                                    .foregroundStyle(FS.text3)
                                    .lineLimit(1)
                            }
                        }
                        .tint(FS.text2)
                    }
                }
                .frame(width: 420)

                Text("仅具有管理员权限的账号可登录后台")
                    .font(.system(size: 12))
                    .foregroundStyle(FS.text3)
            }
            .padding(24)
        }
        .onAppear {
            if !didAppear {
                server = store.serverURL
                didAppear = true
            }
        }
    }

    private func submit() async {
        guard canSubmit else { return }
        let ok = await store.login(
            login: login.trimmingCharacters(in: .whitespacesAndNewlines),
            password: password,
            server: server
        )
        if ok {
            password = ""
        }
    }
}
