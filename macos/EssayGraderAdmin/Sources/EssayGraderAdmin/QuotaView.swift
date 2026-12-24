import SwiftUI

struct QuotaView: View {
    @EnvironmentObject var store: AdminStore
    @State private var config: AdminQuotaConfig?
    @State private var users: [AdminUser] = []
    @State private var usages: [AdminQuotaUsage] = []
    @State private var loading = true
    @State private var error: String?
    @State private var loaded = false
    @State private var enabled = false
    @State private var defaultQuota = "10"
    @State private var inputPrice = "2"
    @State private var outputPrice = "8"
    @State private var saving = false
    @State private var editingUser: AdminUser?

    var body: some View {
        PageScroll {
            if loading && config == nil {
                LoadingCard()
            } else if let error, config == nil {
                ErrorBanner(message: error)
            } else {
                configCard
                usersCard
                usagesCard
                if let error {
                    ErrorBanner(message: error)
                }
            }
        }
        .task(id: store.reloadTick) {
            await load()
        }
        .sheet(item: $editingUser) { user in
            QuotaEditSheet(user: user, defaultQuota: config?.defaultQuotaCny ?? 0) {
                Task { await load() }
            }
            .environmentObject(store)
        }
    }

    private var configCard: some View {
        Card {
            CardHeader(
                title: "全局额度控制",
                desc: "开启后，用户已用额度达到其额度上限时将无法再发起 AI 批改（服务端返回 402）；所有金额均以人民币（CNY）计价。"
            ) {
                if let config {
                    FSBadge(
                        text: config.enabled ? "额度控制已开启" : "额度控制已关闭",
                        foreground: config.enabled ? FS.success : FS.text2,
                        background: config.enabled ? FS.successSoft : FS.fill
                    )
                }
            }

            VStack(alignment: .leading, spacing: 14) {
                Toggle(isOn: $enabled) {
                    Text("启用按人民币计价的 AI 批改额度限制")
                        .font(.system(size: 13))
                        .foregroundStyle(FS.text)
                }
                .toggleStyle(.switch)
                .tint(FS.primary)

                HStack(alignment: .top, spacing: 14) {
                    LabeledField(title: "默认用户额度（人民币 元）") {
                        TextField("10", text: $defaultQuota)
                            .fsField()
                    }
                    LabeledField(title: "累计已用（全部用户）") {
                        TextField("", text: .constant(fmtCNY(config?.totalUsedCny, digits: 4)))
                            .fsField()
                            .disabled(true)
                            .opacity(0.7)
                    }
                }

                HStack(alignment: .top, spacing: 14) {
                    LabeledField(title: "输入 Token 单价（元 / 百万 Token）") {
                        TextField("2", text: $inputPrice)
                            .fsField()
                    }
                    LabeledField(title: "输出 Token 单价（元 / 百万 Token）") {
                        TextField("8", text: $outputPrice)
                            .fsField()
                    }
                }

                NoticeBanner(message: "费用按 Token 用量计算：输入 Token ÷ 1,000,000 × 输入单价 + 输出 Token ÷ 1,000,000 × 输出单价。服务端批改与 iOS 直连模式同步回服务器的批改结果都会按同一公式计费；额度控制关闭时仍会记录用量，但不会拦截批改。")

                HStack(spacing: 10) {
                    FSButton(title: saving ? "保存中…" : "保存配置", kind: .primary, disabled: saving) {
                        Task { await saveConfig() }
                    }
                    Spacer()
                    if let updated = config?.updatedAt, !updated.isEmpty {
                        Text("上次更新：\(fmtDate(updated))")
                            .font(.system(size: 12))
                            .foregroundStyle(FS.text3)
                    }
                }
            }
        }
    }

