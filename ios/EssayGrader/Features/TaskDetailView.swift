import SwiftUI
import PhotosUI
import UIKit

private struct StudentSubmissionGroup: Identifiable {
    let studentKey: String
    let studentId: Int
    let studentName: String
    let studentNo: String
    let latest: Submission?
    let older: [Submission]
    var id: String { studentKey }

    var displayName: String {
        let name = latest?.studentName ?? studentName
        if !name.isEmpty { return name }
        let no = latest?.studentNo ?? studentNo
        return no.isEmpty ? "未命名" : no
    }

    var hasSubmission: Bool { latest != nil }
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
    @State private var shareItem: ShareItem?
    @State private var historyGroup: StudentSubmissionGroup?
    @State private var pendingDeleteSubmission: Submission?
    @State private var showDeleteTaskConfirm = false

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
        let sorted = submissions.sorted { $0.id > $1.id }
        var uniqueNames: [String: Int] = [:]
        var nameCounts: [String: Int] = [:]
        for s in students where !s.name.isEmpty {
            nameCounts[s.name, default: 0] += 1
            uniqueNames[s.name] = s.id
        }
        var allByKey: [String: [Submission]] = [:]
        for sub in sorted {
            let key: String
            if sub.studentId > 0 {
                key = "id-\(sub.studentId)"
            } else if let sid = uniqueNames[sub.studentName], nameCounts[sub.studentName] == 1 {
                key = "id-\(sid)"
            } else {
                key = "name-\(sub.studentName)"
            }
            allByKey[key, default: []].append(sub)
        }
        var groups: [StudentSubmissionGroup] = []
        var seen = Set<String>()
        for s in students {
            let key = "id-\(s.id)"
            seen.insert(key)
            let list = allByKey[key] ?? []
            groups.append(StudentSubmissionGroup(
                studentKey: key,
                studentId: s.id,
                studentName: s.name,
                studentNo: s.studentNo,
                latest: list.first,
                older: list.isEmpty ? [] : Array(list.dropFirst())
            ))
        }
        let extraKeys = allByKey.keys.filter { !seen.contains($0) }.sorted()
        for key in extraKeys {
            guard let list = allByKey[key], let latest = list.first else { continue }
            groups.append(StudentSubmissionGroup(
                studentKey: key,
                studentId: latest.studentId,
                studentName: latest.studentName,
                studentNo: latest.studentNo,
                latest: latest,
                older: Array(list.dropFirst())
            ))
        }
        return groups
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
        .navigationTitle(task.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button {
                    exportCSV()
                } label: {
                    Label("导出成绩 CSV", systemImage: "tablecells")
                }
                Button {
                    Task { await reload() }
                } label: {
                    Label("刷新", systemImage: "arrow.clockwise")
                }
                Button {
                    showAdd = true
                } label: {
                    Label("添加作文", systemImage: "plus")
                }
            }
        }
        .sheet(isPresented: $showAdd) {
            AddSubmissionSheet(task: task, students: students) {
                Task { await reload() }
            }
        }
        .sheet(item: $shareItem) { item in
            ActivityView(items: [item.url])
        }
        .sheet(item: $historyGroup) { group in
            StudentHistorySheet(group: group, task: task, rubricDims: rubricDims, local: !online) { sub in
                historyGroup = nil
                Task { await deleteSubmission(sub) }
            }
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
            Text("将删除该次提交的图片、批改结果与批注，且不可恢复。删除后该学生的上一篇提交会显示出来。")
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
                statTile(title: "提交", value: "\(submissions.count)", color: FS.primary, icon: "doc.text.fill")
                statTile(title: "待复核", value: "\(task.correctedCount)", color: FS.warning, icon: "clock.fill")
                statTile(title: "已复核", value: "\(task.reviewedCount)", color: FS.success, icon: "checkmark.seal.fill")
            }
        }
        .feishuCard()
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
            FeishuSectionHeader(title: "学生作文", subtitle: "点击文件夹进入最新提交的批改页", count: "\(studentGroups.count) 人")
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
                                if !group.older.isEmpty {
                                    Button {
                                        historyGroup = group
                                    } label: {
                                        Label("查看历史提交（\(group.older.count)）", systemImage: "clock.arrow.circlepath")
                                    }
                                }
                                Button(role: .destructive) {
                                    pendingDeleteSubmission = latest
                                } label: {
                                    Label("删除最新提交", systemImage: "trash")
                                }
                            }
                        } else {
                            StudentFolderCell(group: group)
                        }
                    }
                }
                Text("每个文件夹是一位学生，点击进入最新一次提交的批改页；灰色文件夹表示尚未提交；长按文件夹可查看历史提交或删除提交。")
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

    private func exportCSV() {
        Task {
            busyMessage = "正在生成 CSV…"
            errorMessage = nil
            defer { busyMessage = nil }
            let safeTitle = task.title.replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: ":", with: "_")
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
            ZStack(alignment: .topTrailing) {
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(group.hasSubmission ? folderColor.opacity(0.12) : FS.fill)
                    .frame(width: 44, height: 44)
                    .overlay(
                        Image(systemName: group.hasSubmission ? "folder.fill" : "folder")
                            .font(.system(size: 20, weight: .semibold))
                            .foregroundStyle(group.hasSubmission ? folderColor : FS.gray)
                    )
                if !group.older.isEmpty {
                    Text("\(group.older.count + 1)")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(FS.primary, in: Capsule())
                        .offset(x: 6, y: -5)
                }
            }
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

private struct StudentHistorySheet: View {
    @Environment(\.dismiss) private var dismiss

    let group: StudentSubmissionGroup
    let task: EssayTask
    let rubricDims: [RubricDimension]
    let local: Bool
    let onDelete: (Submission) -> Void

    @State private var pendingDelete: Submission?

    private var displayName: String {
        let name = group.displayName
        return name.isEmpty || name == "未命名" ? "提交历史" : "\(name) · 提交历史"
    }

    var body: some View {
        NavigationStack {
            List {
                Section("最新提交") {
                    if let latest = group.latest {
                        NavigationLink {
                            ReviewWorkspaceView(submission: latest, task: task, rubricDimensions: rubricDims, local: local)
                        } label: {
                            HStack(alignment: .top, spacing: 8) {
                                Text("最新")
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(FS.primary)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(FS.primarySoft, in: Capsule())
                                SubmissionRow(sub: latest)
                            }
                        }
                    } else {
                        Text("未提交")
                            .foregroundStyle(FS.textSecondary)
                    }
                }
                .listRowBackground(FS.card)
                Section("历史提交（\(group.older.count)）") {
                    if group.older.isEmpty {
                        Text("没有历史提交")
                            .foregroundStyle(FS.textSecondary)
                    }
                    ForEach(group.older) { old in
                        NavigationLink {
                            ReviewWorkspaceView(submission: old, task: task, rubricDimensions: rubricDims, local: local)
                        } label: {
                            SubmissionRow(sub: old)
                        }
                        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                            Button(role: .destructive) {
                                pendingDelete = old
                            } label: {
                                Label("删除", systemImage: "trash")
                            }
                        }
                    }
                }
                .listRowBackground(FS.card)
            }
            .feishuFormStyle()
            .listSectionSpacing(14)
            .navigationTitle(displayName)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
            .confirmationDialog(
                "删除提交",
                isPresented: Binding(
                    get: { pendingDelete != nil },
                    set: { if !$0 { pendingDelete = nil } }
                ),
                presenting: pendingDelete
            ) { sub in
                Button("删除该历史提交", role: .destructive) {
                    onDelete(sub)
                    dismiss()
                }
                Button("取消", role: .cancel) {}
            } message: { sub in
                Text("将删除该次提交的图片、批改结果与批注，且不可恢复。")
            }
        }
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

struct AddSubmissionSheet: View {
    @EnvironmentObject var app: AppState
    @Environment(\.dismiss) private var dismiss

    let task: EssayTask
    let students: [Student]
    let onCreated: () -> Void

    @State private var mode: AddSubmissionMode = .single

    @State private var selectedStudentId: Int?
    @State private var text = ""
    @State private var pickerItem: PhotosPickerItem?
    @State private var imageData: Data?
    @State private var previewImage: UIImage?
    @State private var singleRecognizing = false
    @State private var singleOCRNote: String?
    @State private var lastLocalOCRText: String?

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
            .onChange(of: pickerItem) { _, newItem in
                guard let newItem else { return }
                Task { await loadSinglePhoto(newItem) }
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
        return imageData != nil ? "上传中…" : "保存中…"
    }

    @MainActor
    private func loadSinglePhoto(_ item: PhotosPickerItem) async {
        errorMsg = nil
        singleOCRNote = nil
        singleRecognizing = true
        defer { singleRecognizing = false }
        guard let data = try? await item.loadTransferable(type: Data.self), let img = UIImage(data: data) else {
            errorMsg = "读取照片失败，请重新选择。"
            return
        }
        let jpeg = img.resized(maxDimension: 1600).jpegData(compressionQuality: 0.8) ?? data
        imageData = jpeg
        previewImage = UIImage(data: jpeg)
        do {
            let recognized = try await LocalOCR.recognize(img).trimmingCharacters(in: .whitespacesAndNewlines)
            if recognized.isEmpty {
                errorMsg = "本地未识别到文字，请重拍清晰照片或直接手动输入。"
            } else {
                let current = text.trimmingCharacters(in: .whitespacesAndNewlines)
                if current.isEmpty || current == lastLocalOCRText {
                    text = recognized
                    lastLocalOCRText = recognized
                    singleOCRNote = "已在本机识别出文字并填入上方文本框（不消耗 token），可自行修改。"
                } else {
                    singleOCRNote = "已在本机识别出文字；表单里已有你手动填写的内容，未覆盖。"
                }
            }
        } catch {
            errorMsg = "本地识别失败：\(error.localizedDescription)"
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
            Text("可以直接录入电子文本；如果是手写作文，可选择下方照片，由手机本地离线识别文字，不消耗大模型 token。多张照片请切换到「批量拍照」。")
        }
        Section("手写拍照（可选）") {
            PhotosPicker(selection: $pickerItem, matching: .images) {
                Label(imageData == nil ? "选择手写作文照片" : "重新选择照片", systemImage: "photo.on.rectangle")
            }
            .disabled(busy || singleRecognizing)
            if let previewImage {
                Image(uiImage: previewImage)
                    .resizable()
                    .scaledToFit()
                    .frame(maxHeight: 200)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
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
            if imageData != nil {
                Text("已选择照片：保存时只上传图片，文字已在手机本地识别（不消耗 token）。")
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
            Text("每张照片视为一篇（或一页）手写作文：在手机本地逐张识别文字与姓名（不消耗大模型 token），并按本班学生名单自动匹配。同一学生的多张照片会合并为一份多页作文；未匹配到学生的照片会列出原因，可切回「单篇录入」手动指定学生上传。")
        }

        if let batchResult {
            Section {
                Text("共 \(batchResult.total) 张：匹配 \(batchResult.matched) 张（新建 \(batchResult.created) 份作文），未匹配 \(batchResult.unmatched) 张")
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
                if item.status == "created" || item.status == "appended" {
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

    private func batchMatchedDetail(_ item: BatchSubmissionItem) -> String {
        var parts: [String] = []
        parts.append(item.status == "created" ? "已按姓名匹配并新建作文" : "已按姓名匹配，追加为同名学生作文的新一页")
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
        case "appended": return "已合并"
        case "unmatched": return "未匹配"
        default: return "失败"
        }
    }

    private func batchStatusColor(_ status: String) -> Color {
        switch status {
        case "created", "appended": return .green
        case "unmatched": return .orange
        default: return .red
        }
    }

    private func batchStatusIcon(_ status: String) -> String {
        switch status {
        case "created": return "checkmark.circle.fill"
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
                if result.created > 0 {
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
                status = "created"
                let newSub = app.offline.localCreateSubmission(
                    taskId: task.id, studentId: student.id,
                    studentName: student.name, studentNo: student.studentNo,
                    text: text, status: "ocr_done"
                )
                sub = app.offline.localAppendSubmissionImage(
                    taskId: task.id, submissionId: newSub.id, imageData: photo.data, appendedText: nil
                ) ?? newSub
                created += 1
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
        batchResult = BatchSubmissionResult(total: batchPhotos.count, matched: matched, created: created, unmatched: unmatched, items: items)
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
            errorMsg = imageData == nil ? "请填写作文文本或选择手写照片" : "照片还没有识别出文字，请手动填写或重新拍照"
            return
        }
        busy = true
        Task {
            defer { busy = false }
            do {
                if app.isOnline {
                    var sub = try await app.api.createSubmission(taskId: task.id, studentId: sid, text: trimmed)
                    if let data = imageData {
                        sub = try await app.api.uploadImage(submissionId: sub.id, filename: "essay-\(sub.id).jpg", data: data, mimeType: "image/jpeg")
                        let imageIdx = max(0, sub.imageKeys.count - 1)
                        app.offline.cacheServerImage(submissionId: sub.id, index: imageIdx, data: data)
                    }
                } else {
                    let student = students.first(where: { $0.id == sid })
                    let sub = app.offline.localCreateSubmission(
                        taskId: task.id, studentId: sid,
                        studentName: student?.name ?? "", studentNo: student?.studentNo ?? "",
                        text: trimmed
                    )
                    if let data = imageData {
                        _ = app.offline.localAppendSubmissionImage(taskId: task.id, submissionId: sub.id, imageData: data, appendedText: nil)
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
