import SwiftUI
import UIKit

enum AuthMode: String, CaseIterable, Identifiable {
    case login
    case register

    var id: String { rawValue }
    var title: String { self == .login ? "登录" : "注册" }
}

struct LoginView: View {
    @EnvironmentObject var app: AppState
    @Environment(\.horizontalSizeClass) private var hSize
    @State private var mode: AuthMode = .login
    @State private var name = ""
    @State private var login = ""
    @State private var schoolName = ""
    @State private var password = ""
    @State private var confirmPassword = ""
    @State private var errorMessage: String?
    @State private var infoMessage: String?
    @State private var busy = false
    @State private var showServer = false
    @State private var serverDraft = ""
    @State private var serverStatus: String?
    @State private var serverOK = false

    var body: some View {
        Group {
            if hSize == .compact {
                compactBody
            } else {
                HStack(spacing: 0) {
                    brandPane
                    Rectangle()
                        .fill(FS.separator)
                        .frame(width: 0.5)
                        .ignoresSafeArea()
                    formPane
                }
            }
        }
        .onAppear {
            if serverDraft.isEmpty { serverDraft = app.serverURL }
        }
    }

    private var compactBody: some View {
        ZStack {
            FS.bg.ignoresSafeArea()
            ScrollView {
                VStack(spacing: 20) {
                    brandHeader
                    formContent
                }
                .padding(.horizontal, 20)
                .padding(.top, 32)
                .padding(.bottom, 32)
                .frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.interactively)
        }
    }