    private var usersCard: some View {
        Card {
            CardHeader(
                title: "用户额度（\(users.count) 位用户）",
                desc: "可为单个用户设置自定义额度（留空则跟随全局默认额度）；重置用量只清零已用金额，不删除历史消耗记录。"
            )

            if users.isEmpty {
                EmptyRow(text: "暂无用户")
            } else {
                VStack(spacing: 0) {
                    HStack(spacing: 10) {
                        Text("用户").frame(maxWidth: .infinity, alignment: .leading)
                        Text("额度类型").frame(width: 110, alignment: .leading)
                        Text("生效额度").frame(width: 92, alignment: .leading)
                        Text("已用").frame(width: 92, alignment: .leading)
                        Text("剩余").frame(width: 116, alignment: .leading)
                        Text("操作").frame(width: 168, alignment: .leading)
                    }
                    .font(.system(size: 12))
                    .foregroundStyle(FS.text2)
                    .padding(.vertical, 8)

                    ForEach(users) { user in
                        Rectangle().fill(FS.border).frame(height: 0.5)
                        userRow(user)
                    }
                }
            }
        }
    }

    private func userRow(_ user: AdminUser) -> some View {
        let exhausted = (config?.enabled ?? false) && user.used >= user.effectiveQuota - 1e-9
        let defaultQuota = config?.defaultQuotaCny ?? 0
        return HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(user.name)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(FS.text)
                    if user.id == store.me?.id {
                        FSBadge(text: "当前", foreground: FS.primary, background: FS.primarySoft, small: true)
                    }
                }
                Text("\(user.login) · ID \(user.id)")
                    .font(.system(size: 11))
                    .foregroundStyle(FS.text3)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            VStack(alignment: .leading, spacing: 2) {
                if user.hasCustomQuota {
                    FSBadge(text: "自定义", foreground: FS.primary, background: FS.primarySoft, small: true)
                    Text(fmtCNY(user.quotaCny, digits: 4))
                        .font(.system(size: 11))
                        .foregroundStyle(FS.text3)
                } else {
                    FSBadge(text: "跟随默认", foreground: FS.text2, background: FS.fill, small: true)
                    Text(fmtCNY(defaultQuota, digits: 4))
                        .font(.system(size: 11))
                        .foregroundStyle(FS.text3)
                }
            }
            .frame(width: 110, alignment: .leading)

            Text(fmtCNY(user.effectiveQuota, digits: 4))
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(FS.text)
                .frame(width: 92, alignment: .leading)

            Text(fmtCNY(user.used, digits: 4))
                .font(.system(size: 13))
                .foregroundStyle(FS.text)
                .frame(width: 92, alignment: .leading)

            HStack(spacing: 5) {
                Text(fmtCNY(user.remaining, digits: 4))
                    .font(.system(size: 13))
                    .foregroundStyle(exhausted ? FS.danger : FS.text)
                if exhausted {
                    FSBadge(text: "已用尽", foreground: FS.danger, background: FS.dangerSoft, small: true)
                }
            }
            .frame(width: 116, alignment: .leading)

