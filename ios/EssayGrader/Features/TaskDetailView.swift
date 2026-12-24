import SwiftUI
import PhotosUI
import UIKit

private struct StudentSubmissionGroup: Identifiable {
    let studentKey: String
    let studentId: Int
    let studentName: String
    let studentNo: String
    let latest: Submission?
    var id: String { studentKey }

    var displayName: String {
        let name = latest?.studentName ?? studentName
        if !name.isEmpty { return name }
        let no = latest?.studentNo ?? studentNo
        return no.isEmpty ? "未命名" : no
    }

    var hasSubmission: Bool { latest != nil }
}

private struct BatchSummary {
    enum Kind {
        case success
        case warning
        case error
    }

    let kind: Kind
    let message: String
}

private enum BatchStop {
    case cancelled(String)
    case blocked(String)

    var message: String {
        switch self {
        case .cancelled(let message), .blocked(let message):
            return message
        }
    }

    var isCancelled: Bool {
        if case .cancelled = self { return true }
        return false
    }
}

struct TaskDetailView: View {
    @EnvironmentObject var app: AppState
    @Environment(\.dismiss) private var dismiss

    let taskId: Int
    let onDeleted: (() -> Void)?
    @State private var task: EssayTask
    @State private var submissions: [Submission] = []
    @State private var students: [Student] = []
    @State private var rubricDims: [RubricDimension] = DirectLLMClient.defaultDimensions
    @State private var loading = false
    @State private var errorMessage: String?
    @State private var busyMessage: String?
    @State private var showAdd = false
    @State private var addPreselectedStudentId: Int?
    @State private var shareItem: ShareItem?
    @State private var pendingDeleteSubmission: Submission?
    @State private var showDeleteTaskConfirm = false
    @State private var batchRunning = false
    @State private var batchUsesServer = true
    @State private var batchTotal = 0
    @State private var batchProcessed = 0
    @State private var batchSucceeded = 0
    @State private var batchProgressText: String?
    @State private var batchCancelRequested = false
    @State private var batchTask: Task<Void, Never>?
    @State private var batchSummary: BatchSummary?

    init(task: EssayTask, onDeleted: (() -> Void)? = nil) {
        self.taskId = task.id
        self.onDeleted = onDeleted
        _task = State(initialValue: task)
    }

    private var online: Bool { app.isOnline }

    private var studentGridColumns: [GridItem] {
        Array(repeating: GridItem(.flexible(), spacing: 10), count: 3)
    }

    /// One folder per student in the roster (even without any submission), plus any submissions from students no longer in the roster.
    private var studentGroups: [StudentSubmissionGroup] {
        let sorted = submissions.sorted { lhs, rhs in
            if lhs.updatedAt != rhs.updatedAt { return lhs.updatedAt > rhs.updatedAt }
            return lhs.id > rhs.id
        }
        var uniqueNames: [String: Int] = [:]
        var nameCounts: [String: Int] = [:]
        for s in students where !s.name.isEmpty {
            nameCounts[s.name, default: 0] += 1
            uniqueNames[s.name] = s.id
        }
        var latestByKey: [String: Submission] = [:]
        for sub in sorted {
            let key: String
            if sub.studentId > 0 {
                key = "id-\(sub.studentId)"
            } else if let sid = uniqueNames[sub.studentName], nameCounts[sub.studentName] == 1 {
                key = "id-\(sid)"
            } else {
                key = "name-\(sub.studentName)"
            }
            if latestByKey[key] == nil { latestByKey[key] = sub }
        }
        var groups: [StudentSubmissionGroup] = []
        var seen = Set<String>()
        for s in students {
            let key = "id-\(s.id)"
            seen.insert(key)
            groups.append(StudentSubmissionGroup(
                studentKey: key,
                studentId: s.id,
                studentName: s.name,
                studentNo: s.studentNo,
                latest: latestByKey[key]
            ))
        }
        let extraKeys = latestByKey.keys.filter { !seen.contains($0) }.sorted()
        for key in extraKeys {
            guard let latest = latestByKey[key] else { continue }
            groups.append(StudentSubmissionGroup(
                studentKey: key,
                studentId: latest.studentId,
                studentName: latest.studentName,
                studentNo: latest.studentNo,
                latest: latest
            ))
        }
        return groups
    }

    private var latestSubmittedSubmissions: [Submission] {
        studentGroups.compactMap(\.latest)
    }

    private var latestCorrectedCount: Int {
        latestSubmittedSubmissions.filter { $0.status == "corrected" }.count
    }

    private var latestReviewedCount: Int {
        latestSubmittedSubmissions.filter { ["reviewed", "archived"].contains($0.status) }.count
    }

    private func batchIsCompleted(_ sub: Submission) -> Bool {
        if ["corrected", "reviewed", "archived"].contains(sub.status) { return true }
        if app.offline.localResult(submissionId: sub.id) != nil { return true }
        return false
    }

