import SwiftUI
import UIKit

struct SettingsView: View {
    @EnvironmentObject var app: AppState

    @State private var serverDraft = ""
    @State private var serverMessage: String?
    @State private var serverOK = false
    @State private var testingServer = false

    @State private var llmBase = ""
    @State private var llmModel = ""
    @State private var llmKey = ""
    @State private var llmMessage: String?
    @State private var llmOK = false
    @State private var testingLLM = false

    var body: some View {
        NavigationStack {
            Form {
                accountSection
                syncSection
                quotaSection
                serverSection
                llmSection
                aboutSection
            }
            .scrollContentBackground(.hidden)
            .background(FS.bg.ignoresSafeArea())
            .tint(FS.primary)
            .environment(\.defaultMinListRowHeight, 44)
            .navigationTitle("设置")
            .navigationBarTitleDisplayMode(.inline)
            .onAppear {
                loadDrafts()
                app.refreshPendingSyncCount()
                Task { await app.refreshQuotaStatus() }
            }
        }
    }

    // MARK: - Sections

    @ViewBuilder
    private var accountSection: some View {
        Section {
            if let user = app.user {
                HStack(spacing: 12) {
                    ZStack {
                        Circle()
                            .fill(
                                LinearGradient(
                                    colors: [FS.primary, Color(UIColor(hex: 0x5B8CFF))],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            )
                            .frame(width: 48, height: 48)
                        Text(String(user.name.prefix(1)))
                            .font(.system(size: 20, weight: .semibold))
                            .foregroundStyle(.white)
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        Text(user.name)
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundStyle(FS.textPrimary)
                        Text("\(user.login) · \(user.isAdmin ? "管理员" : "教师")")
                            .font(.footnote)
                            .foregroundStyle(FS.textSecondary)
                    }
                    Spacer(minLength: 4)
                    StatusChip(text: app.isOnline ? "已连接" : app.connectionMode.shortTitle, color: app.isOnline ? FS.success : FS.warning)
                }
                .padding(.vertical, 4)
                LabeledContent("当前模式", value: app.connectionMode.title)
                Button("退出登录", role: .destructive) {
                    app.logout()
                }
                .fontWeight(.medium)
            } else {
                HStack(spacing: 12) {
                    FeishuIconBadge(icon: "bolt.horizontal.circle.fill", color: FS.warning, size: 46)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("直连模式")
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundStyle(FS.textPrimary)
                        Text("未登录服务器")
                            .font(.footnote)
                            .foregroundStyle(FS.textSecondary)
                    }
                    Spacer(minLength: 4)
                    StatusChip(text: "本机", color: FS.warning)
                }
                .padding(.vertical, 4)
                Text("无需服务器账号：任务、作文与批改结果均保存在本机，批改由 App 直接调用下方配置的大模型接口完成。")
                    .font(.footnote)
                    .foregroundStyle(FS.textSecondary)
                    .lineSpacing(2)
                Button("返回登录页") {
                    app.setConnectionMode(.auto)
                    Task { await app.bootstrap() }
                }
                .fontWeight(.medium)
            }
        } header: {
            Text("账号")
        }
        .listRowBackground(FS.card)
    }

    @ViewBuilder
    private var syncSection: some View {
        Section {
            LabeledContent("待同步本地数据", value: "\(app.pendingSyncCount) 项")
            if let msg = app.lastSyncMessage {
                Text(msg)
                    .font(.footnote)
                    .foregroundStyle(app.lastSyncFailed ? FS.danger : FS.success)
                    .lineSpacing(2)
            }
            Button(app.isSyncing ? "正在同步…" : "立即同步到服务器") {
                Task { await app.syncIfNeeded() }
            }
            .disabled(app.isSyncing || !app.canSyncToServer || app.pendingSyncCount == 0)
            .fontWeight(.medium)
        } header: {
            Text("本地数据同步")
        } footer: {
            Text(app.canSyncToServer
                 ? "在直连 / 离线模式下创建的班级、学生、任务、作文、图片以及本地 AI 批改与复核结果，会在连上服务器后自动按顺序同步到服务器，并把本地数据替换为服务器记录；同步失败时会保留本地数据，联网后自动重试。"
                 : "当前未连接服务器或未登录。本地保存的班级、学生、任务、作文、图片、AI 批改与复核结果会保留在本机，登录服务器并连接后会自动同步到服务器。")
                .foregroundStyle(FS.textSecondary)
        }
        .listRowBackground(FS.card)
    }

