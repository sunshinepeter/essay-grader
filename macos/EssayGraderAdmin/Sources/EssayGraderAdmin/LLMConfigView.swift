import SwiftUI

struct LLMConfigView: View {
    @EnvironmentObject var store: AdminStore
    @State private var config: AdminLlmConfig?
    @State private var loading = true
    @State private var error: String?
    @State private var provider = "mock"
    @State private var baseURL = ""
    @State private var model = ""
    @State private var timeoutSec = "60"
    @State private var ocrProvider = "mock"
    @State private var apiKey = ""
    @State private var clearKey = false
    @State private var saving = false
    @State private var testing = false
    @State private var testOK: Bool?
    @State private var testMessage: String?
    @State private var loaded = false

    private let providers: [(String, String)] = [
        ("mock", "mock · 离线确定性输出（开发/演示/测试）"),
        ("openai", "openai · OpenAI 兼容 /chat/completions"),
        ("openai_compatible", "openai_compatible · 同 openai"),
    ]

    private let ocrProviders: [(String, String)] = [
        ("mock", "mock · 固定示例文本（不调用模型）"),
        ("openai_vision", "openai_vision · 视觉模型识图（旧版兜底）"),
        ("vision", "vision · 同 openai_vision"),
    ]

    var body: some View {
        PageScroll {
            if loading && config == nil {
                LoadingCard()
            } else if let error {
                ErrorBanner(message: error)
            } else {
                formCard
                infoCard
            }
        }
        .task(id: store.reloadTick) {
            await load()
        }
    }