            HStack(spacing: 5) {
                FSButton(title: "设置额度", kind: .secondary, small: true) {
                    editingUser = user
                }
                FSButton(title: "重置用量", kind: .ghost, small: true) {
                    Task { await resetUsage(user) }
                }
            }
            .frame(width: 168, alignment: .leading)
        }
        .padding(.vertical, 9)
    }

    private var usagesCard: some View {
        Card {
            CardHeader(
                title: "最近额度消耗（最新 \(usages.count) 条）",
                desc: "记录服务端批改与本地同步批改的 Token 用量与人民币费用。"
            )

            if usages.isEmpty {
                EmptyRow(text: "暂无额度消耗记录")
            } else {
                VStack(spacing: 0) {
                    HStack(spacing: 10) {
                        Text("时间").frame(width: 112, alignment: .leading)
                        Text("用户").frame(width: 120, alignment: .leading)
                        Text("来源").frame(width: 78, alignment: .leading)
                        Text("模型").frame(width: 110, alignment: .leading)
                        Text("输入 / 输出 Token").frame(maxWidth: .infinity, alignment: .leading)
                        Text("总 Token").frame(width: 72, alignment: .leading)
                        Text("费用").frame(width: 88, alignment: .leading)
                        Text("提交").frame(width: 64, alignment: .leading)
                    }
                    .font(.system(size: 12))
                    .foregroundStyle(FS.text2)
                    .padding(.vertical, 8)

                    ForEach(usages) { item in
                        Rectangle().fill(FS.border).frame(height: 0.5)
                        usageRow(item)
                    }
                }
            }
        }
    }

    private func usageRow(_ item: AdminQuotaUsage) -> some View {
        HStack(spacing: 10) {
            Text(fmtDate(item.createdAt))
                .font(.system(size: 12))
                .foregroundStyle(FS.text2)
                .frame(width: 112, alignment: .leading)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.userName)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(FS.text)
                Text(item.userLogin.isEmpty ? "—" : item.userLogin)
                    .font(.system(size: 11))
                    .foregroundStyle(FS.text3)
            }
            .frame(width: 120, alignment: .leading)
            FSBadge(
                text: item.source == "local_sync" ? "本地同步" : "服务端",
                foreground: item.source == "local_sync" ? FS.purple : FS.cyan,
                background: item.source == "local_sync" ? FS.purpleSoft : FS.cyanSoft,
                small: true
            )
            .frame(width: 78, alignment: .leading)
            Text(item.model.isEmpty ? "—" : item.model)
                .font(.system(size: 12))
                .foregroundStyle(FS.text2)
                .lineLimit(1)
                .frame(width: 110, alignment: .leading)
            Text("\(fmtTokens(item.promptTokens)) / \(fmtTokens(item.completionTokens))")
                .font(.system(size: 12))
                .foregroundStyle(FS.text2)
                .frame(maxWidth: .infinity, alignment: .leading)
            Text(fmtTokens(item.totalTokens))
                .font(.system(size: 12))
                .foregroundStyle(FS.text)
                .frame(width: 72, alignment: .leading)
            Text(fmtCNY(item.costCny, digits: 4))
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(FS.text)
                .frame(width: 88, alignment: .leading)
            Text(item.submissionId.map { "#\($0)" } ?? "—")
                .font(.system(size: 12))
                .foregroundStyle(FS.text2)
                .frame(width: 64, alignment: .leading)
        }
        .padding(.vertical, 8)
    }

    private func load() async {
        guard store.isAuthenticated else { return }
        loading = true
        error = nil
        do {
            async let cfgReq: AdminQuotaConfig = store.api.request("GET", "/api/admin/config/quota")
            async let usersReq: [AdminUser] = store.api.request("GET", "/api/admin/users")
            async let usagesReq: [AdminQuotaUsage] = store.api.request("GET", "/api/admin/quota/usages?limit=100")
            let (cfg, loadedUsers, loadedUsages) = try await (cfgReq, usersReq, usagesReq)
            config = cfg
            users = loadedUsers
            usages = loadedUsages
            if !loaded {
                loaded = true
                enabled = cfg.enabled
                defaultQuota = String(cfg.defaultQuotaCny)
                inputPrice = String(cfg.inputPriceCnyPerMillion)
                outputPrice = String(cfg.outputPriceCnyPerMillion)
            }
        } catch {
            if (error as? APIError)?.statusCode != 401 {
                self.error = error.localizedDescription
            }
        }
        loading = false
    }

    private func saveConfig() async {
        guard let defaultQuotaValue = Double(defaultQuota.trimmingCharacters(in: .whitespacesAndNewlines)),
              defaultQuotaValue >= 0, defaultQuotaValue <= 1_000_000 else {
            store.showToast("默认额度需为 0 - 1000000 元", kind: .err)
            return
        }
        guard let inputValue = Double(inputPrice.trimmingCharacters(in: .whitespacesAndNewlines)),
              inputValue >= 0, inputValue <= 100_000 else {
            store.showToast("输入 Token 单价需为 0 - 100000 元", kind: .err)
            return
        }
        guard let outputValue = Double(outputPrice.trimmingCharacters(in: .whitespacesAndNewlines)),
              outputValue >= 0, outputValue <= 100_000 else {
            store.showToast("输出 Token 单价需为 0 - 100000 元", kind: .err)
            return
        }
        saving = true
        defer { saving = false }
        do {
            let cfg: AdminQuotaConfig = try await store.api.request(
                "PUT",
                "/api/admin/config/quota",
                body: [
                    "enabled": enabled,
                    "default_quota_cny": defaultQuotaValue,
                    "input_price_cny_per_million": inputValue,
                    "output_price_cny_per_million": outputValue,
                ]
            )
            config = cfg
            defaultQuota = String(cfg.defaultQuotaCny)
            inputPrice = String(cfg.inputPriceCnyPerMillion)
            outputPrice = String(cfg.outputPriceCnyPerMillion)
            store.showToast("额度配置已保存", kind: .ok)
            await load()
        } catch {
            store.showToast(error.localizedDescription, kind: .err)
        }
    }

    private func resetUsage(_ user: AdminUser) async {
        let ok = await store.confirm(
            title: "重置已用额度",
            message: "确认将用户「\(user.name)」的已用额度清零吗？当前已用 \(fmtCNY(user.used, digits: 4))，历史消耗记录会保留。",
            confirmTitle: "确认重置"
        )
        guard ok else { return }
        do {
            let _: AdminUser = try await store.api.request(
                "PUT",
                "/api/admin/users/\(user.id)/quota",
                body: ["reset_used": true]
            )
            store.showToast("已用额度已重置", kind: .ok)
            await load()
        } catch {
            store.showToast(error.localizedDescription, kind: .err)
        }
    }
}

