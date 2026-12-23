import SwiftUI
import UIKit

private enum AnnotationEditorTarget: Identifiable {
    case new
    case edit(Int)

    var id: String {
        switch self {
        case .new: return "new"
        case .edit(let idx): return "edit-\(idx)"
        }
    }
}

private struct ImagePreview: Identifiable {
    let id = UUID()
    let image: UIImage
    let title: String
}

struct ReviewWorkspaceView: View {
    @EnvironmentObject var app: AppState
    @Environment(\.horizontalSizeClass) private var hSize

    private let submissionId: Int
    private let taskId: Int
    private let isLocal: Bool
    private let taskTitle: String
    private let taskGrade: String
    private let taskGenre: String
    private let wordLimit: Int?
    private let dims: [RubricDimension]

    @State private var submission: Submission
    @State private var result: CorrectionResult?
    @State private var workingContent: ResultContent?
    @State private var workingAnnotations: [Annotation] = []
    @State private var loading = true
    @State private var busyMessage: String?
    @State private var errorMessage: String?
    @State private var noticeMessage: String?
    @State private var editorTarget: AnnotationEditorTarget?
    @State private var shareItem: ShareItem?
    @State private var compactPane = 0
    @State private var originalImages: [UIImage] = []
    @State private var compositeImages: [UIImage] = []
    @State private var loadingImages = false
    @State private var imageError: String?
    @State private var compositeBusy = false
    @State private var imagesVersion = 0
    @State private var zoomTarget: ImagePreview?
    @State private var editingEssayText = false
    @State private var draftEssayText = ""
    @State private var savingEssayText = false
    @State private var serverCorrecting = false
    @State private var serverJobId: Int?

    /// Same workspace for both server-backed and direct/offline submissions.
    init(submission: Submission, task: EssayTask, rubricDimensions: [RubricDimension], local: Bool = false) {
        self.isLocal = local
        self.submissionId = submission.id
        self.taskId = task.id
        self.taskTitle = task.title
        self.taskGrade = task.grade
        self.taskGenre = task.genre
        self.wordLimit = task.wordLimit
        self.dims = rubricDimensions.isEmpty ? DirectLLMClient.defaultDimensions : rubricDimensions
        _submission = State(initialValue: submission)
    }

    /// Legacy local submission entry point.
    init(localSubmission: Submission, task: LocalTask) {
        self.isLocal = true
        self.submissionId = localSubmission.id
        self.taskId = task.id
        self.taskTitle = task.title
        self.taskGrade = task.grade
        self.taskGenre = task.genre
        self.wordLimit = task.wordLimit
        self.dims = task.rubric.isEmpty ? DirectLLMClient.defaultDimensions : task.rubric
        _submission = State(initialValue: localSubmission)
    }