    @ViewBuilder
    private var quotaSection: some View {
        Section {
            if let quota = app.quotaStatus {
                LabeledContent("额度控制", value: quota.enabled ? "已开启" : "已关闭")
                LabeledContent(
                    "生效额度",
                    value: "\(fmtCNY(quota.quotaCny, digits: 4))（\(quota.customQuotaCny == nil ? "默认" : "自定义")）"
                )
                LabeledContent("已用额度", value: fmtCNY(quota.usedCny, digits: 4))
                LabeledContent("剩余额度", value: fmtCNY(quota.remainingCny, digits: 4))
                LabeledContent(
                    "计价单价",
                    value: "输入 \(fmtCNY(quota.inputPriceCnyPerMillion)) / 输出 \(fmtCNY(quota.outputPriceCnyPerMillion)) 每百万 Token"
                )
                if quota.isExceeded {
                    WarningBanner(message: app.quotaBlockedMessage ?? "AI 批改额度已用完，请联系管理员调整额度或关闭额度限制。")
                }
            } else {
                Text("登录并连接服务器后可查看人民币额度；本地直连批改的 Token 用量会在同步到服务器后计费并计入额度。")
                    .font(.footnote)
                    .foregroundStyle(FS.textSecondary)
                    .lineSpacing(2)
            }
            Button("刷新额度") {
                Task { await app.refreshQuotaStatus() }
            }
            .disabled(!app.isOnline)
        } header: {
            Text("AI 批改额度（人民币）")
        } footer: {
            Text("额度由学校后台统一开关并按人民币计价；额度用完后无法发起新的 AI 批改。服务端批改实时扣减，直连 / 离线批改在同步到服务器后按 Token 用量扣减。直连模式使用本机配置的 API Key，但为了与后台额度一致，App 会缓存最近一次获取的额度状态并在本地提前拦截。")
                .foregroundStyle(FS.textSecondary)
        }
        .listRowBackground(FS.card)
    }