private struct QuotaEditSheet: View {
    @EnvironmentObject var store: AdminStore
    @Environment(\.dismiss) private var dismiss
    let user: AdminUser
    let defaultQuota: Double
    let onSaved: () -> Void

    @State private var quotaText = ""
    @State private var error: String?
    @State private var saving = false
    @State private var loaded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("设置用户额度 · \(user.name)")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(FS.text)

            VStack(alignment: .leading, spacing: 12) {
                LabeledField(
                    title: "自定义额度（人民币 元）",
                    hint: "留空表示跟随全局默认额度（当前 \(fmtCNY(defaultQuota, digits: 4))）。填写 0 表示明确的零额度，将不允许继续批改。"
                ) {
                    TextField("留空 = 跟随默认额度", text: $quotaText)
                        .fsField()
                }
                NoticeBanner(message: "当前已用 \(fmtCNY(user.used, digits: 4))，生效额度 \(fmtCNY(user.effectiveQuota, digits: 4))。修改额度不会清除已用金额；如需清零请使用「重置用量」。")
                if let error {
                    ErrorBanner(message: error)
                }
            }

            HStack(spacing: 10) {
                Spacer()
                FSButton(title: "取消", kind: .ghost) {
                    dismiss()
                }
                FSButton(title: saving ? "保存中…" : "保存额度", kind: .primary, disabled: saving) {
                    Task { await save() }
                }
            }
        }
        .padding(24)
        .frame(width: 460)
        .background(FS.card)
        .onAppear {
            guard !loaded else { return }
            loaded = true
            if let custom = user.quotaCny {
                quotaText = String(custom)
            }
        }
    }

    private func save() async {
        let raw = quotaText.trimmingCharacters(in: .whitespacesAndNewlines)
        let value: Any
        if raw.isEmpty {
            value = NSNull()
        } else {
            guard let number = Double(raw), number >= 0, number <= 1_000_000 else {
                error = "额度需为 0 - 1000000 元"
                return
            }
            value = number
        }
        saving = true
        error = nil
        defer { saving = false }
        do {
            let _: AdminUser = try await store.api.request(
                "PUT",
                "/api/admin/users/\(user.id)/quota",
                body: ["quota_cny": value]
            )
            store.showToast(raw.isEmpty ? "已恢复跟随全局默认额度" : "用户额度已更新", kind: .ok)
            onSaved()
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }
}