    private var batchCandidates: [Submission] {
        latestSubmittedSubmissions.filter { sub in
            if sub.status == "correcting" { return false }
            if batchIsCompleted(sub) { return false }
            return !sub.displayText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
    }

    private var batchCompletedCount: Int {
        latestSubmittedSubmissions.filter { batchIsCompleted($0) }.count
    }

    private var batchNoTextCount: Int {
        latestSubmittedSubmissions.filter { sub in
            sub.status != "correcting" && !batchIsCompleted(sub)
                && sub.displayText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }.count
    }

    private var batchCorrectingCount: Int {
        latestSubmittedSubmissions.filter { $0.status == "correcting" }.count
    }

    private var batchSubtitle: String {
        let submitted = latestSubmittedSubmissions.count
        if submitted == 0 {
            return "上传学生作文后，可一次批改所有待批改作文；已批改的作文会自动跳过。"
        }
        let targets = batchCandidates.count
        if targets == 0 {
            if batchNoTextCount > 0 {
                let skipped = batchCompletedCount > 0 ? "已批改 \(batchCompletedCount) 篇将跳过；" : ""
                return "\(skipped)\(batchNoTextCount) 篇作文暂无文本，请先录入或识别文字。"
            }
            if batchCorrectingCount > 0 {
                return "\(batchCorrectingCount) 篇正在批改中，其余 \(batchCompletedCount) 篇已批改，不会重复批改。"
            }
            return "已提交的 \(submitted) 篇作文均已批改，不会重复批改。"
        }
        var parts = ["待批改 \(targets) 篇"]
        if batchCompletedCount > 0 { parts.append("已批改 \(batchCompletedCount) 篇将自动跳过") }
        if batchCorrectingCount > 0 { parts.append("\(batchCorrectingCount) 篇正在批改中") }
        if batchNoTextCount > 0 { parts.append("\(batchNoTextCount) 篇暂无文本") }
        return parts.joined(separator: "，") + "。"
    }

    private var batchButtonTitle: String {
        if batchRunning {
            return "正在批改 \(batchProcessed)/\(batchTotal)…"
        }
        if batchCandidates.isEmpty {
            if latestSubmittedSubmissions.isEmpty { return "一键批改" }
            if batchNoTextCount > 0 || batchCorrectingCount > 0 { return "暂无可批改作文" }
            return "全部作文已批改"
        }
        return "一键批改（\(batchCandidates.count) 篇）"
    }

    var body: some View {
        ZStack {
            FS.bg.ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if let errorMessage {
                        ErrorBanner(message: errorMessage)
                    }
                    taskInfoCard
                    studentSection
                    deleteTaskCard
                }
                .padding(.horizontal, 16)
                .padding(.top, 12)
                .padding(.bottom, 28)
            }
            .refreshable { await reload() }
        }
        .overlay {
            if loading && submissions.isEmpty && errorMessage == nil {
                ProgressView("加载中…")
                    .tint(FS.primary)
            }
        }
        .overlay {
            if let busyMessage {
                busyOverlay(busyMessage)
            }
        }
        .overlay {
            if batchRunning {
                batchOverlay
            }
        }
        .navigationTitle(task.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Menu {
                    Button {
                        exportEssaysPDF()
                    } label: {
                        Label("分享所有学生作文 PDF", systemImage: "doc.richtext")
                    }
                    .disabled(latestSubmittedSubmissions.isEmpty)
                    Button {
                        exportCSV()
                    } label: {
                        Label("导出成绩 CSV", systemImage: "tablecells")
                    }
                } label: {
                    Label("导出与分享", systemImage: "square.and.arrow.up")
                }
                Button {
                    Task { await reload() }
                } label: {
                    Label("刷新", systemImage: "arrow.clockwise")
                }
                Button {
                    addPreselectedStudentId = nil
                    showAdd = true
                } label: {
                    Label("添加作文", systemImage: "plus")
                }
            }
        }
        .sheet(isPresented: $showAdd) {
            AddSubmissionSheet(
                task: task,
                students: students,
                initialStudentId: addPreselectedStudentId
            ) {
                Task { await reload() }
            }
        }
        .sheet(item: $shareItem) { item in
            ActivityView(items: [item.url])
        }
        .confirmationDialog(
            "删除提交",
            isPresented: Binding(
                get: { pendingDeleteSubmission != nil },
                set: { if !$0 { pendingDeleteSubmission = nil } }
            ),
            presenting: pendingDeleteSubmission
        ) { sub in
            Button("删除 \(sub.studentName.isEmpty ? "该提交" : sub.studentName + " 的提交")", role: .destructive) {
                Task { await deleteSubmission(sub) }
            }
            Button("取消", role: .cancel) {}
        } message: { sub in
            Text("将删除该学生的本次提交的图片、批改结果与批注，且不可恢复。")
        }
        .confirmationDialog("删除任务", isPresented: $showDeleteTaskConfirm) {
            Button("删除「\(task.title)」", role: .destructive) {
                Task { await deleteTask() }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("将同时删除该任务下的所有学生提交、图片与批改结果，且不可恢复。")
        }
        .task { await reload() }
        .onDisappear {
            if batchRunning {
                cancelBatch()
            }
        }
    }

    private var taskInfoCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                FeishuIconBadge(icon: "doc.text.fill", color: FS.primary, size: 44)
                VStack(alignment: .leading, spacing: 7) {
                    Text(task.title)
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(FS.textPrimary)
                        .multilineTextAlignment(.leading)
                    HStack(spacing: 6) {
                        StatusChip(text: task.grade, color: FS.primary)
                        StatusChip(text: task.genre, color: FS.purple)
                        StatusChip(text: task.wordLimit.map { "约 \($0) 字" } ?? "字数不限", color: FS.textSecondary)
                    }
                }
                Spacer(minLength: 0)
            }
            FeishuDivider()
            HStack(spacing: 8) {
                statTile(title: "提交", value: "\(latestSubmittedSubmissions.count)", color: FS.primary, icon: "doc.text.fill")
                statTile(title: "待复核", value: "\(latestCorrectedCount)", color: FS.warning, icon: "clock.fill")
                statTile(title: "已复核", value: "\(latestReviewedCount)", color: FS.success, icon: "checkmark.seal.fill")
            }
            FeishuDivider()
            batchCorrectionPanel
        }
        .feishuCard()
    }

    private var batchCorrectionPanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 10) {
                FeishuIconBadge(icon: "wand.and.stars", color: FS.primary, size: 34)
                VStack(alignment: .leading, spacing: 3) {
                    Text("一键批改全部作文")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(FS.textPrimary)
                    Text(batchSubtitle)
                        .font(.system(size: 12))
                        .foregroundStyle(FS.textSecondary)
                        .lineSpacing(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            Button {
                startBatchCorrection()
            } label: {
                HStack(spacing: 7) {
                    if batchRunning {
                        ProgressView()
                            .tint(.white)
                    } else {
                        Image(systemName: "sparkles")
                    }
                    Text(batchButtonTitle)
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(FeishuPrimaryButtonStyle(height: 44, fontSize: 15, horizontalPadding: 12))
            .disabled(batchRunning || batchCandidates.isEmpty)
            if let batchSummary {
                batchSummaryBanner(batchSummary)
            }
        }
    }

    private func batchSummaryBanner(_ summary: BatchSummary) -> some View {
        let color: Color
        let background: Color
        let icon: String
        switch summary.kind {
        case .success:
            color = FS.success
            background = FS.successSoft
            icon = "checkmark.circle.fill"
        case .warning:
            color = FS.warning
            background = FS.warningSoft
            icon = "exclamationmark.triangle.fill"
        case .error:
            color = FS.danger
            background = FS.dangerSoft
            icon = "xmark.octagon.fill"
        }
        return HStack(alignment: .top, spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 14, weight: .semibold))
                .padding(.top, 1)
            Text(summary.message)
                .font(.footnote)
                .lineSpacing(2)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .foregroundStyle(color)
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(background, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private var batchOverlay: some View {
        ZStack {
            Color.black.opacity(0.28).ignoresSafeArea()
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 10) {
                    FeishuIconBadge(icon: "wand.and.stars", color: FS.primary, size: 36)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(batchCancelRequested ? "正在停止一键批改…" : "一键批改进行中")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(FS.textPrimary)
                        Text(batchProgressText ?? "准备中…")
                            .font(.footnote)
                            .foregroundStyle(FS.textSecondary)
                            .lineLimit(2)
                    }
                }
                FeishuProgressBar(
                    value: Double(batchProcessed),
                    maxValue: Double(max(batchTotal, 1)),
                    color: FS.primary,
                    height: 8
                )
                HStack {
                    Text("已完成 \(batchProcessed)/\(batchTotal)，成功 \(batchSucceeded) 篇")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(FS.textSecondary)
                    Spacer()
                    Button(batchCancelRequested ? "正在停止…" : "停止批改") {
                        cancelBatch()
                    }
                    .buttonStyle(FeishuDangerButtonStyle(height: 34, fontSize: 13, horizontalPadding: 12))
                    .disabled(batchCancelRequested)
                }
                Text(batchUsesServer
                     ? "已批改的作文不会重复批改；停止后当前服务器任务仍会完成并保留结果。"
                     : "已批改的作文不会重复批改；停止后当前正在生成的作文不会保存。")
                    .font(.caption2)
                    .foregroundStyle(FS.textTertiary)
                    .lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(18)
            .frame(maxWidth: 340)
            .background(FS.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(FS.border.opacity(0.8), lineWidth: 0.5)
            )
            .shadow(color: .black.opacity(0.12), radius: 20, y: 8)
            .padding(.horizontal, 24)
        }
    }

    private func statTile(title: String, value: String, color: Color, icon: String) -> some View {
        VStack(spacing: 4) {
            HStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(color)
                Text(title)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(FS.textSecondary)
            }
            Text(value)
                .font(.system(size: 20, weight: .bold).monospacedDigit())
                .foregroundStyle(color)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 10)
        .background(FS.cardAlt, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private var studentSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            FeishuSectionHeader(title: "学生作文", subtitle: "点击文件夹进入批改页，点击灰色文件夹添加作文", count: "\(studentGroups.count) 人")
            if studentGroups.isEmpty {
                VStack(spacing: 10) {
                    FeishuIconBadge(icon: "person.badge.plus", color: FS.primary, size: 44)
                    Text("还没有学生")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(FS.textPrimary)
                    Text("请先在「管理班级」中添加学生或导入花名册，再点击右上角「+」添加作文。")
                        .font(.footnote)
                        .foregroundStyle(FS.textSecondary)
                        .multilineTextAlignment(.center)
                        .lineSpacing(2)
                }
                .padding(22)
                .frame(maxWidth: .infinity)
                .feishuCard()
            } else {
                LazyVGrid(columns: studentGridColumns, spacing: 10) {
                    ForEach(studentGroups) { group in
                        if let latest = group.latest {
                            NavigationLink {
                                ReviewWorkspaceView(submission: latest, task: task, rubricDimensions: rubricDims, local: !online)
                            } label: {
                                StudentFolderCell(group: group)
                            }
                            .buttonStyle(.plain)
                            .contextMenu {
                                Button(role: .destructive) {
                                    pendingDeleteSubmission = latest
                                } label: {
                                    Label("删除提交", systemImage: "trash")
                                }
                            }
                        } else {
                            Button {
                                addPreselectedStudentId = group.studentId
                                showAdd = true
                            } label: {
                                StudentFolderCell(group: group)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                Text("每个文件夹是一位学生，仅保留最新一份提交；再次上传该学生的作文会覆盖上一次提交。灰色文件夹表示尚未提交，点击可直接为该学生添加作文；长按已提交文件夹可删除提交。")
                    .font(.system(size: 11))
                    .foregroundStyle(FS.textTertiary)
                    .lineSpacing(2)
                    .padding(.horizontal, 4)
            }
        }
    }

    private var deleteTaskCard: some View {
        Button(role: .destructive) {
            showDeleteTaskConfirm = true
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "trash")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(FS.danger)
                    .frame(width: 34, height: 34)
                    .background(FS.dangerSoft, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text("删除该任务")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(FS.danger)
                    Text("同时删除该任务下的所有提交、图片与批改结果，且不可恢复。")
                        .font(.caption)
                        .foregroundStyle(FS.textSecondary)
                        .multilineTextAlignment(.leading)
                }
                Spacer(minLength: 0)
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .feishuCard(padding: 0)
        }
        .buttonStyle(.plain)
    }

    private func startBatchCorrection() {
        guard !batchRunning else { return }
        errorMessage = nil
        batchSummary = nil
        let targets = batchCandidates
        let skipped = batchCompletedCount
        guard !targets.isEmpty else { return }
        let useServer = online
        if !useServer {
            guard app.allowsDirectLLM else {
                batchSummary = BatchSummary(
                    kind: .error,
                    message: "当前为「仅服务端」连接模式：服务器不可达时仅支持录入与暂存草稿，请联网后批改，或在「设置 → 连接模式」切换为自动 / 仅直连。"
                )
                return
            }
            guard app.llmConfig.isConfigured else {
                batchSummary = BatchSummary(
                    kind: .error,
                    message: "尚未配置直连大模型（Base URL / API Key / 模型名称），请先到「设置 → 直连大模型」完成配置。"
                )
                return
            }
            if let blocked = app.quotaBlockedMessage {
                batchSummary = BatchSummary(kind: .error, message: blocked)
                return
            }
        }
        batchUsesServer = useServer
        batchTotal = targets.count
        batchProcessed = 0
        batchSucceeded = 0
        batchCancelRequested = false
        batchProgressText = useServer ? "正在检查批改额度…" : "正在准备直连模型…"
        batchRunning = true
        batchTask = Task { @MainActor in
            await runBatchCorrection(targets: targets, skipped: skipped, useServer: useServer)
            batchProgressText = "正在刷新作文列表…"
            await reload()
            batchRunning = false
            batchCancelRequested = false
            batchTask = nil
        }
    }

    private func cancelBatch() {
        guard batchRunning, !batchCancelRequested else { return }
        batchCancelRequested = true
        batchProgressText = "正在停止，请稍候…"
        batchTask?.cancel()
    }

    @MainActor
    private func runBatchCorrection(targets: [Submission], skipped: Int, useServer: Bool) async {
        var failures: [String] = []
        var stop: BatchStop?
        var succeeded = 0
        var processed = 0

        if useServer {
            await app.refreshQuotaStatus()
            if Task.isCancelled {
                stop = .cancelled(batchCancelMessage(useServer: true))
            } else if let blocked = app.quotaBlockedMessage {
                stop = .blocked(blocked)
            }
        }

        if stop == nil {
            for (idx, target) in targets.enumerated() {
                if Task.isCancelled {
                    stop = .cancelled(batchCancelMessage(useServer: useServer))
                    break
                }
                if let blocked = app.quotaBlockedMessage {
                    stop = .blocked(blocked)
                    break
                }
                let name = batchDisplayName(target)
                batchProgressText = "正在批改 \(idx + 1)/\(targets.count)：\(name)"
                do {
                    if useServer {
                        try await correctOneOnServer(target)
                    } else {
                        try await correctOneDirect(target)
                    }
                    succeeded += 1
                    processed += 1
                    batchSucceeded = succeeded
                    batchProcessed = processed
                } catch {
                    if Task.isCancelled {
                        stop = .cancelled(batchCancelMessage(useServer: useServer))
                        break
                    }
                    if useServer, let apiErr = error as? APIError {
                        if apiErr.statusCode == 402 {
                            await app.refreshQuotaStatus()
                            stop = .blocked(app.quotaBlockedMessage ?? apiErr.localizedDescription)
                            break
                        }
                        if apiErr.statusCode == 401 {
                            stop = .blocked(apiErr.localizedDescription)
                            break
                        }
                        if apiErr.statusCode == -1 {
                            failures.append("\(name)：\(error.localizedDescription)")
                            processed += 1
                            batchProcessed = processed
                            stop = .blocked("网络连接异常，已停止剩余批改。")
                            break
                        }
                    } else if !useServer, let llmErr = error as? DirectLLMError {
                        var blockReason: String?
                        switch llmErr {
                        case .notConfigured, .invalidURL:
                            blockReason = "直连模型配置异常，已停止剩余批改。"
                        case .http(let code, _) where code == 401 || code == 403 || code == 429:
                            blockReason = "直连模型鉴权或限流异常（HTTP \(code)），已停止剩余批改。"
                        default:
                            break
                        }
                        if let blockReason {
                            failures.append("\(name)：\(error.localizedDescription)")
                            processed += 1
                            batchProcessed = processed
                            stop = .blocked(blockReason)
                            break
                        }
                    }
                    failures.append("\(name)：\(error.localizedDescription)")
                    processed += 1
                    batchProcessed = processed
                }
            }
        }

        batchSummary = makeBatchSummary(
            total: targets.count,
            succeeded: succeeded,
            failures: failures,
            skipped: skipped,
            stop: stop
        )
    }

    private func correctOneOnServer(_ sub: Submission) async throws {
        let job = try await app.api.startCorrection(submissionId: sub.id)
        let finished = try await waitForBatchJob(jobId: job.id)
        guard finished.status == "succeeded" else {
            let reason = (finished.error ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            throw APIError(statusCode: 0, message: reason.isEmpty ? "服务器批改失败" : "批改失败：\(reason)")
        }
        let res = try await app.api.getResult(submissionId: sub.id)
        app.offline.cacheResult(submissionId: sub.id, res)
        await app.refreshQuotaStatus()
    }

    private func waitForBatchJob(jobId: Int) async throws -> JobStatus {
        let maxAttempts = 600
        for attempt in 0..<maxAttempts {
            if Task.isCancelled { throw CancellationError() }
            let delay: UInt64 = attempt == 0 ? 350_000_000 : 1_200_000_000
            try? await Task.sleep(nanoseconds: delay)
            if Task.isCancelled { throw CancellationError() }
            do {
                let job = try await app.api.getJob(jobId: jobId)
                if job.status == "succeeded" || job.status == "failed" {
                    return job
                }
            } catch {
                if Task.isCancelled { throw CancellationError() }
                if let apiErr = error as? APIError,
                   apiErr.statusCode == 401 || apiErr.statusCode == 404 {
                    throw error
                }
            }
        }
        throw APIError(statusCode: 0, message: "批改任务超时，请稍后重试")
    }

    private func correctOneDirect(_ sub: Submission) async throws {
        try await DirectCorrectionRunner(app: app).correct(
            submission: sub,
            taskId: taskId,
            taskTitle: task.title,
            taskGrade: task.grade,
            taskGenre: task.genre,
            wordLimit: task.wordLimit,
            dimensions: rubricDims
        )
    }

    private func batchDisplayName(_ sub: Submission) -> String {
        if !sub.studentName.isEmpty { return sub.studentName }
        if !sub.studentNo.isEmpty { return sub.studentNo }
        return "未命名学生"
    }

    private func batchCancelMessage(useServer: Bool) -> String {
        useServer
            ? "已停止一键批改；已提交到服务器的当前作文仍会继续完成并保留结果。"
            : "已停止一键批改；未完成的作文不会保存。"
    }

    private func makeBatchSummary(
        total: Int,
        succeeded: Int,
        failures: [String],
        skipped: Int,
        stop: BatchStop?
    ) -> BatchSummary {
        let failed = failures.count
        var parts = ["本次成功批改 \(succeeded) 篇"]
        if skipped > 0 { parts.append("自动跳过已批改 \(skipped) 篇") }
        if failed > 0 { parts.append("失败 \(failed) 篇") }
        let remaining = max(0, total - succeeded - failed)
        if remaining > 0 { parts.append("未批改 \(remaining) 篇") }
        var lines = [parts.joined(separator: "，") + "。"]
        if let stop {
            lines.append(stop.message)
        }
        if !failures.isEmpty {
            let shown = failures.prefix(3).joined(separator: "；")
            lines.append("失败明细：\(shown)\(failures.count > 3 ? " 等 \(failures.count) 篇" : "")")
        }
        let kind: BatchSummary.Kind
        if failed == 0 && stop == nil {
            kind = .success
        } else if succeeded == 0 && (failed > 0 || (stop?.isCancelled == false)) {
            kind = .error
        } else {
            kind = .warning
        }
        return BatchSummary(kind: kind, message: lines.joined(separator: "\n"))
    }

    private func busyOverlay(_ message: String) -> some View {
        ZStack {
            Color.black.opacity(0.2).ignoresSafeArea()
            VStack(spacing: 10) {
                ProgressView().tint(FS.primary)
                Text(message)
                    .font(.footnote)
                    .foregroundStyle(FS.textSecondary)
            }
            .padding(22)
            .background(FS.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .shadow(color: .black.opacity(0.08), radius: 16, y: 6)
        }
    }

    private static func sameStudentList(_ local: [Student], _ server: [Student]) -> Bool {
        let a = local.filter { $0.id > 0 }.sorted { $0.id < $1.id }
        let b = server.filter { $0.id > 0 }.sorted { $0.id < $1.id }
        guard a.count == b.count else { return false }
        for (x, y) in zip(a, b) {
            if x.id != y.id || x.studentNo != y.studentNo || x.name != y.name { return false }
        }
        return true
    }

    @MainActor
    private func reload() async {
        loading = true
        defer { loading = false }
        errorMessage = nil
        let localStudents = app.offline.cachedStudents(classId: task.classId)
        students = localStudents
        if let fresh = app.offline.cachedTasks(classId: task.classId).first(where: { $0.id == taskId }) {
            task = fresh
        }
        if !online {
            submissions = app.offline.cachedSubmissions(taskId: taskId)
            let rubrics = app.offline.cachedRubrics()
            if let rid = task.rubricId, let r = rubrics.first(where: { $0.id == rid }) {
                rubricDims = r.dimensions
            } else if let def = rubrics.first(where: { $0.isDefault }) {
                rubricDims = def.dimensions
            } else {
                rubricDims = DirectLLMClient.defaultDimensions
            }
            return
        }
        let cachedSubs = app.offline.cachedSubmissions(taskId: taskId)
        if !cachedSubs.isEmpty {
            submissions = cachedSubs
        }
        do {
            task = try await app.api.getTask(taskId: taskId)
        } catch {
            errorMessage = error.localizedDescription
        }
        do {
            let list = try await app.api.listTaskSubmissions(taskId: taskId)
            submissions = list
            app.offline.cacheSubmissions(taskId: taskId, list)
        } catch {
            submissions = app.offline.cachedSubmissions(taskId: taskId)
            errorMessage = error.localizedDescription
        }
        do {
            let list = try await app.api.listStudents(classId: task.classId)
            if !Self.sameStudentList(localStudents, list) {
                app.offline.cacheStudents(classId: task.classId, list)
            }
            students = app.offline.cachedStudents(classId: task.classId)
        } catch {
            students = app.offline.cachedStudents(classId: task.classId)
        }
        if let rubrics = try? await app.api.listRubrics() {
            app.offline.cacheRubrics(rubrics)
            if let rid = task.rubricId, let r = rubrics.first(where: { $0.id == rid }) {
                rubricDims = r.dimensions
            } else if let def = rubrics.first(where: { $0.isDefault }) {
                rubricDims = def.dimensions
            }
        }
    }

    private func deleteSubmission(_ sub: Submission) async {
        busyMessage = "正在删除提交…"
        errorMessage = nil
        defer { busyMessage = nil }
        if online {
            do {
                try await app.api.deleteSubmission(submissionId: sub.id)
                app.offline.removeCachedServerImages(submissionId: sub.id)
            } catch {
                errorMessage = error.localizedDescription
                return
            }
        } else {
            app.offline.localDeleteSubmission(taskId: taskId, submissionId: sub.id)
        }
        submissions.removeAll { $0.id == sub.id }
        await reload()
    }

    private func deleteTask() async {
        busyMessage = "正在删除任务…"
        errorMessage = nil
        defer { busyMessage = nil }
        if online {
            do {
                try await app.api.deleteTask(taskId: taskId)
                for sub in submissions {
                    app.offline.removeCachedServerImages(submissionId: sub.id)
                }
            } catch {
                errorMessage = error.localizedDescription
                return
            }
        } else {
            app.offline.localDeleteTask(taskId: taskId, classId: task.classId)
        }
        onDeleted?()
        dismiss()
    }

    private var safeTaskTitle: String {
        task.title
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: ":", with: "_")
            .replacingOccurrences(of: "\\", with: "_")
    }

    private func exportEssaysPDF() {
        let targets = latestSubmittedSubmissions
        guard !targets.isEmpty else {
            errorMessage = "还没有可分享的学生作文"
            return
        }
        Task {
            busyMessage = "正在生成 PDF…"
            errorMessage = nil
            defer { busyMessage = nil }
            var results: [Int: CorrectionResult] = [:]
            if online, let list = try? await app.api.listTaskResults(taskId: taskId) {
                for item in list {
                    results[item.submissionId] = item
                    app.offline.cacheResult(submissionId: item.submissionId, item)
                }
            }
            for sub in targets where results[sub.id] == nil {
                if let cached = app.offline.localResult(submissionId: sub.id) {
                    results[sub.id] = cached
                }
            }
            let reports = targets.map { sub -> LocalPDF.ReportData in
                let result = results[sub.id]
                let statusLabel: String
                if let result {
                    statusLabel = result.isReviewed ? "已复核" : "AI 初评（待复核）"
                } else {
                    statusLabel = sub.statusLabel
                }
                return LocalPDF.makeReportData(
                    taskTitle: task.title,
                    grade: task.grade,
                    genre: task.genre,
                    studentName: sub.studentName,
                    studentNo: sub.studentNo,
                    statusLabel: statusLabel,
                    model: result?.model ?? "",
                    dims: rubricDims,
                    content: result?.currentContent,
                    annotations: result?.annotations ?? [],
                    essayText: sub.displayText,
                    essayFromOCR: sub.isOCRText
                )
            }
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("作文-\(safeTaskTitle).pdf")
            do {
                let data = await Task.detached(priority: .userInitiated) {
                    LocalPDF.renderReports(reports)
                }.value
                try data.write(to: url, options: .atomic)
                shareItem = ShareItem(url: url)
            } catch {
                errorMessage = "生成 PDF 失败：\(error.localizedDescription)"
            }
        }
    }

    private func exportCSV() {
        Task {
            busyMessage = "正在生成 CSV…"
            errorMessage = nil
            defer { busyMessage = nil }
            let safeTitle = safeTaskTitle
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("成绩-\(safeTitle).csv")
            do {
                if online {
                    let info = try await app.api.createExport(exportType: "csv", submissionId: nil, taskId: taskId)
                    let data = try await app.api.downloadExport(downloadUrl: info.downloadUrl)
                    try data.write(to: url, options: .atomic)
                } else {
                    let localTask = LocalTask(
                        id: task.id,
                        title: task.title,
                        grade: task.grade,
                        genre: task.genre,
                        wordLimit: task.wordLimit,
                        rubric: rubricDims,
                        createdAt: task.createdAt,
                        submissionCount: submissions.count,
                        reviewedCount: task.reviewedCount
                    )
                    let csv = LocalCSV.render(task: localTask, submissions: submissions) { sid in
                        app.offline.localResult(submissionId: sid)
                    }
                    try Data(csv.utf8).write(to: url, options: .atomic)
                }
                shareItem = ShareItem(url: url)
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }
}

private struct StudentFolderCell: View {
    let group: StudentSubmissionGroup

    private var folderColor: Color {
        guard let latest = group.latest else { return FS.gray }
        if latest.status == "pending" { return FS.warning }
        return submissionStatusColor(latest.status)
    }

    private var statusText: String {
        group.latest?.statusLabel ?? "未提交"
    }

    private var statusColor: Color {
        guard let latest = group.latest else { return FS.textTertiary }
        return submissionStatusColor(latest.status)
    }

    var body: some View {
        VStack(spacing: 7) {
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(group.hasSubmission ? folderColor.opacity(0.12) : FS.fill)
                .frame(width: 44, height: 44)
                .overlay(
                    Image(systemName: group.hasSubmission ? "folder.fill" : "folder")
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(group.hasSubmission ? folderColor : FS.gray)
                )
            Text(group.displayName)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(group.hasSubmission ? FS.textPrimary : FS.textSecondary)
                .lineLimit(2)
                .multilineTextAlignment(.center)
                .minimumScaleFactor(0.75)
            Text(statusText)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(statusColor)
                .lineLimit(1)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(statusColor.opacity(group.hasSubmission ? 0.12 : 0.08), in: Capsule())
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12)
        .padding(.horizontal, 6)
        .background(FS.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(FS.border.opacity(0.75), lineWidth: 0.5)
        )
        .opacity(group.hasSubmission ? 1 : 0.6)
    }
}

private enum AddSubmissionMode: String, CaseIterable, Identifiable {
    case single
    case batch

    var id: String { rawValue }
    var title: String { self == .single ? "单篇录入" : "批量拍照" }
}

private struct BatchPhoto: Identifiable {
    let id = UUID()
    let data: Data
    let image: UIImage
    let text: String
}

private struct SinglePagePhoto: Identifiable {
    let id = UUID()
    let data: Data
    let image: UIImage
    let text: String
}

struct AddSubmissionSheet: View {
    @EnvironmentObject var app: AppState
    @Environment(\.dismiss) private var dismiss

    let task: EssayTask
    let students: [Student]
    let initialStudentId: Int?
    let onCreated: () -> Void

    init(
        task: EssayTask,
        students: [Student],
        initialStudentId: Int? = nil,
        onCreated: @escaping () -> Void
    ) {
        self.task = task
        self.students = students
        self.initialStudentId = initialStudentId
        self.onCreated = onCreated
        _selectedStudentId = State(initialValue: initialStudentId)
    }

    @State private var mode: AddSubmissionMode = .single

    @State private var selectedStudentId: Int?
    @State private var text = ""
    @State private var singlePickerItems: [PhotosPickerItem] = []
    @State private var singlePhotos: [SinglePagePhoto] = []
    @State private var singleRecognizing = false
    @State private var singleOCRNote: String?
    @State private var singleAutoOCRText = ""

    @State private var batchPickerItems: [PhotosPickerItem] = []
    @State private var batchPhotos: [BatchPhoto] = []
    @State private var loadingPhotos = false
    @State private var batchProgress: String?
    @State private var batchResult: BatchSubmissionResult?

    @State private var busy = false
    @State private var errorMsg: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("添加方式", selection: $mode) {
                        ForEach(AddSubmissionMode.allCases) { m in
                            Text(m.title).tag(m)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                }
                .listRowBackground(Color.clear)

                if mode == .single {
                    singleSections
                } else {
                    batchSections
                }

                if let errorMsg {
                    Section {
                        ErrorBanner(message: errorMsg)
                    }
                    .listRowBackground(Color.clear)
                }
            }
            .feishuFormStyle()
            .environment(\.defaultMinListRowHeight, 44)
            .navigationTitle("添加学生作文")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(batchResult == nil ? "取消" : "完成") { dismiss() }
                        .foregroundStyle(FS.textSecondary)
                }
                ToolbarItem(placement: .confirmationAction) {
                    if mode == .single {
                        Button(busy ? "处理中…" : "保存") { save() }
                            .fontWeight(.semibold)
                            .disabled(busy || singleRecognizing)
                    } else {
                        Button(busy ? "上传中…" : "上传并匹配") { startBatch() }
                            .fontWeight(.semibold)
                            .disabled(busy || loadingPhotos || batchPhotos.isEmpty)
                    }
                }
            }
            .onAppear {
                if selectedStudentId == nil {
                    selectedStudentId = students.first?.id
                }
            }
            .onChange(of: mode) { _, _ in
                errorMsg = nil
            }
            .onChange(of: singlePickerItems) { _, items in
                guard !items.isEmpty else { return }
                singlePickerItems = []
                Task { await loadSinglePhotos(items) }
            }
            .onChange(of: batchPickerItems) { _, items in
                errorMsg = nil
                batchResult = nil
                Task { await loadBatchPhotos(items) }
            }
            .overlay {
                if busy {
                    ZStack {
                        Color.black.opacity(0.2).ignoresSafeArea()
                        VStack(spacing: 10) {
                            ProgressView().tint(FS.primary)
                            Text(busyText)
                                .font(.footnote)
                                .foregroundStyle(FS.textSecondary)
                        }
                        .padding(22)
                        .background(FS.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .shadow(color: .black.opacity(0.08), radius: 16, y: 6)
                    }
                }
            }
        }
    }

    private var busyText: String {
        if mode == .batch { return "正在上传并匹配（共 \(batchPhotos.count) 张）…" }
        if singlePhotos.count > 1 { return "正在上传 \(singlePhotos.count) 页作文…" }
        return singlePhotos.isEmpty ? "保存中…" : "上传中…"
    }

    @MainActor
    private func loadSinglePhotos(_ items: [PhotosPickerItem]) async {
        errorMsg = nil
        singleRecognizing = true
        singleOCRNote = items.count > 1 ? "正在读取 \(items.count) 张照片…" : nil
        defer { singleRecognizing = false }
        var loaded: [(Data, UIImage)] = []
        var failed = 0
        for item in items {
            if let data = try? await item.loadTransferable(type: Data.self), let img = UIImage(data: data) {
                let jpeg = img.resized(maxDimension: 1600).jpegData(compressionQuality: 0.8) ?? data
                if let preview = UIImage(data: jpeg) {
                    loaded.append((jpeg, preview))
                } else {
                    failed += 1
                }
            } else {
                failed += 1
            }
        }
        guard !loaded.isEmpty else {
            singleOCRNote = nil
            errorMsg = "读取照片失败，请重新选择。"
            return
        }
        let remaining = max(0, 20 - singlePhotos.count)
        let accepted = Array(loaded.prefix(remaining))
        if loaded.count > remaining {
            errorMsg = "一份作文最多保存 20 页照片，超出部分未添加。"
        } else if failed > 0 {
            errorMsg = "有 \(failed) 张照片读取失败，已跳过。"
        }
        var newPhotos: [SinglePagePhoto] = []
        for (idx, pair) in accepted.enumerated() {
            guard !Task.isCancelled else { return }
            singleOCRNote = "正在本机识别文字 \(idx + 1)/\(accepted.count)…"
            let recognized = ((try? await LocalOCR.recognize(pair.1)) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            newPhotos.append(SinglePagePhoto(data: pair.0, image: pair.1, text: recognized))
        }
        let oldAuto = singleAutoOCRText
        let current = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let addedAuto = newPhotos.map { $0.text }.filter { !$0.isEmpty }.joined(separator: "\n\n")
        singlePhotos.append(contentsOf: newPhotos)
        let allAuto = singlePhotos.map { $0.text }.filter { !$0.isEmpty }.joined(separator: "\n\n")
        if current.isEmpty || current == oldAuto {
            if allAuto.isEmpty {
                singleOCRNote = "照片未识别到文字，请重拍清晰照片或直接手动输入。"
            } else {
                text = allAuto
                singleOCRNote = "已在本机识别 \(singlePhotos.count) 页文字并按顺序填入文本框（不消耗 token），可自行修改。"
            }
        } else if !addedAuto.isEmpty {
            text = current + "\n\n" + addedAuto
            singleOCRNote = "已将新照片识别文字追加到文本框末尾（不消耗 token），可自行修改。"
        } else {
            singleOCRNote = "新照片未识别到文字；文本框已保留手动填写的内容。"
        }
        singleAutoOCRText = allAuto
    }

    private func removeSinglePhoto(_ photo: SinglePagePhoto) {
        let oldAuto = singleAutoOCRText
        let current = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let wasUnedited = !oldAuto.isEmpty && current == oldAuto
        singlePhotos.removeAll { $0.id == photo.id }
        let newAuto = singlePhotos.map { $0.text }.filter { !$0.isEmpty }.joined(separator: "\n\n")
        singleAutoOCRText = newAuto
        errorMsg = nil
        if wasUnedited && !newAuto.isEmpty {
            text = newAuto
            singleOCRNote = "已移除该页并按剩余照片更新识别文字。"
        } else if singlePhotos.isEmpty {
            singleOCRNote = "已移除全部照片；文本框内容保留，可继续编辑。"
        } else {
            singleOCRNote = "已移除该页；文本框内容保持不变，如有重复可手动删改。"
        }
    }

    // MARK: - Single mode

    @ViewBuilder
    private var singleSections: some View {
        Section("学生") {
            if students.isEmpty {
                Text("该班级还没有学生，请先在「管理班级」中添加学生。")
                    .foregroundStyle(.secondary)
            } else {
                Picker("选择学生", selection: $selectedStudentId) {
                    Text("请选择").tag(Optional<Int>.none)
                    ForEach(students) { s in
                        Text(s.studentNo.isEmpty ? s.name : "\(s.studentNo) \(s.name)")
                            .tag(Optional(s.id))
                    }
                }
            }
        }
        Section {
            TextEditor(text: $text)
                .font(.system(size: 15))
                .frame(minHeight: 160)
                .scrollContentBackground(.hidden)
                .padding(8)
                .background(FS.fill, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        } header: {
            Text("作文文本")
        } footer: {
            Text("可以直接录入电子文本；如果是一篇多页手写作文，可在下方一次选择或继续添加多页照片，由手机本地逐页识别并按顺序拼合文本（不消耗大模型 token）。同一学生再次保存会覆盖上一次提交，只保留最新一份；批量录入多名学生请切换到「批量拍照」。")
        }
        Section("手写拍照（可选，支持多页）") {
            PhotosPicker(selection: $singlePickerItems, maxSelectionCount: 10, matching: .images) {
                Label(singlePhotos.isEmpty ? "选择多页作文照片（可多选）" : "继续添加照片", systemImage: "photo.on.rectangle.angled")
            }
            .disabled(busy || singleRecognizing || singlePhotos.count >= 20)
            if !singlePhotos.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(Array(singlePhotos.enumerated()), id: \.element.id) { idx, photo in
                            ZStack(alignment: .topTrailing) {
                                Image(uiImage: photo.image)
                                    .resizable()
                                    .scaledToFill()
                                    .frame(width: 82, height: 82)
                                    .clipShape(RoundedRectangle(cornerRadius: 8))
                                    .overlay(alignment: .bottomLeading) {
                                        Text("第 \(idx + 1) 页")
                                            .font(.caption2.bold())
                                            .foregroundStyle(.white)
                                            .padding(.horizontal, 5)
                                            .padding(.vertical, 1)
                                            .background(.black.opacity(0.55), in: Capsule())
                                            .padding(4)
                                    }
                                Button {
                                    removeSinglePhoto(photo)
                                } label: {
                                    Image(systemName: "xmark.circle.fill")
                                        .font(.system(size: 18))
                                        .symbolRenderingMode(.palette)
                                        .foregroundStyle(.white, .black.opacity(0.65))
                                }
                                .buttonStyle(.plain)
                                .disabled(busy || singleRecognizing)
                                .offset(x: 4, y: -4)
                            }
                            .padding(.top, 4)
                            .padding(.trailing, 4)
                        }
                    }
                    .padding(.vertical, 2)
                }
                Text("已选 \(singlePhotos.count) 页，按页码顺序识别与拼合文本；保存时会一并上传全部图片。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if singleRecognizing {
                HStack(spacing: 8) {
                    ProgressView()
                    Text("正在本机识别文字…").font(.footnote).foregroundStyle(.secondary)
                }
            }
            if let singleOCRNote {
                Text(singleOCRNote)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    // MARK: - Batch mode

    @ViewBuilder
    private var batchSections: some View {
        Section {
            if students.isEmpty {
                Text("该班级还没有学生，请先在「管理班级」中添加学生后再批量上传。")
                    .foregroundStyle(.secondary)
            }
            PhotosPicker(selection: $batchPickerItems, maxSelectionCount: 30, matching: .images) {
                Label(batchPhotos.isEmpty ? "选择/拍摄多张作文照片" : "重新选择照片（已选 \(batchPhotos.count) 张）", systemImage: "photo.stack")
            }
            .disabled(busy || students.isEmpty)
            if loadingPhotos {
                HStack(spacing: 8) {
                    ProgressView()
                    Text(batchProgress ?? "正在读取照片…").font(.footnote).foregroundStyle(.secondary)
                }
            }
            if !batchPhotos.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(Array(batchPhotos.enumerated()), id: \.element.id) { idx, photo in
                            Image(uiImage: photo.image)
                                .resizable()
                                .scaledToFill()
                                .frame(width: 76, height: 76)
                                .clipShape(RoundedRectangle(cornerRadius: 8))
                                .overlay(alignment: .topLeading) {
                                    Text("\(idx + 1)")
                                        .font(.caption2.bold())
                                        .foregroundStyle(.white)
                                        .padding(.horizontal, 5)
                                        .padding(.vertical, 1)
                                        .background(.black.opacity(0.55), in: Capsule())
                                        .padding(4)
                                }
                        }
                    }
                    .padding(.vertical, 4)
                }
            }
        } header: {
            Text("批量拍照（一次最多 30 张）")
        } footer: {
            Text("每张照片视为一篇（或一页）手写作文：在手机本地逐张识别文字与姓名（不消耗大模型 token），并按本班学生名单自动匹配。同一批次里同一学生的多张照片会合并为一份多页作文；同一学生已有提交时，本次上传会覆盖上一次提交，只保留最新一份；未匹配到学生的照片会列出原因，可切回「单篇录入」手动指定学生上传。")
        }

        if let batchResult {
            Section {
                Text(batchSummaryText(batchResult))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                ForEach(Array(batchResult.items.enumerated()), id: \.offset) { idx, item in
                    batchResultRow(index: idx + 1, item: item)
                }
                if batchResult.unmatched > 0 {
                    Text("未匹配的照片可切换到「单篇录入」，在「手写拍照」中重新选择并手动指定学生。")
                        .font(.caption)
                        .foregroundStyle(FS.warning)
                }
            } header: {
                Text("匹配结果")
            } footer: {
                if batchResult.matched > 0 {
                    Text("已匹配的作文状态为「待批改」，关闭本页后可在列表中直接开始批改。")
                }
            }
        }
    }

    private func batchResultRow(index: Int, item: BatchSubmissionItem) -> some View {
        let color = batchStatusColor(item.status)
        return HStack(alignment: .top, spacing: 10) {
            Image(systemName: batchStatusIcon(item.status))
                .foregroundStyle(color)
                .frame(width: 22)
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text("照片 \(index)").font(.subheadline.weight(.medium))
                    if !item.studentName.isEmpty {
                        Text(item.studentName).font(.subheadline)
                        if !item.studentNo.isEmpty {
                            Text(item.studentNo)
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                    }
                    Spacer(minLength: 0)
                    StatusChip(text: batchStatusLabel(item.status), color: color)
                }
                if item.status == "created" || item.status == "replaced" || item.status == "appended" {
                    Text(batchMatchedDetail(item))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    Text(item.reason.isEmpty ? "未能处理该照片" : item.reason)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(.vertical, 2)
    }

    private func batchSummaryText(_ result: BatchSubmissionResult) -> String {
        let replaced = result.replacedCount
        let createdNew = max(0, result.created - replaced)
        var parts = ["新建 \(createdNew) 份作文"]
        if replaced > 0 {
            parts.append("覆盖 \(replaced) 份旧提交")
        }
        return "共 \(result.total) 张：匹配 \(result.matched) 张（\(parts.joined(separator: "，"))），未匹配 \(result.unmatched) 张"
    }

    private func batchMatchedDetail(_ item: BatchSubmissionItem) -> String {
        var parts: [String] = []
        switch item.status {
        case "created":
            parts.append("已按姓名匹配并新建作文")
        case "replaced":
            parts.append("已按姓名匹配并覆盖该学生上一次提交")
        default:
            parts.append("已按姓名匹配，追加为同名学生作文的新一页")
        }
        if !item.detectedName.isEmpty && item.detectedName != item.studentName {
            parts.append("识别姓名：\(item.detectedName)")
        }
        if let sid = item.submission?.id {
            parts.append("作文编号 #\(sid)")
        }
        return parts.joined(separator: "；")
    }

    private func batchStatusLabel(_ status: String) -> String {
        switch status {
        case "created": return "已匹配"
        case "replaced": return "已覆盖"
        case "appended": return "已合并"
        case "unmatched": return "未匹配"
        default: return "失败"
        }
    }

    private func batchStatusColor(_ status: String) -> Color {
        switch status {
        case "created", "replaced", "appended": return .green
        case "unmatched": return .orange
        default: return .red
        }
    }

    private func batchStatusIcon(_ status: String) -> String {
        switch status {
        case "created": return "checkmark.circle.fill"
        case "replaced": return "arrow.triangle.2.circlepath.circle.fill"
        case "appended": return "plus.circle.fill"
        case "unmatched": return "questionmark.circle.fill"
        default: return "xmark.circle.fill"
        }
    }

    private func loadBatchPhotos(_ items: [PhotosPickerItem]) async {
        guard !items.isEmpty else {
            batchPhotos = []
            batchProgress = nil
            return
        }
        loadingPhotos = true
        batchProgress = nil
        defer {
            loadingPhotos = false
            batchProgress = nil
        }
        var raw: [(Data, UIImage)] = []
        for item in items {
            guard !Task.isCancelled else { return }
            if let data = try? await item.loadTransferable(type: Data.self), let img = UIImage(data: data) {
                let jpeg = img.resized(maxDimension: 1600).jpegData(compressionQuality: 0.8) ?? data
                if let preview = UIImage(data: jpeg) {
                    raw.append((jpeg, preview))
                }
            }
        }
        var loaded: [BatchPhoto] = []
        for (idx, pair) in raw.enumerated() {
            guard !Task.isCancelled else { return }
            batchProgress = "正在本机识别文字 \(idx + 1)/\(raw.count)…"
            let recognized = ((try? await LocalOCR.recognize(pair.1)) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            loaded.append(BatchPhoto(data: pair.0, image: pair.1, text: recognized))
        }
        batchPhotos = loaded
        if loaded.count < items.count {
            errorMsg = "有 \(items.count - loaded.count) 张照片读取失败，已跳过。"
        }
    }

    private func startBatch() {
        errorMsg = nil
        guard !batchPhotos.isEmpty else {
            errorMsg = "请先选择照片"
            return
        }
        batchResult = nil
        if !app.isOnline {
            startLocalBatch()
            return
        }
        busy = true
        Task {
            defer { busy = false }
            do {
                let parts = batchPhotos.enumerated().map { idx, photo in
                    UploadFilePart(filename: "photo-\(idx + 1).jpg", data: photo.data, mimeType: "image/jpeg")
                }
                let result = try await app.api.batchUploadImages(
                    taskId: task.id, files: parts, localTexts: batchPhotos.map { $0.text }
                )
                for (i, item) in result.items.enumerated() {
                    guard let sub = item.submission else { continue }
                    let photoIdx = Self.uploadedPhotoIndex(filename: item.filename, fallback: i, count: batchPhotos.count)
                    guard let photoIdx else { continue }
                    let imageIdx = max(0, sub.imageKeys.count - 1)
                    app.offline.cacheServerImage(
                        submissionId: sub.id, index: imageIdx, data: batchPhotos[photoIdx].data
                    )
                }
                batchResult = result
                if result.created > 0 || result.replacedCount > 0 {
                    onCreated()
                }
            } catch {
                errorMsg = error.localizedDescription
            }
        }
    }

    private static func uploadedPhotoIndex(filename: String, fallback: Int, count: Int) -> Int? {
        let base = (filename as NSString).lastPathComponent
        if base.hasPrefix("photo-"), let dot = base.firstIndex(of: ".") {
            let num = String(base[base.index(base.startIndex, offsetBy: 6)..<dot])
            if let n = Int(num), n >= 1, n <= count { return n - 1 }
        }
        return fallback >= 0 && fallback < count ? fallback : nil
    }

    private struct LocalMatchResult {
        let student: Student?
        let detectedName: String
        let reason: String
    }

    private static func norm(_ value: String) -> String {
        value.filter { !$0.isWhitespace }
    }

    private static func matchStudentByHead(_ text: String, students: [Student]) -> LocalMatchResult {
        let lines = text.split(whereSeparator: { $0 == "\n" || $0 == "\r" }).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        let head = String(norm(lines.prefix(3).joined()).prefix(100))
        guard !head.isEmpty else { return LocalMatchResult(student: nil, detectedName: "", reason: "") }
        let matched = students.filter { !norm($0.name).isEmpty && head.contains(norm($0.name)) }
        if matched.count == 1 { return LocalMatchResult(student: matched[0], detectedName: "", reason: "") }
        if matched.count > 1 {
            let names = Set(matched.map { $0.name }).sorted().joined(separator: "、")
            return LocalMatchResult(student: nil, detectedName: names, reason: "匹配到多名学生（\(names)），请手动选择")
        }
        return LocalMatchResult(student: nil, detectedName: "", reason: "")
    }

    private static func resolveLocalMatch(_ matched: [Student], detectedName: String) -> LocalMatchResult {
        let unique = Dictionary(grouping: matched, by: { $0.id }).compactMap { $0.value.first }
        if unique.count == 1 {
            return LocalMatchResult(student: unique[0], detectedName: detectedName.isEmpty ? unique[0].name : detectedName, reason: "")
        }
        if unique.count > 1 {
            let names = Set(unique.map { $0.name }).sorted().joined(separator: "、")
            return LocalMatchResult(student: nil, detectedName: detectedName.isEmpty ? names : detectedName, reason: "匹配到多名学生（\(names)），请手动选择")
        }
        return LocalMatchResult(student: nil, detectedName: detectedName, reason: "")
    }

    private static func matchStudent(text: String, filename: String, students: [Student]) -> LocalMatchResult {
        if students.isEmpty {
            return LocalMatchResult(student: nil, detectedName: "", reason: "班级中还没有学生，请先在「管理班级」中添加学生")
        }
        let pattern = "(?:学生姓名|姓名|名字)[ \\t:：]*([\\u4e00-\\u9fff·A-Za-z]{2,20})"
        let regex = try? NSRegularExpression(pattern: pattern)
        let ns = text as NSString
        var firstLabeledUnmatched = ""
        let matches = regex?.matches(in: text, range: NSRange(location: 0, length: ns.length)) ?? []
        for m in matches where m.numberOfRanges > 1 {
            let name = ns.substring(with: m.range(at: 1)).trimmingCharacters(in: .whitespaces)
            let cand = norm(name)
            let exact = students.filter { norm($0.name) == cand }
            if !exact.isEmpty { return resolveLocalMatch(exact, detectedName: name) }
            let contained = students.filter { !norm($0.name).isEmpty && cand.contains(norm($0.name)) }
            if !contained.isEmpty {
                let longest = contained.map { norm($0.name).count }.max() ?? 0
                let best = contained.filter { norm($0.name).count == longest }
                return resolveLocalMatch(best, detectedName: name)
            }
            if firstLabeledUnmatched.isEmpty { firstLabeledUnmatched = name }
        }
        let base = norm((filename as NSString).deletingPathExtension)
        if !base.isEmpty {
            let byName = students.filter { !norm($0.name).isEmpty && base.contains(norm($0.name)) }
            if !byName.isEmpty { return resolveLocalMatch(byName, detectedName: "") }
        }
        let byHead = matchStudentByHead(text, students: students)
        if byHead.student != nil || !byHead.reason.isEmpty { return byHead }
        if !firstLabeledUnmatched.isEmpty {
            return LocalMatchResult(student: nil, detectedName: firstLabeledUnmatched, reason: "识别到姓名「\(firstLabeledUnmatched)」，但班级中没有该学生")
        }
        return LocalMatchResult(student: nil, detectedName: "", reason: "未识别到学生姓名")
    }

    private func startLocalBatch() {
        var items: [BatchSubmissionItem] = []
        var created = 0
        var replaced = 0
        var matched = 0
        var unmatched = 0
        var batchSubs: [Int: Submission] = [:]
        for (idx, photo) in batchPhotos.enumerated() {
            let filename = "photo-\(idx + 1).jpg"
            let text = photo.text.trimmingCharacters(in: .whitespacesAndNewlines)
            if text.isEmpty {
                items.append(BatchSubmissionItem(
                    filename: filename, detectedName: "", status: "unmatched",
                    reason: "本地未识别到文字，请重拍清晰照片或手动录入",
                    studentId: nil, studentName: "", studentNo: "", submission: nil
                ))
                unmatched += 1
                continue
            }
            let match = Self.matchStudent(text: text, filename: filename, students: students)
            guard let student = match.student else {
                items.append(BatchSubmissionItem(
                    filename: filename, detectedName: match.detectedName, status: "unmatched",
                    reason: match.reason.isEmpty ? "未匹配到学生，请手动选择学生后单独上传" : match.reason,
                    studentId: nil, studentName: "", studentNo: "", submission: nil
                ))
                unmatched += 1
                continue
            }
            let status: String
            let sub: Submission
            if let existing = batchSubs[student.id] {
                status = "appended"
                if let updated = app.offline.localAppendSubmissionImage(
                    taskId: task.id, submissionId: existing.id, imageData: photo.data, appendedText: text
                ) {
                    sub = updated
                } else {
                    sub = existing
                }
            } else {
                let hadExisting = app.offline.cachedSubmissions(taskId: task.id).contains { old in
                    if student.id != 0 && old.studentId == student.id { return true }
                    guard !student.name.isEmpty, old.studentName == student.name else { return false }
                    return student.studentNo.isEmpty || old.studentNo.isEmpty || old.studentNo == student.studentNo
                }
                status = hadExisting ? "replaced" : "created"
                let newSub = app.offline.localCreateSubmission(
                    taskId: task.id, studentId: student.id,
                    studentName: student.name, studentNo: student.studentNo,
                    text: text, status: "ocr_done"
                )
                sub = app.offline.localAppendSubmissionImage(
                    taskId: task.id, submissionId: newSub.id, imageData: photo.data, appendedText: nil
                ) ?? newSub
                created += 1
                if hadExisting { replaced += 1 }
            }
            batchSubs[student.id] = sub
            matched += 1
            items.append(BatchSubmissionItem(
                filename: filename,
                detectedName: match.detectedName.isEmpty ? student.name : match.detectedName,
                status: status, reason: "",
                studentId: student.id, studentName: student.name, studentNo: student.studentNo,
                submission: sub
            ))
        }
        batchResult = BatchSubmissionResult(total: batchPhotos.count, matched: matched, created: created, replaced: replaced, unmatched: unmatched, items: items)
        if created > 0 {
            onCreated()
        }
    }

    // MARK: - Single save

    private func save() {
        errorMsg = nil
        guard let sid = selectedStudentId else {
            errorMsg = "请选择学生"
            return
        }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            errorMsg = singlePhotos.isEmpty ? "请填写作文文本或选择手写照片" : "照片还没有识别出文字，请手动填写或重新拍照"
            return
        }
        let photos = singlePhotos
        busy = true
        Task {
            defer { busy = false }
            do {
                if app.isOnline {
                    var sub = try await app.api.createSubmission(taskId: task.id, studentId: sid, text: trimmed)
                    for (idx, photo) in photos.enumerated() {
                        sub = try await app.api.uploadImage(
                            submissionId: sub.id,
                            filename: "essay-\(sub.id)-p\(idx + 1).jpg",
                            data: photo.data,
                            mimeType: "image/jpeg"
                        )
                        let imageIdx = max(0, sub.imageKeys.count - 1)
                        app.offline.cacheServerImage(submissionId: sub.id, index: imageIdx, data: photo.data)
                    }
                } else {
                    let student = students.first(where: { $0.id == sid })
                    let sub = app.offline.localCreateSubmission(
                        taskId: task.id, studentId: sid,
                        studentName: student?.name ?? "", studentNo: student?.studentNo ?? "",
                        text: trimmed
                    )
                    for photo in photos {
                        _ = app.offline.localAppendSubmissionImage(taskId: task.id, submissionId: sub.id, imageData: photo.data, appendedText: nil)
                    }
                }
                onCreated()
                dismiss()
            } catch {
                errorMsg = error.localizedDescription
            }
        }
    }
}