    var body: some View {
        Group {
            if loading {
                ProgressView("加载中…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if hSize == .compact {
                compactWorkspace
            } else {
                GeometryReader { geo in
                    HStack(alignment: .top, spacing: 0) {
                        essayPane
                            .frame(width: max(320, geo.size.width * 0.42))
                        Divider()
                        reviewPane
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
            }
        }
        .navigationTitle(submission.studentName.isEmpty ? "批改工作台" : "\(submission.studentName) · 批改")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button {
                    exportPDF()
                } label: {
                    Label("导出 PDF", systemImage: "square.and.arrow.up")
                }
                .disabled(workingContent == nil || busyMessage != nil || serverCorrecting)
            }
        }
        .safeAreaInset(edge: .bottom) {
            bottomBar
        }
        .overlay {
            if let busyMessage {
                busyOverlay(busyMessage)
            }
        }
        .sheet(item: $shareItem) { item in
            ActivityView(items: [item.url])
        }
        .sheet(item: $editorTarget) { target in
            editorSheet(target)
        }
        .sheet(item: $zoomTarget) { item in
            ImagePreviewSheet(item: item)
        }
        .sheet(isPresented: $editingEssayText) {
            essayTextEditorSheet
        }
        .task { await loadInitial() }
        .task(id: submissionId) { await loadImages() }
        .task(id: compositeKey) { await regenerateComposites() }
        .task(id: serverCorrecting) {
            if serverCorrecting {
                await pollServerCorrection()
            }
        }
    }

    private var serverProgressBanner: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                FeishuIconBadge(icon: "sparkles", color: FS.primary, size: 32)
                VStack(alignment: .leading, spacing: 2) {
                    Text("AI 正在批改")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(FS.textPrimary)
                    Text("可先返回，完成后会自动显示结果。")
                        .font(.caption)
                        .foregroundStyle(FS.textSecondary)
                }
                Spacer(minLength: 0)
                ProgressView()
                    .tint(FS.primary)
            }
            ProgressView()
                .progressViewStyle(.linear)
                .tint(FS.primary)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(FS.primarySoft, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(FS.primary.opacity(0.18), lineWidth: 0.5)
        )
    }

    // MARK: - Compact (iPhone) layout

    private var compactWorkspace: some View {
        VStack(spacing: 0) {
            Picker("视图切换", selection: $compactPane) {
                Text("作文原文").tag(0)
                Text("批注与评分").tag(1)
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 16)
            .padding(.top, 10)
            .padding(.bottom, 8)
            .background(FS.bg)
            if serverCorrecting {
                serverProgressBanner
                    .padding(.horizontal, 16)
                    .padding(.bottom, 8)
                    .background(FS.bg)
            }
            Rectangle()
                .fill(FS.separator)
                .frame(height: 0.5)
            if compactPane == 0 {
                essayPane
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                reviewPane
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(FS.bg)
    }

    // MARK: - Left pane: essay

    private var essayText: String { submission.displayText }

    private var essayPane: some View {
        ZStack {
            FS.bg.ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    essayHeaderCard
                    if loadingImages || imageError != nil || !originalImages.isEmpty {
                        SectionCard(
                            "修改前 · 原图",
                            subtitle: originalImages.isEmpty ? nil : "点击图片可放大查看",
                            icon: "photo.on.rectangle.angled"
                        ) {
                            if loadingImages {
                                HStack(spacing: 8) {
                                    ProgressView().tint(FS.primary)
                                    Text("正在加载原图…")
                                        .font(.footnote)
                                        .foregroundStyle(FS.textSecondary)
                                }
                            }
                            if let imageError {
                                Text(imageError)
                                    .font(.caption)
                                    .foregroundStyle(FS.warning)
                            }
                            ForEach(Array(originalImages.enumerated()), id: \.offset) { idx, img in
                                VStack(alignment: .leading, spacing: 6) {
                                    Button {
                                        zoomTarget = ImagePreview(image: img, title: "修改前原图 \(idx + 1)")
                                    } label: {
                                        Image(uiImage: img)
                                            .resizable()
                                            .scaledToFit()
                                            .frame(maxWidth: .infinity)
                                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                            .overlay(
                                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                                    .stroke(FS.border.opacity(0.6), lineWidth: 0.5)
                                            )
                                    }
                                    .buttonStyle(.plain)
                                    if originalImages.count > 1 {
                                        Text("第 \(idx + 1) 页（点击放大）")
                                            .font(.caption2)
                                            .foregroundStyle(FS.textTertiary)
                                    }
                                }
                            }
                        }
                    }
                    essayTextCard
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private var essayHeaderCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text(submission.studentName.isEmpty ? "未填写姓名" : submission.studentName)
                    .font(.system(size: 19, weight: .semibold))
                    .foregroundStyle(FS.textPrimary)
                if !submission.studentNo.isEmpty {
                    Text(submission.studentNo)
                        .font(.system(size: 12, weight: .medium).monospacedDigit())
                        .foregroundStyle(FS.textSecondary)
                }
                Spacer()
                StatusChip(text: submission.statusLabel, color: submissionStatusColor(submission.status))
            }
            HStack(spacing: 6) {
                StatusChip(text: "\(taskGrade) · \(taskGenre)", color: FS.primary)
                if let wordLimit, wordLimit > 0 {
                    StatusChip(text: "约 \(wordLimit) 字", color: FS.textSecondary)
                }
                StatusChip(text: "实际 \(essayText.filter { !$0.isWhitespace }.count) 字", color: FS.textSecondary)
                Spacer(minLength: 0)
            }
            FeishuDivider()
            HStack(spacing: 14) {
                legend("error")
                legend("warning")
                legend("suggestion")
                Spacer()
            }
        }
        .feishuCard(padding: 14)
    }

    private var essayTextCard: some View {
        SectionCard(
            "修改前 · 原文",
            subtitle: "识别有误时可手动修改并保存",
            icon: "text.alignleft"
        ) {
            if essayText.isEmpty {
                Text("（暂无文本）")
                    .font(.footnote)
                    .foregroundStyle(FS.textSecondary)
            } else {
                Text(highlightedEssay())
                    .font(.system(size: 17))
                    .foregroundStyle(FS.textPrimary)
                    .lineSpacing(7)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .overlay(alignment: .topTrailing) {
            Button {
                draftEssayText = essayText
                editingEssayText = true
            } label: {
                Label("修改原文", systemImage: "pencil")
            }
            .buttonStyle(FeishuSecondaryButtonStyle(height: 30, fontSize: 12, cornerRadius: 8, horizontalPadding: 10))
            .padding(.trailing, 12)
            .padding(.top, 13)
        }
    }

    private func legend(_ sev: String) -> some View {
        HStack(spacing: 4) {
            Circle()
                .fill(severityColor(sev))
                .frame(width: 7, height: 7)
            Text(severityLabel(sev))
                .font(.caption2)
                .foregroundStyle(FS.textSecondary)
        }
    }

    private func highlightedEssay() -> AttributedString {
        let text = essayText
        let nsText = text as NSString
        var ranges: [(NSRange, String)] = []
        for a in workingAnnotations where !a.quote.isEmpty && a.status != "rejected" {
            var ns = nsText.range(of: a.quote)
            if ns.location == NSNotFound {
                var stripped = a.quote.trimmingCharacters(in: .whitespacesAndNewlines)
                while let last = stripped.last, DirectLLMClient.trailingPunct.contains(last) {
                    stripped.removeLast()
                }
                if !stripped.isEmpty {
                    ns = nsText.range(of: stripped)
                }
            }
            if ns.location != NSNotFound && ns.length > 0 {
                ranges.append((ns, a.severity))
            }
        }
        ranges.sort { $0.0.location < $1.0.location }

        var attr = AttributedString()
        var cursor = 0
        for (ns, sev) in ranges {
            if ns.location < cursor { continue }
            if ns.location > cursor {
                attr.append(AttributedString(nsText.substring(with: NSRange(location: cursor, length: ns.location - cursor))))
            }
            var piece = AttributedString(nsText.substring(with: ns))
            piece.backgroundColor = severityColor(sev).opacity(0.22)
            piece.foregroundColor = severityColor(sev)
            attr.append(piece)
            cursor = ns.location + ns.length
        }
        if cursor < nsText.length {
            attr.append(AttributedString(nsText.substring(from: cursor)))
        }
        return attr
    }

    private var essayTextEditorSheet: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 10) {
                Text("修正识别错误的文字，保存后会更新修改前的作文原文。")
                    .font(.footnote)
                    .foregroundStyle(FS.textSecondary)
                TextEditor(text: $draftEssayText)
                    .font(.system(size: 17))
                    .foregroundStyle(FS.textPrimary)
                    .lineSpacing(6)
                    .scrollContentBackground(.hidden)
                    .padding(10)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(FS.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .stroke(FS.border, lineWidth: 0.5)
                    )
            }
            .padding(16)
            .feishuPage()
            .navigationTitle("修改作文原文")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { editingEssayText = false }
                        .foregroundStyle(FS.textSecondary)
                        .disabled(savingEssayText)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(savingEssayText ? "保存中…" : "保存") {
                        Task { await saveEssayText() }
                    }
                    .fontWeight(.semibold)
                    .disabled(savingEssayText || draftEssayText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }

    private func saveEssayText() async {
        let text = draftEssayText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        savingEssayText = true
        errorMessage = nil
        defer { savingEssayText = false }
        do {
            if isLocal {
                app.offline.updateSubmission(taskId: taskId, submissionId: submissionId, markDirty: true) { sub in
                    sub.cleanText = text
                    if sub.sourceType == "image" {
                        sub.ocrText = text
                    } else if sub.sourceType == "text" {
                        sub.rawText = text
                    } else {
                        sub.rawText = text
                        if sub.ocrText != nil { sub.ocrText = text }
                    }
                    if sub.status == "pending" { sub.status = "ocr_done" }
                }
                if let updated = app.offline.cachedSubmissions(taskId: taskId).first(where: { $0.id == submissionId }) {
                    submission = updated
                }
            } else {
                let updated = try await app.api.updateSubmissionText(submissionId: submissionId, text: text)
                submission = updated
                app.offline.updateSubmission(taskId: taskId, submissionId: submissionId) { sub in
                    sub.sourceType = updated.sourceType
                    sub.rawText = updated.rawText
                    sub.ocrText = updated.ocrText
                    sub.cleanText = updated.cleanText
                    sub.status = updated.status
                    sub.updatedAt = updated.updatedAt
                }
            }
            editingEssayText = false
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    // MARK: - Right pane: review

    private var reviewPane: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if let errorMessage {
                    ErrorBanner(message: errorMessage)
                }
                if let noticeMessage {
                    WarningBanner(message: noticeMessage)
                }
                if serverCorrecting && hSize != .compact {
                    serverProgressBanner
                }
                if workingContent == nil {
                    emptyReviewState
                } else {
                    compositeCard
                    scoreCard
                    textFieldsCard
                    annotationsCard
                }
            }
            .padding(16)
        }
        .background(FS.bg.ignoresSafeArea())
    }

    private var emptyReviewState: some View {
        VStack(alignment: .leading, spacing: 12) {
            FeishuIconBadge(icon: "sparkles", color: FS.primary, size: 52)
            Text("这篇作文还没有批改")
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(FS.textPrimary)
            Text("点击下方「AI 批改」生成初评与逐句批注，再进入教师复核。")
                .font(.footnote)
                .foregroundStyle(FS.textSecondary)
                .lineSpacing(2)
            if isLocal && !app.allowsDirectLLM {
                WarningBanner(message: "当前为「仅服务端」连接模式：服务器不可达时仅支持录入与暂存草稿，联网后可批改；也可在「设置 → 连接模式」切换为自动或仅直连。")
            } else if isLocal && !app.llmConfig.isConfigured {
                WarningBanner(message: "尚未配置大模型，请先到「设置 → AI 模型」填写并测试连接。")
            }
        }
        .feishuCard()
    }

    @ViewBuilder
    private var compositeCard: some View {
        if !originalImages.isEmpty {
            SectionCard("修改后合成图", subtitle: "原图 + 当前未忽略批注，点击可放大", icon: "photo.stack.fill") {
                if compositeImages.isEmpty {
                    HStack(spacing: 8) {
                        if compositeBusy || loadingImages {
                            ProgressView().tint(FS.primary)
                        }
                        Text(compositeBusy || loadingImages ? "正在合成批改图…" : "暂无合成图")
                            .font(.footnote)
                            .foregroundStyle(FS.textSecondary)
                    }
                } else {
                    ForEach(Array(compositeImages.enumerated()), id: \.offset) { idx, img in
                        Button {
                            zoomTarget = ImagePreview(image: img, title: "修改后合成图 \(idx + 1)")
                        } label: {
                            Image(uiImage: img)
                                .resizable()
                                .scaledToFit()
                                .frame(maxWidth: .infinity)
                                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        .stroke(FS.border.opacity(0.6), lineWidth: 0.5)
                                )
                        }
                        .buttonStyle(.plain)
                    }
                    Text("随批注的采纳 / 忽略 / 编辑自动更新。")
                        .font(.caption)
                        .foregroundStyle(FS.textTertiary)
                }
            }
        }
    }

    private var compositeKey: String {
        let parts = workingAnnotations.filter { $0.status != "rejected" }.map {
            "\($0.rowId)|\($0.severity)|\($0.quote)|\($0.revised)|\($0.suggestion)|\($0.problem)"
        }
        return "\(imagesVersion)#\(parts.joined(separator: "~"))"
    }

    private var orderedDims: [RubricDimension] {
        guard let content = workingContent else { return dims }
        let base = dims.filter { content.scores[$0.key] != nil }
        let extraKeys = content.scores.keys
            .filter { k in !dims.contains(where: { $0.key == k }) }
            .sorted()
        let extras = extraKeys.compactMap { key -> RubricDimension? in
            guard let item = content.scores[key] else { return nil }
            return RubricDimension(key: key, name: key, maxScore: item.max)
        }
        return base + extras
    }

    private var totalMax: Double {
        guard let content = workingContent else { return 0 }
        return ((content.scores.values.reduce(0) { $0 + $1.max }) * 10).rounded() / 10
    }

    private var pendingAnnotationCount: Int {
        workingAnnotations.filter { $0.status == "pending" }.count
    }

    private var scoreCard: some View {
        SectionCard("评分", subtitle: "教师可调整，步长 0.5", icon: "star.fill") {
            let dimsList = orderedDims
            ForEach(Array(dimsList.enumerated()), id: \.element.id) { idx, dim in
                if let item = workingContent?.scores[dim.key] {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 10) {
                            Text(dim.name)
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(FS.textPrimary)
                            Spacer(minLength: 4)
                            Text("\(fmtScore(item.score)) / \(fmtScore(item.max))")
                                .font(.system(size: 13, weight: .semibold).monospacedDigit())
                                .foregroundStyle(FS.primary)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(FS.primarySoft, in: Capsule())
                            Stepper("", value: scoreBinding(for: dim.key), in: 0...max(0.5, item.max), step: 0.5)
                                .labelsHidden()
                        }
                        TextField("评分理由", text: commentBinding(for: dim.key), axis: .vertical)
                            .font(.system(size: 13))
                            .foregroundStyle(FS.textSecondary)
                            .feishuFieldBackground(radius: 8)
                    }
                    .padding(.vertical, 2)
                    if idx < dimsList.count - 1 {
                        FeishuDivider()
                    }
                }
            }
            HStack {
                Text("总分")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(FS.textPrimary)
                Spacer()
                Text("\(fmtScore(workingContent?.totalScore ?? 0)) / \(fmtScore(totalMax))")
                    .font(.system(size: 18, weight: .bold).monospacedDigit())
                    .foregroundStyle(FS.primary)
            }
            .padding(.top, 2)
        }
    }

    private func fieldLabel(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(FS.textPrimary)
    }

    private var textFieldsCard: some View {
        SectionCard("总评与建议", icon: "text.bubble.fill") {
            VStack(alignment: .leading, spacing: 6) {
                fieldLabel("总评")
                TextEditor(text: summaryBinding)
                    .font(.system(size: 14))
                    .foregroundStyle(FS.textPrimary)
                    .lineSpacing(3)
                    .frame(minHeight: 96)
                    .scrollContentBackground(.hidden)
                    .padding(8)
                    .background(FS.fill, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
            bulletEditor(title: "亮点", keyPath: \.strengths)
            bulletEditor(title: "改进方向", keyPath: \.improvements)
            VStack(alignment: .leading, spacing: 6) {
                fieldLabel("下一步练习建议")
                TextField("下一步练习建议", text: nextStepsBinding, axis: .vertical)
                    .font(.system(size: 14))
                    .foregroundStyle(FS.textPrimary)
                    .feishuFieldBackground(radius: 10)
            }
        }
    }

    private func bulletEditor(title: String, keyPath: WritableKeyPath<ResultContent, [String]>) -> some View {
        let items = workingContent?[keyPath: keyPath] ?? []
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                fieldLabel(title)
                Spacer()
                Button {
                    addListItem(keyPath)
                } label: {
                    Label("添加", systemImage: "plus.circle.fill")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(FS.primary)
                }
                .buttonStyle(.plain)
            }
            if items.isEmpty {
                Text("暂无")
                    .font(.footnote)
                    .foregroundStyle(FS.textTertiary)
            }
            ForEach(Array(items.indices), id: \.self) { idx in
                HStack(alignment: .top, spacing: 6) {
                    TextField(title, text: listBinding(keyPath, index: idx), axis: .vertical)
                        .font(.system(size: 14))
                        .foregroundStyle(FS.textPrimary)
                        .feishuFieldBackground(radius: 8)
                    Button {
                        removeListItem(keyPath, index: idx)
                    } label: {
                        Image(systemName: "minus.circle.fill")
                            .font(.system(size: 18))
                            .foregroundStyle(FS.textTertiary)
                    }
                    .buttonStyle(.plain)
                    .padding(.top, 8)
                }
            }
        }
    }

    private var annotationsCard: some View {
        SectionCard(
            "逐句批注",
            subtitle: "待处理 \(pendingAnnotationCount) 条 · 已忽略的批注不会高亮",
            icon: "highlighter"
        ) {
            HStack {
                Text("共 \(workingAnnotations.count) 条批注")
                    .font(.caption)
                    .foregroundStyle(FS.textSecondary)
                Spacer()
                Button {
                    editorTarget = .new
                } label: {
                    Label("添加批注", systemImage: "plus")
                }
                .buttonStyle(FeishuSecondaryButtonStyle(height: 32, fontSize: 13, cornerRadius: 8, horizontalPadding: 10))
            }
            if workingAnnotations.isEmpty {
                Text("暂无批注。可点击「添加批注」手动补充。")
                    .font(.footnote)
                    .foregroundStyle(FS.textSecondary)
            }
            ForEach(Array(workingAnnotations.indices), id: \.self) { idx in
                annotationCard(idx)
            }
        }
    }

    @ViewBuilder
    private func annotationCard(_ idx: Int) -> some View {
        if workingAnnotations.indices.contains(idx) {
            let a = workingAnnotations[idx]
            let color = severityColor(a.severity)
            let dimmed = a.status == "rejected"
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    Text(a.type)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(color)
                    Text("· \(severityLabel(a.severity))")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(color)
                    if a.source == "teacher" {
                        StatusChip(text: "教师", color: FS.teal)
                    }
                    Spacer()
                    StatusChip(
                        text: annotationStatusLabel(a.status),
                        color: a.status == "rejected" ? FS.gray : (a.status == "pending" ? FS.warning : FS.success)
                    )
                }
                if !a.quote.isEmpty {
                    Text("“\(a.quote)”")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(dimmed ? FS.textSecondary : FS.primary)
                        .padding(8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(color.opacity(dimmed ? 0.05 : 0.09), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                }
                if !a.problem.isEmpty {
                    labeledLine("问题", a.problem)
                }
                if !a.suggestion.isEmpty {
                    labeledLine("建议", a.suggestion)
                }
                if !a.revised.isEmpty {
                    labeledLine("修改示例", a.revised)
                }
                HStack(spacing: 8) {
                    if a.status == "pending" {
                        Button("采纳") { workingAnnotations[idx].status = "accepted" }
                            .buttonStyle(FeishuPrimaryButtonStyle(height: 30, fontSize: 12, cornerRadius: 8, horizontalPadding: 12))
                        Button("忽略") { workingAnnotations[idx].status = "rejected" }
                            .buttonStyle(FeishuSecondaryButtonStyle(height: 30, fontSize: 12, cornerRadius: 8, horizontalPadding: 12))
                    } else if a.status == "rejected" {
                        Button("恢复待定") { workingAnnotations[idx].status = "pending" }
                            .buttonStyle(FeishuSecondaryButtonStyle(height: 30, fontSize: 12, cornerRadius: 8, horizontalPadding: 12))
                    } else {
                        Button("设为忽略") { workingAnnotations[idx].status = "rejected" }
                            .buttonStyle(FeishuSecondaryButtonStyle(height: 30, fontSize: 12, cornerRadius: 8, horizontalPadding: 12))
                    }
                    Button("编辑") { editorTarget = .edit(idx) }
                        .buttonStyle(FeishuSecondaryButtonStyle(height: 30, fontSize: 12, cornerRadius: 8, horizontalPadding: 12))
                    Spacer(minLength: 0)
                    Button(role: .destructive) {
                        workingAnnotations.remove(at: idx)
                    } label: {
                        Image(systemName: "trash")
                            .font(.system(size: 12, weight: .semibold))
                    }
                    .buttonStyle(FeishuDangerButtonStyle(height: 30, fontSize: 12, cornerRadius: 8, horizontalPadding: 10))
                    .accessibilityLabel("删除批注")
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(FS.cardAlt, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
            .overlay(alignment: .leading) {
                RoundedRectangle(cornerRadius: 1.5)
                    .fill(dimmed ? FS.gray : color)
                    .frame(width: 3, height: 28)
            }
            .opacity(dimmed ? 0.62 : 1.0)
        }
    }

    private func labeledLine(_ label: String, _ value: String) -> some View {
        HStack(alignment: .top, spacing: 6) {
            Text(label)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(FS.textSecondary)
                .frame(width: 52, alignment: .leading)
            Text(value)
                .font(.system(size: 13))
                .foregroundStyle(FS.textPrimary)
                .lineSpacing(2)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    // MARK: - Bindings

    private func scoreBinding(for key: String) -> Binding<Double> {
        Binding(get: {
            workingContent?.scores[key]?.score ?? 0
        }, set: { newValue in
            guard var content = workingContent, var item = content.scores[key] else { return }
            item.score = max(0, min(item.max, (newValue * 2).rounded() / 2))
            content.scores[key] = item
            content.totalScore = ((content.scores.values.reduce(0) { $0 + $1.score }) * 10).rounded() / 10
            workingContent = content
        })
    }

    private func commentBinding(for key: String) -> Binding<String> {
        Binding(get: {
            workingContent?.scores[key]?.comment ?? ""
        }, set: { newValue in
            guard var content = workingContent, var item = content.scores[key] else { return }
            item.comment = newValue
            content.scores[key] = item
            workingContent = content
        })
    }

    private var summaryBinding: Binding<String> {
        Binding(get: { workingContent?.summary ?? "" }, set: { workingContent?.summary = $0 })
    }

    private var nextStepsBinding: Binding<String> {
        Binding(get: { workingContent?.nextSteps ?? "" }, set: { workingContent?.nextSteps = $0 })
    }

    private func listBinding(_ keyPath: WritableKeyPath<ResultContent, [String]>, index: Int) -> Binding<String> {
        Binding(get: {
            guard let content = workingContent, content[keyPath: keyPath].indices.contains(index) else { return "" }
            return content[keyPath: keyPath][index]
        }, set: { newValue in
            guard var content = workingContent, content[keyPath: keyPath].indices.contains(index) else { return }
            content[keyPath: keyPath][index] = newValue
            workingContent = content
        })
    }

    private func addListItem(_ keyPath: WritableKeyPath<ResultContent, [String]>) {
        guard var content = workingContent else { return }
        content[keyPath: keyPath].append("")
        workingContent = content
    }

    private func removeListItem(_ keyPath: WritableKeyPath<ResultContent, [String]>, index: Int) {
        guard var content = workingContent, content[keyPath: keyPath].indices.contains(index) else { return }
        content[keyPath: keyPath].remove(at: index)
        workingContent = content
    }

    // MARK: - Bottom bar & overlays

    @ViewBuilder
    private var bottomBar: some View {
        if hSize == .compact {
            VStack(spacing: 8) {
                if let errorMessage {
                    HStack(spacing: 6) {
                        Image(systemName: "exclamationmark.circle.fill")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(FS.danger)
                        Text(errorMessage)
                            .font(.caption)
                            .foregroundStyle(FS.danger)
                            .lineLimit(2)
                        Spacer(minLength: 0)
                    }
                }
                HStack(spacing: 8) {
                    if let content = workingContent {
                        VStack(alignment: .leading, spacing: 0) {
                            Text("总分")
                                .font(.system(size: 10, weight: .medium))
                                .foregroundStyle(FS.textSecondary)
                            Text("\(fmtScore(content.totalScore)) / \(fmtScore(totalMax))")
                                .font(.system(size: 16, weight: .bold).monospacedDigit())
                                .foregroundStyle(FS.primary)
                                .lineLimit(1)
                                .minimumScaleFactor(0.75)
                        }
                    }
                    Spacer(minLength: 4)
                    Button {
                        runCorrection()
                    } label: {
                        Label(result == nil ? "AI 批改" : "重新批改", systemImage: "sparkles")
                    }
                    .buttonStyle(FeishuSecondaryButtonStyle(height: 40, fontSize: 13, cornerRadius: 10, horizontalPadding: 12))
                    .disabled(busyMessage != nil || loading || serverCorrecting)

                    Button {
                        confirmReview()
                    } label: {
                        Label(result?.isReviewed == true ? "更新复核" : "确认复核", systemImage: "checkmark.seal.fill")
                    }
                    .buttonStyle(FeishuPrimaryButtonStyle(height: 40, fontSize: 13, cornerRadius: 10, horizontalPadding: 12))
                    .disabled(workingContent == nil || busyMessage != nil || loading || serverCorrecting)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(FS.card)
            .overlay(alignment: .top) {
                Rectangle().fill(FS.separator).frame(height: 0.5)
            }
        } else {
            HStack(spacing: 12) {
                if let errorMessage, workingContent != nil {
                    Image(systemName: "exclamationmark.circle.fill")
                        .foregroundStyle(FS.danger)
                    Text(errorMessage)
                        .font(.footnote)
                        .foregroundStyle(FS.danger)
                        .lineLimit(2)
                }
                Spacer(minLength: 8)
                if let content = workingContent {
                    Text("总分 \(fmtScore(content.totalScore)) / \(fmtScore(totalMax))")
                        .font(.system(size: 16, weight: .bold).monospacedDigit())
                        .foregroundStyle(FS.primary)
                }
                Button {
                    runCorrection()
                } label: {
                    Label(result == nil ? "AI 批改" : "重新批改", systemImage: "sparkles")
                }
                .buttonStyle(FeishuSecondaryButtonStyle(height: 42, fontSize: 14))
                .disabled(busyMessage != nil || loading || serverCorrecting)

                Button {
                    confirmReview()
                } label: {
                    Label(result?.isReviewed == true ? "更新复核" : "确认复核", systemImage: "checkmark.seal.fill")
                }
                .buttonStyle(FeishuPrimaryButtonStyle(height: 42, fontSize: 14))
                .disabled(workingContent == nil || busyMessage != nil || loading || serverCorrecting)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(FS.card)
            .overlay(alignment: .top) {
                Rectangle().fill(FS.separator).frame(height: 0.5)
            }
        }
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

    private func editorSheet(_ target: AnnotationEditorTarget) -> some View {
        switch target {
        case .new:
            return AnnotationEditorSheet(
                initial: Annotation(source: "teacher", status: "accepted"),
                isNew: true
            ) { edited in
                workingAnnotations.append(edited)
            }
        case .edit(let idx):
            let initial = workingAnnotations.indices.contains(idx) ? workingAnnotations[idx] : Annotation()
            return AnnotationEditorSheet(initial: initial, isNew: false) { edited in
                guard workingAnnotations.indices.contains(idx) else { return }
                var updated = edited
                updated.source = workingAnnotations[idx].source
                updated.status = workingAnnotations[idx].status == "pending" ? "edited" : workingAnnotations[idx].status
                workingAnnotations[idx] = updated
            }
        }
    }

    // MARK: - Actions

    private func apply(result res: CorrectionResult) {
        result = res
        workingContent = res.currentContent
        workingAnnotations = res.annotations
    }

    private var serverStamp: String {
        "\(submission.status)|\(submission.updatedAt)"
    }

    private func refreshSubmissionStamp() async {
        if let fresh = try? await app.api.getSubmission(submissionId: submissionId) {
            submission = fresh
            app.offline.saveResultStamp(submissionId: submissionId, "\(fresh.status)|\(fresh.updatedAt)")
        } else {
            app.offline.saveResultStamp(submissionId: submissionId, serverStamp)
        }
    }

    private func loadInitial() async {
        if isLocal {
            loading = true
            defer { loading = false }
            if let saved = app.offline.localResult(submissionId: submissionId) {
                apply(result: saved)
            }
            return
        }
        errorMessage = nil
        if submission.status == "correcting" {
            serverCorrecting = true
        }
        let cached = app.offline.cachedResult(submissionId: submissionId)
        if let cached {
            apply(result: cached)
            loading = false
            if app.offline.resultStamp(submissionId: submissionId) == serverStamp {
                return
            }
        } else {
            loading = true
        }
        do {
            let res = try await app.api.getResult(submissionId: submissionId)
            app.offline.cacheResult(submissionId: submissionId, res)
            app.offline.saveResultStamp(submissionId: submissionId, serverStamp)
            apply(result: res)
        } catch let e as APIError where e.statusCode == 404 {
            result = nil
            workingContent = nil
            workingAnnotations = []
            app.offline.clearCachedResult(submissionId: submissionId)
        } catch {
            if result == nil {
                errorMessage = error.localizedDescription
            }
        }
        loading = false
    }

    @MainActor
    private func loadImages() async {
        if isLocal {
            imageError = nil
            var images: [UIImage] = []
            let count = submission.imageKeys.count
            for idx in 0..<count {
                if let data = app.offline.cachedServerImage(submissionId: submissionId, index: idx),
                   let img = UIImage(data: data) {
                    images.append(img)
                }
            }
            if images.isEmpty, let data = app.offline.localImage(submissionId: submissionId), let img = UIImage(data: data) {
                images = [img]
            }
            originalImages = images
            imagesVersion += 1
            return
        }
        let count = submission.imageKeys.count
        guard count > 0 else {
            originalImages = []
            imagesVersion += 1
            return
        }
        imageError = nil
        var images: [UIImage?] = Array(repeating: nil, count: count)
        var missing: [Int] = []
        for idx in 0..<count {
            if let data = app.offline.cachedServerImage(submissionId: submissionId, index: idx),
               let img = UIImage(data: data) {
                images[idx] = img
            } else {
                missing.append(idx)
            }
        }
        if missing.isEmpty {
            originalImages = images.compactMap { $0 }
            imagesVersion += 1
            return
        }
        loadingImages = true
        defer { loadingImages = false }
        for idx in missing {
            if let data = try? await app.api.fetchSubmissionImage(submissionId: submissionId, index: idx),
               let img = UIImage(data: data) {
                app.offline.cacheServerImage(submissionId: submissionId, index: idx, data: data)
                images[idx] = img
            }
        }
        originalImages = images.compactMap { $0 }
        imagesVersion += 1
        let failed = images.indices.filter { images[$0] == nil }.count
        if failed > 0 {
            imageError = "有 \(failed) 张原图加载失败，请检查网络后重新进入。"
        }
    }

    @MainActor
    private func regenerateComposites() async {
        let images = originalImages
        let annotations = workingAnnotations
        guard !images.isEmpty else {
            compositeImages = []
            return
        }
        let key = compositeKey
        if let cached = app.offline.cachedComposite(submissionId: submissionId, key: key) {
            let decoded = cached.compactMap { UIImage(data: $0) }
            if decoded.count == images.count {
                compositeImages = decoded
                return
            }
        }
        compositeBusy = true
        defer { compositeBusy = false }
        let rendered = await Task.detached(priority: .userInitiated) { () -> [UIImage] in
            images.map { EssayCompositeRenderer.render(image: $0, annotations: annotations) }
        }.value
        guard !Task.isCancelled else { return }
        compositeImages = rendered
        let payload = rendered.compactMap { $0.jpegData(compressionQuality: 0.9) }
        if payload.count == rendered.count {
            app.offline.cacheComposite(submissionId: submissionId, key: key, images: payload)
        }
    }

    private func runCorrection() {
        guard !serverCorrecting else { return }
        let text = essayText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else {
            errorMessage = "作文还没有文本内容，请先录入文本或完成 OCR"
            return
        }
        if isLocal && !app.allowsDirectLLM {
            errorMessage = "当前为「仅服务端」连接模式：服务器不可达时仅支持录入与暂存草稿，请联网后批改，或在「设置 → 连接模式」切换为自动 / 仅直连。"
            return
        }
        errorMessage = nil
        noticeMessage = nil
        if isLocal {
            Task {
                busyMessage = "AI 正在批改…"
                defer { busyMessage = nil }
                do {
                    try await runDirect(text: text)
                    if hSize == .compact { compactPane = 1 }
                } catch {
                    errorMessage = error.localizedDescription
                }
            }
            return
        }
        Task {
            do {
                let job = try await app.api.startCorrection(submissionId: submissionId)
                serverJobId = job.id
                submission.status = "correcting"
                app.offline.updateSubmission(taskId: taskId, submissionId: submissionId) { $0.status = "correcting" }
                serverCorrecting = true
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    private func pollServerCorrection() async {
        var attempts = 0
        while serverCorrecting && !Task.isCancelled {
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            if Task.isCancelled || !serverCorrecting { return }
            if let jobId = serverJobId {
                do {
                    let job = try await app.api.getJob(jobId: jobId)
                    if job.status == "succeeded" {
                        await finishServerCorrection()
                        return
                    } else if job.status == "failed" {
                        serverCorrecting = false
                        serverJobId = nil
                        if let fresh = try? await app.api.getSubmission(submissionId: submissionId) {
                            submission = fresh
                        }
                        errorMessage = "批改失败：\(job.error ?? "未知错误")"
                        return
                    }
                } catch {
                    // Transient network issue: keep polling while the page stays open.
                }
            } else {
                if let fresh = try? await app.api.getSubmission(submissionId: submissionId) {
                    submission = fresh
                    if fresh.status != "correcting" {
                        if fresh.status == "corrected" || fresh.status == "reviewed" {
                            await finishServerCorrection()
                        } else {
                            serverCorrecting = false
                            errorMessage = "批改未完成，请重新点击「AI 批改」"
                        }
                        return
                    }
                }
            }
            attempts += 1
            if attempts >= 400 {
                serverCorrecting = false
                serverJobId = nil
                errorMessage = "服务器仍在批改，可稍后重新进入本页查看结果"
                return
            }
        }
    }

    private func finishServerCorrection() async {
        do {
            let res = try await app.api.getResult(submissionId: submissionId)
            app.offline.cacheResult(submissionId: submissionId, res)
            apply(result: res)
            await refreshSubmissionStamp()
            serverCorrecting = false
            serverJobId = nil
            if hSize == .compact { compactPane = 1 }
        } catch {
            serverCorrecting = false
            serverJobId = nil
            errorMessage = error.localizedDescription
        }
    }

    private func runDirect(text: String) async throws {
        let cfg = app.llmConfig
        guard cfg.isConfigured else { throw DirectLLMError.notConfigured }
        let client = DirectLLMClient(config: cfg)
        let outcome = try await client.correct(
            text: text,
            title: taskTitle,
            grade: taskGrade,
            genre: taskGenre,
            wordLimit: wordLimit,
            dimensions: dims
        )
        let existing = app.offline.localResult(submissionId: submissionId)
        let res = CorrectionResult(
            id: submissionId,
            submissionId: submissionId,
            version: (existing?.version ?? 0) + 1,
            aiResult: outcome.content,
            teacherResult: nil,
            model: outcome.model,
            promptVersion: DirectLLMClient.promptVersion,
            finalScore: nil,
            reviewedBy: nil,
            reviewedAt: nil,
            annotations: outcome.annotations
        )
        app.offline.saveLocalResult(res)
        app.offline.updateSubmission(taskId: taskId, submissionId: submissionId, markDirty: true) { $0.status = "corrected" }
        submission.status = "corrected"
        apply(result: res)
        if outcome.degraded {
            noticeMessage = "模型多次未返回合法 JSON，已按降级策略生成「仅评分 + 总评」（无逐句批注）；可点击「重新批改」重试，或更换支持 JSON 输出的模型。"
        }
    }

    private func confirmReview() {
        guard let content = workingContent, let current = result else {
            errorMessage = "请先完成 AI 批改，再确认复核"
            return
        }
        var normalized = workingAnnotations
        for i in normalized.indices where normalized[i].status == "pending" {
            normalized[i].status = "accepted"
        }
        Task {
            busyMessage = "正在提交复核…"
            errorMessage = nil
            defer { busyMessage = nil }
            do {
                if isLocal {
                    var updated = current
                    updated.teacherResult = content
                    updated.finalScore = content.totalScore
                    updated.reviewedBy = 0
                    updated.reviewedAt = OfflineStore.timestamp()
                    updated.annotations = normalized
                    app.offline.saveLocalResult(updated)
                    app.offline.updateSubmission(taskId: taskId, submissionId: submissionId, markDirty: true) { $0.status = "reviewed" }
                    submission.status = "reviewed"
                    apply(result: updated)
                } else {
                    let payload = ReviewPayload(
                        annotations: normalized,
                        scores: content.scores,
                        summary: content.summary,
                        strengths: content.strengths,
                        improvements: content.improvements,
                        nextSteps: content.nextSteps
                    )
                    let saved = try await app.api.review(submissionId: submissionId, payload: payload)
                    app.offline.cacheResult(submissionId: submissionId, saved)
                    submission.status = "reviewed"
                    apply(result: saved)
                    await refreshSubmissionStamp()
                }
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    private func exportPDF() {
        guard let content = workingContent, let current = result else {
            errorMessage = "请先完成 AI 批改，再导出报告"
            return
        }
        Task {
            busyMessage = "正在生成 PDF…"
            errorMessage = nil
            defer { busyMessage = nil }
            do {
                let safeStudent = submission.studentName.isEmpty ? "学生" : submission.studentName
                let safeTitle = taskTitle
                    .replacingOccurrences(of: "/", with: "_")
                    .replacingOccurrences(of: ":", with: "_")
                let filename = "\(safeStudent)-\(safeTitle)-批改报告.pdf"
                let data: Data
                if isLocal {
                    data = LocalPDF.render(makeReportData(content: content, result: current))
                } else {
                    let info = try await app.api.createExport(exportType: "pdf", submissionId: submissionId, taskId: nil)
                    data = try await app.api.downloadExport(downloadUrl: info.downloadUrl)
                }
                let url = FileManager.default.temporaryDirectory.appendingPathComponent(filename)
                try data.write(to: url, options: .atomic)
                shareItem = ShareItem(url: url)
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    private func makeReportData(content: ResultContent, result current: CorrectionResult) -> LocalPDF.ReportData {
        let orderedKeys = orderedDims.map { $0.key }.filter { content.scores[$0] != nil }
        let extras = content.scores.keys.filter { k in !orderedKeys.contains(k) }.sorted()
        let lines: [LocalPDF.ReportData.ScoreLine] = (orderedKeys + extras).compactMap { key in
            guard let item = content.scores[key] else { return nil }
            let name = dims.first(where: { $0.key == key })?.name ?? key
            return LocalPDF.ReportData.ScoreLine(name: name, score: item.score, max: item.max, comment: item.comment)
        }
        let tScore = ((content.scores.values.reduce(0) { $0 + $1.score }) * 10).rounded() / 10
        let tMax = ((content.scores.values.reduce(0) { $0 + $1.max }) * 10).rounded() / 10
        return LocalPDF.ReportData(
            taskTitle: taskTitle,
            grade: taskGrade,
            genre: taskGenre,
            studentName: submission.studentName,
            studentNo: submission.studentNo,
            statusLabel: current.isReviewed ? "已复核" : "AI 初评（待复核）",
            model: current.model,
            scores: lines,
            totalScore: tScore,
            totalMax: tMax,
            summary: content.summary,
            strengths: content.strengths,
            improvements: content.improvements,
            nextSteps: content.nextSteps,
            annotations: workingAnnotations,
            essayText: essayText
        )
    }
}

private struct ImagePreviewSheet: View {
    @Environment(\.dismiss) private var dismiss
    let item: ImagePreview
    @State private var scale: CGFloat = 1
    @State private var lastScale: CGFloat = 1

    var body: some View {
        NavigationStack {
            ScrollView([.horizontal, .vertical]) {
                Image(uiImage: item.image)
                    .resizable()
                    .scaledToFit()
                    .scaleEffect(scale)
                    .frame(maxWidth: .infinity)
                    .gesture(
                        MagnifyGesture()
                            .onChanged { value in
                                scale = min(5, max(1, lastScale * value.magnification))
                            }
                            .onEnded { _ in
                                lastScale = scale
                            }
                    )
            }
            .background(Color.black)
            .navigationTitle(item.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("关闭") { dismiss() }
                }
            }
            .toolbarBackground(.visible, for: .navigationBar)
        }
    }
}

struct AnnotationEditorSheet: View {
    @Environment(\.dismiss) private var dismiss

    private let original: Annotation
    private let isNew: Bool
    private let onSave: (Annotation) -> Void

    @State private var type: String
    @State private var severity: String
    @State private var quote: String
    @State private var problem: String
    @State private var suggestion: String
    @State private var revised: String

    init(initial: Annotation, isNew: Bool, onSave: @escaping (Annotation) -> Void) {
        self.original = initial
        self.isNew = isNew
        self.onSave = onSave
        _type = State(initialValue: initial.type)
        _severity = State(initialValue: initial.severity)
        _quote = State(initialValue: initial.quote)
        _problem = State(initialValue: initial.problem)
        _suggestion = State(initialValue: initial.suggestion)
        _revised = State(initialValue: initial.revised)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("类型与严重程度") {
                    Picker("类型", selection: $type) {
                        ForEach(DirectLLMClient.annotationTypes, id: \.self) { t in
                            Text(t).tag(t)
                        }
                    }
                    Picker("严重程度", selection: $severity) {
                        Text("错误").tag("error")
                        Text("提醒").tag("warning")
                        Text("建议").tag("suggestion")
                    }
                    .pickerStyle(.segmented)
                }
                Section {
                    TextField("原文片段（用于在左侧原文中高亮定位）", text: $quote, axis: .vertical)
                        .lineLimit(2...4)
                } header: {
                    Text("原文引用")
                } footer: {
                    Text("引用需能在原文中找到；找不到时不高亮。")
                }
                Section("问题说明") {
                    TextField("一句话说明问题", text: $problem, axis: .vertical)
                        .lineLimit(2...5)
                }
                Section("修改建议") {
                    TextField("具体可操作的修改建议", text: $suggestion, axis: .vertical)
                        .lineLimit(2...5)
                }
                Section("修改示例（可选）") {
                    TextField("修改后的句子示例", text: $revised, axis: .vertical)
                        .lineLimit(2...4)
                }
            }
            .feishuFormStyle()
            .environment(\.defaultMinListRowHeight, 44)
            .navigationTitle(isNew ? "添加批注" : "编辑批注")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                        .foregroundStyle(FS.textSecondary)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        let edited = Annotation(
                            id: original.id,
                            sentenceId: original.sentenceId,
                            quote: quote.trimmingCharacters(in: .whitespacesAndNewlines),
                            type: type,
                            severity: severity,
                            problem: problem.trimmingCharacters(in: .whitespacesAndNewlines),
                            suggestion: suggestion.trimmingCharacters(in: .whitespacesAndNewlines),
                            revised: revised.trimmingCharacters(in: .whitespacesAndNewlines),
                            source: original.source,
                            status: original.status,
                            localId: original.localId
                        )
                        onSave(edited)
                        dismiss()
                    }
                    .disabled(
                        problem.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
                        suggestion.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    )
                }
            }
        }
    }
}