    private var serverSection: some View {
        Section {
            TextField("服务器地址", text: $serverDraft)
                .keyboardType(.URL)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            Picker("连接模式", selection: Binding(
                get: { app.connectionMode },
                set: { app.setConnectionMode($0) }
            )) {
                ForEach(ConnectionMode.allCases) { mode in
                    Text(mode.title).tag(mode)
                }
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) {
                    serverTestButton
                    serverTestMessage
                }
                VStack(alignment: .leading, spacing: 8) {
                    serverTestButton
                    serverTestMessage
                }
            }
        } header: {
            Text("服务器")
        } footer: {
            Text("自动：优先连接服务器，不可达时自动切换为直连大模型模式；仅服务端：始终使用服务器，不可达时仅允许录入与暂存本地草稿；仅直连大模型：不连接服务器，直接在本机批改。")
                .foregroundStyle(FS.textSecondary)
        }
        .listRowBackground(FS.card)
    }

    private var llmSection: some View {
        Section {
            TextField("Base URL，例如 https://api.deepseek.com/v1", text: $llmBase)
                .keyboardType(.URL)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            TextField("模型名称，例如 deepseek-chat", text: $llmModel)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            SecureField("API Key", text: $llmKey)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) {
                    llmActionButtons
                }
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 10) {
                        Button("保存配置") { saveLLM() }
                            .buttonStyle(FeishuPrimaryButtonStyle(height: 36, fontSize: 13, cornerRadius: 9, horizontalPadding: 12))
                        Button(testingLLM ? "测试中…" : "测试连接") {
                            Task { await testLLM() }
                        }
                        .buttonStyle(FeishuSecondaryButtonStyle(height: 36, fontSize: 13, cornerRadius: 9, horizontalPadding: 12))
                        .disabled(testingLLM)
                    }
                    Button("清除 Key", role: .destructive) { clearKey() }
                        .buttonStyle(FeishuDangerButtonStyle(height: 36, fontSize: 13, cornerRadius: 9, horizontalPadding: 12))
                }
            }
            if let llmMessage {
                Text(llmMessage)
                    .font(.footnote)
                    .foregroundStyle(llmOK ? FS.success : FS.danger)
                    .lineSpacing(2)
            }
            if app.llmConfig.isConfigured {
                LabeledContent("当前生效", value: "\(app.llmConfig.model) @ \(app.llmConfig.baseURL)")
            }
        } header: {
            Text("AI 模型（直连模式）")
        } footer: {
            Text("用于服务器不可达 / 直连模式下的作文批改。Base URL 需为 OpenAI 兼容接口（将请求 {Base URL}/chat/completions），支持 response_format=json_object 的模型效果最佳。直连模式下作文原文会直接发送到所选 LLM 供应商；有数据不出境 / 不出校要求的学校请指定合规供应商或改用服务端统一网关。请勿在共用设备（iPad / iPhone）上保存个人 API Key，离开时可点「清除 Key」。API Key 仅保存在本机 Keychain，不会上传到服务器，也不会写入日志。")
                .foregroundStyle(FS.textSecondary)
        }
        .listRowBackground(FS.card)
    }

    private var aboutSection: some View {
        Section("关于") {
            LabeledContent("版本", value: "0.2.0")
            LabeledContent("连接模式", value: app.connectionMode.shortTitle)
            Text("服务端模式：登录后由学校服务器统一调用大模型批改，支持班级、任务、复核、导出与学情。直连模式：App 直接调用你配置的大模型接口批改文本作文，数据仅保存在本机。手写拍照文字识别在手机本地完成（Apple Vision），离线可用且不消耗大模型 token。")
                .font(.footnote)
                .foregroundStyle(FS.textSecondary)
                .lineSpacing(2)
        }
        .listRowBackground(FS.card)
    }

    // MARK: - Actions

    private var serverTestButton: some View {
        Button(testingServer ? "测试中…" : "保存并测试连接") {
            Task { await testServer() }
        }
        .buttonStyle(FeishuSecondaryButtonStyle(height: 36, fontSize: 13, cornerRadius: 9, horizontalPadding: 12))
        .disabled(testingServer)
    }

    @ViewBuilder
    private var serverTestMessage: some View {
        if let serverMessage {
            Text(serverMessage)
                .font(.footnote)
                .foregroundStyle(serverOK ? FS.success : FS.danger)
        }
    }

    @ViewBuilder
    private var llmActionButtons: some View {
        Button("保存配置") { saveLLM() }
            .buttonStyle(FeishuPrimaryButtonStyle(height: 36, fontSize: 13, cornerRadius: 9, horizontalPadding: 12))
        Button(testingLLM ? "测试中…" : "测试连接") {
            Task { await testLLM() }
        }
        .buttonStyle(FeishuSecondaryButtonStyle(height: 36, fontSize: 13, cornerRadius: 9, horizontalPadding: 12))
        .disabled(testingLLM)
        Button("清除 Key", role: .destructive) { clearKey() }
            .buttonStyle(FeishuDangerButtonStyle(height: 36, fontSize: 13, cornerRadius: 9, horizontalPadding: 12))
    }

    private func loadDrafts() {
        serverDraft = app.serverURL
        llmBase = app.llmConfig.baseURL
        llmModel = app.llmConfig.model
        llmKey = app.llmConfig.apiKey
    }

    private func testServer() async {
        testingServer = true
        serverOK = false
        serverMessage = "正在测试…"
        defer { testingServer = false }
        app.persistServerURL(serverDraft)
        let ok: Bool
        if app.connectionMode == .directOnly {
            ok = await app.api.checkHealth()
        } else {
            ok = await app.refreshConnectivity()
        }
        serverOK = ok
        if ok {
            serverMessage = "连接正常"
        } else {
            app.isOffline = app.connectionMode != .directOnly
            serverMessage = "无法连接服务器"
        }
    }

    private func saveLLM() {
        let cfg = LLMConfig(
            baseURL: llmBase.trimmingCharacters(in: .whitespacesAndNewlines),
            apiKey: llmKey.trimmingCharacters(in: .whitespacesAndNewlines),
            model: llmModel.trimmingCharacters(in: .whitespacesAndNewlines)
        )
        app.saveLLM(cfg)
        llmBase = cfg.baseURL
        llmModel = cfg.model
        llmKey = cfg.apiKey
        llmOK = cfg.isConfigured
        llmMessage = cfg.isConfigured ? "已保存（API Key 已存入 Keychain）" : "已保存，但尚未填写完整，直连批改暂不可用"
    }

    private func clearKey() {
        llmKey = ""
        let cfg = LLMConfig(
            baseURL: llmBase.trimmingCharacters(in: .whitespacesAndNewlines),
            apiKey: "",
            model: llmModel.trimmingCharacters(in: .whitespacesAndNewlines)
        )
        app.saveLLM(cfg)
        llmOK = true
        llmMessage = "已清除 API Key"
    }

    private func testLLM() async {
        let cfg = LLMConfig(
            baseURL: llmBase.trimmingCharacters(in: .whitespacesAndNewlines),
            apiKey: llmKey.trimmingCharacters(in: .whitespacesAndNewlines),
            model: llmModel.trimmingCharacters(in: .whitespacesAndNewlines)
        )
        guard cfg.isConfigured else {
            llmOK = false
            llmMessage = "请先完整填写 Base URL、模型名称与 API Key"
            return
        }
        app.saveLLM(cfg)
        testingLLM = true
        llmOK = false
        llmMessage = "正在测试连接…"
        defer { testingLLM = false }
        do {
            let outcome = try await DirectLLMClient(config: cfg).testConnection()
            llmOK = true
            let preview = String(outcome.reply.prefix(40))
            llmMessage = preview.isEmpty
                ? "连接成功（延迟 \(outcome.latencyMs) ms；模型返回为空，但接口可用）"
                : "连接成功（延迟 \(outcome.latencyMs) ms），模型回复：\(preview)"
        } catch {
            llmOK = false
            llmMessage = error.localizedDescription
        }
    }
}