    private var formCard: some View {
        Card {
            CardHeader(
                title: "AI 批改模型配置",
                desc: "修改后立即生效并持久化到数据库；环境变量中的 EG_ 配置作为初始默认值。"
            ) {
                if let config {
                    FSBadge(
                        text: config.apiKeyConfigured ? "API Key 已配置" : "API Key 未配置",
                        foreground: config.apiKeyConfigured ? FS.success : FS.warning,
                        background: config.apiKeyConfigured ? FS.successSoft : FS.warningSoft
                    )
                }
            }

            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .top, spacing: 14) {
                    LabeledField(title: "LLM Provider") {
                        Picker("", selection: $provider) {
                            ForEach(providers, id: \.0) { item in
                                Text(item.1).tag(item.0)
                            }
                        }
                        .labelsHidden()
                        .pickerStyle(.menu)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    LabeledField(title: "模型名称") {
                        TextField("例如 deepseek-chat", text: $model)
                            .fsField()
                    }
                }

                LabeledField(title: "Base URL") {
                    TextField("例如 https://api.deepseek.com/v1", text: $baseURL)
                        .fsField()
                }

                LabeledField(
                    title: "API Key",
                    hint: keyHint
                ) {
                    SecureField(
                        config?.apiKeyConfigured == true
                            ? (config?.apiKeyMasked ?? "") + " · 留空保持不变"
                            : "请输入 API Key",
                        text: $apiKey
                    )
                    .fsField()
                }

                HStack(alignment: .top, spacing: 14) {
                    LabeledField(title: "请求超时（秒）") {
                        TextField("60", text: $timeoutSec)
                            .fsField()
                            .frame(width: 140)
                    }
                    LabeledField(title: "OCR Provider（旧版服务端兜底）") {
                        Picker("", selection: $ocrProvider) {
                            ForEach(ocrProviders, id: \.0) { item in
                                Text(item.1).tag(item.0)
                            }
                        }
                        .labelsHidden()
                        .pickerStyle(.menu)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }

                Toggle(isOn: $clearKey) {
                    Text("清除已保存的 API Key")
                        .font(.system(size: 13))
                        .foregroundStyle(FS.text)
                }
                .toggleStyle(.checkbox)
                .tint(FS.danger)

                if let error {
                    ErrorBanner(message: error)
                }

                NoticeBanner(message: "提示：文本作文批改由 iOS App 在直连模式下直接调用用户自配模型；此处配置用于服务端批改与旧版 OCR 兜底。测试连接使用已保存的服务端配置，修改后请先保存。")

                HStack(spacing: 10) {
                    FSButton(title: saving ? "保存中…" : "保存配置", kind: .primary, disabled: saving || testing) {
                        Task { await save() }
                    }
                    FSButton(title: testing ? "测试中…" : "测试连接", systemImage: "bolt", kind: .secondary, disabled: saving || testing) {
                        Task { await test() }
                    }
                    Spacer()
                    if let updated = config?.updatedAt, !updated.isEmpty {
                        Text("上次更新：\(fmtDate(updated))")
                            .font(.system(size: 12))
                            .foregroundStyle(FS.text3)
                    }
                }

                if testing {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text("正在测试连接…")
                            .font(.system(size: 12))
                            .foregroundStyle(FS.text2)
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(FS.fill, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                } else if let testMessage {
                    Text(testMessage)
                        .font(.system(size: 12))
                        .foregroundStyle(testOK == true ? FS.success : FS.danger)
                        .lineSpacing(2)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(
                            (testOK == true ? FS.successSoft : FS.dangerSoft),
                            in: RoundedRectangle(cornerRadius: 9, style: .continuous)
                        )
                }
            }
        }
    }

    private var keyHint: String {
        if let config, config.apiKeyConfigured {
            return "当前已配置：\(config.apiKeyMasked)（出于安全原因不回显完整 Key，留空保持不变）。API Key 仅保存在服务端数据库，接口只返回掩码，不写入日志。"
        }
        return "当前尚未配置 API Key。API Key 仅保存在服务端数据库，接口只返回掩码，不写入日志，也不会在客户端回显。"
    }

    @ViewBuilder
    private var infoCard: some View {
        if let config {
            Card {
                Text("当前生效配置")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(FS.text)
                    .padding(.bottom, 4)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 220), spacing: 10)], spacing: 10) {
                    KVItem(label: "Provider", value: config.provider)
                    KVItem(label: "模型", value: config.model.isEmpty ? "—" : config.model)
                    KVItem(label: "Base URL", value: config.baseUrl.isEmpty ? "—" : config.baseUrl)
                    KVItem(label: "API Key", value: config.apiKeyConfigured ? config.apiKeyMasked : "未配置")
                    KVItem(label: "超时", value: "\(config.timeoutSec) 秒")
                    KVItem(label: "OCR Provider", value: config.ocrProvider)
                }
            }
        }
    }

    private func load() async {
        guard store.isAuthenticated else { return }
        loading = true
        error = nil
        do {
            let cfg: AdminLlmConfig = try await store.api.request("GET", "/api/admin/config/llm")
            apply(cfg)
        } catch {
            if (error as? APIError)?.statusCode != 401 {
                self.error = error.localizedDescription
            }
        }
        loading = false
    }

    private func apply(_ cfg: AdminLlmConfig) {
        config = cfg
        if !loaded {
            provider = cfg.provider
            baseURL = cfg.baseUrl
            model = cfg.model
            timeoutSec = String(cfg.timeoutSec)
            ocrProvider = cfg.ocrProvider
            loaded = true
        }
        apiKey = ""
        clearKey = false
    }

    private func save() async {
        guard let timeout = Int(timeoutSec.trimmingCharacters(in: .whitespacesAndNewlines)),
              (5...600).contains(timeout) else {
            error = "请求超时需为 5-600 秒"
            return
        }
        let trimmedBase = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedModel = model.trimmingCharacters(in: .whitespacesAndNewlines)
        if provider != "mock" && trimmedBase.isEmpty {
            error = "切换为真实模型时必须填写 Base URL"
            return
        }
        if provider != "mock" && trimmedModel.isEmpty {
            error = "切换为真实模型时必须填写模型名称"
            return
        }
        error = nil
        saving = true
        defer { saving = false }
        var body: [String: Any] = [
            "provider": provider,
            "base_url": trimmedBase,
            "model": trimmedModel,
            "timeout_sec": timeout,
            "ocr_provider": ocrProvider,
            "clear_api_key": clearKey,
        ]
        let trimmedKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedKey.isEmpty {
            body["api_key"] = trimmedKey
        }
        do {
            let updated: AdminLlmConfig = try await store.api.request("PUT", "/api/admin/config/llm", body: body)
            apply(updated)
            store.showToast("AI 模型配置已保存", kind: .ok)
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func test() async {
        testOK = nil
        testMessage = nil
        testing = true
        defer { testing = false }
        do {
            let res: LlmTestResponse = try await store.api.request("POST", "/api/admin/config/llm/test")
            testOK = res.ok
            if res.ok {
                var text = "连接成功"
                var extras: [String] = []
                if let p = res.provider, !p.isEmpty { extras.append(p) }
                if let m = res.model, !m.isEmpty { extras.append(m) }
                if !extras.isEmpty { text += "（\(extras.joined(separator: " · "))）" }
                if let latency = res.latencyMs { text += "，延迟 \(latency) ms" }
                let detail = res.reply?.isEmpty == false ? res.reply! : (res.message ?? "接口可用")
                testMessage = "\(text)：\(detail)"
            } else {
                testMessage = "连接失败：\(res.message ?? "未知错误")"
            }
        } catch {
            testOK = false
            testMessage = "测试失败：\(error.localizedDescription)"
        }
    }
}