    private var brandIcon: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [FS.primary, Color(UIColor(hex: 0x5B8CFF))],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .frame(width: 68, height: 68)
                .shadow(color: FS.primary.opacity(0.28), radius: 14, y: 6)
            Image(systemName: "square.and.pencil")
                .font(.system(size: 30, weight: .semibold))
                .foregroundStyle(.white)
        }
    }

    private var brandHeader: some View {
        VStack(spacing: 10) {
            brandIcon
            Text("杏坛点睛")
                .font(.system(size: 26, weight: .bold))
                .foregroundStyle(FS.textPrimary)
            Text("面向中小学语文教师的作文批改工作台")
                .font(.subheadline)
                .foregroundStyle(FS.textSecondary)
                .multilineTextAlignment(.center)
        }
        .padding(.bottom, 4)
    }

    private var brandPane: some View {
        VStack(alignment: .leading, spacing: 18) {
            Spacer()
            brandIcon
            Text("杏坛点睛")
                .font(.system(size: 38, weight: .bold))
                .foregroundStyle(FS.textPrimary)
            Text("面向中小学语文教师的作文批改工作台")
                .font(.title3)
                .foregroundStyle(FS.textSecondary)
            VStack(alignment: .leading, spacing: 12) {
                feature("sparkles", "AI 初评 + 教师复核，评分有据可依")
                feature("text.magnifyingglass", "逐句批注，自动引用原文并高亮定位")
                feature("chart.bar.fill", "任务与班级学情统计，一键导出 PDF / CSV")
                feature("wifi.slash", "服务器不可达时可直连大模型，离线也能批改")
            }
            .padding(.top, 8)
            Spacer()
            Text("版本 0.2.0")
                .font(.footnote)
                .foregroundStyle(FS.textTertiary)
        }
        .padding(48)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .background(
            LinearGradient(colors: [FS.primarySoft, FS.bg], startPoint: .topLeading, endPoint: .bottomTrailing)
                .ignoresSafeArea()
        )
    }

    private func feature(_ icon: String, _ text: String) -> some View {
        HStack(spacing: 12) {
            FeishuIconBadge(icon: icon, color: FS.primary, size: 34)
            Text(text)
                .font(.system(size: 15))
                .foregroundStyle(FS.textPrimary)
        }
    }

    private var formPane: some View {
        ScrollView {
            formContent
                .padding(40)
                .frame(maxWidth: 520)
                .frame(maxWidth: .infinity)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(FS.bg.ignoresSafeArea())
    }

    private var formContent: some View {
        VStack(alignment: .leading, spacing: 16) {
            Picker("登录或注册", selection: $mode) {
                ForEach(AuthMode.allCases) { m in
                    Text(m.title).tag(m)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .onChange(of: mode) { _, _ in
                errorMessage = nil
                infoMessage = nil
            }

            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(mode == .login ? "教师登录" : "注册教师账号")
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(FS.textPrimary)
                    Text(mode == .login
                         ? "登录后由学校服务器统一管理班级、任务、批改与导出。"
                         : "提交注册申请后需管理员审核通过才能登录。同一学校的老师填写相同学校名称即可共享学校信息；不填则创建个人学校。")
                        .font(.footnote)
                        .foregroundStyle(FS.textSecondary)
                        .lineSpacing(2)
                }

                VStack(alignment: .leading, spacing: 10) {
                    if mode == .register {
                        TextField("姓名", text: $name)
                            .textContentType(.name)
                            .font(.system(size: 15))
                            .feishuFieldBackground()
                    }
                    if mode == .register {
                        OrganizationNameField(placeholder: "学校名称（可选）", text: $schoolName)
                            .frame(minHeight: 20)
                            .feishuFieldBackground()
                    }
                    TextField("账号（2-64 个字符）", text: $login)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .textContentType(.username)
                        .font(.system(size: 15))
                        .feishuFieldBackground()
                    SecureField(mode == .login ? "密码" : "密码（至少 6 位）", text: $password)
                        .textContentType(mode == .login ? .password : .newPassword)
                        .font(.system(size: 15))
                        .feishuFieldBackground()
                    if mode == .register {
                        SecureField("确认密码", text: $confirmPassword)
                            .textContentType(.newPassword)
                            .font(.system(size: 15))
                            .feishuFieldBackground()
                    }
                }

                if let errorMessage {
                    ErrorBanner(message: errorMessage)
                }
                if let infoMessage {
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 14, weight: .semibold))
                            .padding(.top, 1)
                        Text(infoMessage)
                            .font(.footnote)
                            .lineSpacing(2)
                        Spacer(minLength: 0)
                    }
                    .foregroundStyle(FS.success)
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(FS.successSoft, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }

                Button {
                    Task {
                        if mode == .login {
                            await doLogin()
                        } else {
                            await doRegister()
                        }
                    }
                } label: {
                    HStack(spacing: 8) {
                        if busy {
                            ProgressView()
                                .tint(.white)
                        }
                        Text(busy ? (mode == .login ? "登录中…" : "提交中…") : (mode == .login ? "登录" : "提交注册"))
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(FeishuPrimaryButtonStyle())
                .disabled(!canSubmit)
            }
            .feishuCard(padding: 18)

            DisclosureGroup(isExpanded: $showServer) {
                VStack(alignment: .leading, spacing: 10) {
                    TextField("服务器地址，例如 http://192.168.1.10:8000", text: $serverDraft)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .font(.system(size: 14))
                        .feishuFieldBackground(radius: 10)
                    HStack(spacing: 10) {
                        Button("保存并测试连接") {
                            Task { await testServer() }
                        }
                        .buttonStyle(FeishuSecondaryButtonStyle(height: 36, fontSize: 13, horizontalPadding: 12))
                        if let serverStatus {
                            Text(serverStatus)
                                .font(.footnote.weight(.medium))
                                .foregroundStyle(serverOK ? FS.success : FS.danger)
                        }
                    }
                }
                .padding(.top, 10)
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "server.rack")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(FS.textSecondary)
                    Text("服务器地址")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(FS.textPrimary)
                    Text(app.serverURL)
                        .font(.caption)
                        .foregroundStyle(FS.textSecondary)
                        .lineLimit(1)
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(FS.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(FS.border.opacity(0.75), lineWidth: 0.5)
            )

            VStack(alignment: .leading, spacing: 10) {
                Button {
                    app.enterDirectMode()
                } label: {
                    Label("无法连接服务器？进入直连大模型模式", systemImage: "bolt.horizontal.circle.fill")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(FS.primary)
                        .frame(maxWidth: .infinity)
                        .frame(height: 40)
                        .background(FS.primarySoft, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
                .buttonStyle(.plain)
                Text("直连模式无需服务器与账号：App 直接调用你在「设置 → AI 模型」中配置的大模型接口完成批改，数据仅保存在本机。")
                    .font(.footnote)
                    .foregroundStyle(FS.textSecondary)
                    .lineSpacing(2)
            }
        }
    }

    private var canSubmit: Bool {
        if busy { return false }
        if login.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || password.isEmpty { return false }
        if mode == .register {
            return !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                && !confirmPassword.isEmpty
        }
        return true
    }

    private func doLogin() async {
        busy = true
        errorMessage = nil
        infoMessage = nil
        defer { busy = false }
        do {
            try await app.login(login: login.trimmingCharacters(in: .whitespacesAndNewlines), password: password)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func doRegister() async {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedLogin = login.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else {
            errorMessage = "请填写姓名"
            return
        }
        guard trimmedLogin.count >= 2 else {
            errorMessage = "账号至少 2 个字符"
            return
        }
        guard password.count >= 6 else {
            errorMessage = "密码至少 6 位"
            return
        }
        guard password == confirmPassword else {
            errorMessage = "两次输入的密码不一致"
            return
        }
        busy = true
        errorMessage = nil
        infoMessage = nil
        defer { busy = false }
        do {
            let pendingMessage = try await app.register(
                name: trimmedName,
                login: trimmedLogin,
                password: password,
                schoolName: schoolName.trimmingCharacters(in: .whitespacesAndNewlines)
            )
            if let pendingMessage {
                infoMessage = pendingMessage
                password = ""
                confirmPassword = ""
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func testServer() async {        serverStatus = "正在测试…"
        serverOK = false
        app.persistServerURL(serverDraft)
        let ok = await app.api.checkHealth()
        serverOK = ok
        if ok {
            app.isOffline = false
            serverStatus = "连接正常"
        } else {
            serverStatus = "无法连接服务器"
        }
    }
}

private struct OrganizationNameField: UIViewRepresentable {
    let placeholder: String
    @Binding var text: String

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeUIView(context: Context) -> UITextField {
        let field = UITextField()
        field.placeholder = placeholder
        field.font = .systemFont(ofSize: 15)
        field.textColor = .label
        field.borderStyle = .none
        field.backgroundColor = .clear
        field.keyboardType = .default
        field.autocapitalizationType = .none
        field.autocorrectionType = .no
        field.spellCheckingType = .no
        field.textContentType = nil
        field.returnKeyType = .done
        field.delegate = context.coordinator
        field.addTarget(context.coordinator, action: #selector(Coordinator.editingChanged(_:)), for: .editingChanged)
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return field
    }

    func updateUIView(_ uiView: UITextField, context: Context) {
        context.coordinator.parent = self
        if uiView.markedTextRange == nil, uiView.text != text {
            uiView.text = text
        }
    }

    final class Coordinator: NSObject, UITextFieldDelegate {
        var parent: OrganizationNameField

        init(_ parent: OrganizationNameField) {
            self.parent = parent
        }

        @objc func editingChanged(_ sender: UITextField) {
            parent.text = sender.text ?? ""
        }

        func textFieldShouldReturn(_ textField: UITextField) -> Bool {
            textField.resignFirstResponder()
            return true
        }
    }
}
