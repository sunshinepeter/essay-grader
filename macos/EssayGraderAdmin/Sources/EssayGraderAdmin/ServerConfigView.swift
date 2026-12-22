import SwiftUI

struct ServerConfigView: View {
    @EnvironmentObject var store: AdminStore
    @State private var config: AdminServerConfig?
    @State private var loading = true
    @State private var error: String?
    @State private var appName = ""
    @State private var corsOrigins = "*"
    @State private var maxUploadMb = "15"
    @State private var accessTokenMinutes = "240"
    @State private var refreshTokenDays = "14"
    @State private var requireApproval = true
    @State private var saving = false
    @State private var loaded = false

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
                title: "服务器参数",
                desc: "修改后立即生效并持久化到数据库；数据库地址、存储目录等启动参数保持只读。"
            ) {
                if let config {
                    HStack(spacing: 6) {
                        Circle().fill(FS.success).frame(width: 6, height: 6)
                        Text("v\(config.version)")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(FS.success)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(FS.successSoft, in: Capsule())
                }
            }

            VStack(alignment: .leading, spacing: 14) {
                LabeledField(title: "应用名称") {
                    TextField("杏坛点睛", text: $appName)
                        .fsField()
                }
                LabeledField(
                    title: "CORS 允许来源（逗号分隔，* 表示全部）",
                    hint: "CORS 允许来源在服务进程启动时加载，修改后需重启服务端进程后生效；其余参数保存后立即生效。"
                ) {
                    TextField("*", text: $corsOrigins)
                        .fsField()
                }
                HStack(alignment: .top, spacing: 14) {
                    LabeledField(title: "上传大小限制（MB）") {
                        TextField("15", text: $maxUploadMb)
                            .fsField()
                    }
                    LabeledField(title: "Access Token 有效期（分钟）") {
                        TextField("240", text: $accessTokenMinutes)
                            .fsField()
                    }
                    LabeledField(title: "Refresh Token 有效期（天）") {
                        TextField("14", text: $refreshTokenDays)
                            .fsField()
                    }
                }

                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("注册审核")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(FS.text)
                        Text("开启后新注册账号需管理员审核通过才能登录")
                            .font(.system(size: 11))
                            .foregroundStyle(FS.text3)
                    }
                    Spacer()
                    Toggle("", isOn: $requireApproval)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .tint(FS.primary)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .background(FS.fill, in: RoundedRectangle(cornerRadius: 10, style: .continuous))

                if let error {
                    ErrorBanner(message: error)
                }

                HStack(spacing: 10) {
                    FSButton(title: saving ? "保存中…" : "保存配置", kind: .primary, disabled: saving) {
                        Task { await save() }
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

    @ViewBuilder
    private var infoCard: some View {
        if let config {
            Card {
                Text("运行信息")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(FS.text)
                    .padding(.bottom, 4)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 240), spacing: 10)], spacing: 10) {
                    KVItem(label: "数据库", value: config.databaseUrl)
                    KVItem(label: "存储目录", value: config.storageDir)
                    KVItem(label: "存储占用", value: "\(fmtBytes(config.storageBytes)) · \(config.storageFiles) 个文件")
                    KVItem(label: "上传隧道地址", value: config.uploadTunnelUrl ?? "未检测到（未启动或已过期）")
                }
            }
        }
    }

    private func load() async {
        guard store.isAuthenticated else { return }
        loading = true
        error = nil
        do {
            let cfg: AdminServerConfig = try await store.api.request("GET", "/api/admin/config/server")
            apply(cfg)
        } catch {
            if (error as? APIError)?.statusCode != 401 {
                self.error = error.localizedDescription
            }
        }
        loading = false
    }

    private func apply(_ cfg: AdminServerConfig) {
        config = cfg
        if !loaded {
            appName = cfg.appName
            corsOrigins = cfg.corsOrigins
            maxUploadMb = String(cfg.maxUploadMb)
            accessTokenMinutes = String(cfg.accessTokenMinutes)
            refreshTokenDays = String(cfg.refreshTokenDays)
            requireApproval = cfg.registrationRequireApproval
            loaded = true
        }
    }

    private func save() async {
        let trimmedName = appName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty, trimmedName.count <= 128 else {
            error = "应用名称需为 1-128 个字符"
            return
        }
        guard let upload = Int(maxUploadMb.trimmingCharacters(in: .whitespacesAndNewlines)), (1...200).contains(upload) else {
            error = "上传大小限制需为 1-200 MB"
            return
        }
        guard let access = Int(accessTokenMinutes.trimmingCharacters(in: .whitespacesAndNewlines)), (5...10080).contains(access) else {
            error = "Access Token 有效期需为 5-10080 分钟"
            return
        }
        guard let refresh = Int(refreshTokenDays.trimmingCharacters(in: .whitespacesAndNewlines)), (1...365).contains(refresh) else {
            error = "Refresh Token 有效期需为 1-365 天"
            return
        }
        error = nil
        saving = true
        defer { saving = false }
        let body: [String: Any] = [
            "app_name": trimmedName,
            "cors_origins": corsOrigins.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "*" : corsOrigins.trimmingCharacters(in: .whitespacesAndNewlines),
            "max_upload_mb": upload,
            "access_token_minutes": access,
            "refresh_token_days": refresh,
            "registration_require_approval": requireApproval,
        ]
        do {
            let updated: AdminServerConfig = try await store.api.request("PUT", "/api/admin/config/server", body: body)
            config = updated
            store.showToast("服务器配置已保存", kind: .ok)
        } catch {
            self.error = error.localizedDescription
        }
    }
}
