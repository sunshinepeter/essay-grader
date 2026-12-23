import SwiftUI

struct TaskListView: View {
    @EnvironmentObject var app: AppState

    @State private var classes: [ClassInfo] = []
    @State private var selectedClassId: Int?
    @State private var tasks: [EssayTask] = []
    @State private var loading = false
    @State private var errorMessage: String?
    @State private var showClassManager = false
    @State private var showNewTask = false
    @State private var pendingDeleteTask: EssayTask?
    @State private var didAppear = false

    private var online: Bool { app.isOnline }

    private var selectedClass: ClassInfo? {
        classes.first { $0.id == selectedClassId }
    }

    var body: some View {
        NavigationStack {
            Group {
                onlineContent
            }
            .navigationTitle("作文任务")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button {
                        showClassManager = true
                    } label: {
                        Label("管理班级", systemImage: "person.2")
                    }
                    Button {
                        showNewTask = true
                    } label: {
                        Label("新建任务", systemImage: "plus")
                    }
                }
            }
            .sheet(isPresented: $showClassManager, onDismiss: {
                Task { await reload() }
            }) {
                ClassManagerView()
            }
            .sheet(isPresented: $showNewTask) {
                NewTaskSheet(classes: classes, defaultClassId: selectedClassId, online: online) {
                    Task { await reload() }
                }
            }
            .confirmationDialog(
                "删除任务",
                isPresented: Binding(
                    get: { pendingDeleteTask != nil },
                    set: { if !$0 { pendingDeleteTask = nil } }
                ),
                presenting: pendingDeleteTask
            ) { task in
                Button("删除「\(task.title)」", role: .destructive) {
                    Task { await deleteTask(task) }
                }
                Button("取消", role: .cancel) {}
            } message: { task in
                Text("将同时删除该任务下的所有学生提交、图片与批改结果，且不可恢复。")
            }
            .task { await reload() }
            .onAppear {
                if didAppear {
                    Task { await reload() }
                } else {
                    didAppear = true
                }
            }
        }
    }

    // MARK: - Unified content

    private var onlineContent: some View {
        ZStack {
            FS.bg.ignoresSafeArea()
            if classes.isEmpty && !loading {
                ScrollView {
                    VStack(spacing: 12) {
                        if let errorMessage {
                            ErrorBanner(message: errorMessage)
                        }
                        FeishuEmptyState(
                            icon: "person.3.fill",
                            title: "还没有班级",
                            message: "点击右上角「管理班级」创建班级并导入学生名单，然后就可以发布作文任务了。",
                            actionTitle: "管理班级"
                        ) {
                            showClassManager = true
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 24)
                }
            } else {
                ScrollView {
                    VStack(spacing: 12) {
                        classSelectorCard
                        if let errorMessage {
                            ErrorBanner(message: errorMessage)
                        }
                        if tasks.isEmpty && !loading {
                            emptyTasksCard
                        } else {
                            LazyVStack(spacing: 10) {
                                ForEach(tasks) { task in
                                    taskCard(task)
                                }
                            }
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 12)
                    .padding(.bottom, 28)
                }
                .refreshable { await reload() }
                .overlay {
                    if loading && tasks.isEmpty {
                        ProgressView()
                            .tint(FS.primary)
                    }
                }
            }
        }
    }

    private var classSelectorCard: some View {
        HStack(spacing: 12) {
            FeishuIconBadge(icon: "person.2.fill", color: FS.primary, size: 38)
            VStack(alignment: .leading, spacing: 2) {
                Text("当前班级")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(FS.textSecondary)
                Menu {
                    ForEach(classes) { c in
                        Button {
                            selectedClassId = c.id
                            Task { await loadTasks() }
                        } label: {
                            if c.id == selectedClassId {
                                Label("\(c.name)（\(c.grade)）", systemImage: "checkmark")
                            } else {
                                Text("\(c.name)（\(c.grade)）")
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 5) {
                        Text(selectedClass?.name ?? "选择班级")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(FS.textPrimary)
                            .lineLimit(1)
                        if let grade = selectedClass?.grade, !grade.isEmpty {
                            Text(grade)
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(FS.textSecondary)
                                .lineLimit(1)
                        }
                        Image(systemName: "chevron.down")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(FS.textTertiary)
                    }
                }
            }
            Spacer(minLength: 4)
            Text("\(tasks.count) 个任务")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(FS.primary)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(FS.primarySoft, in: Capsule())
        }
        .feishuCard(padding: 14)
    }

    private var emptyTasksCard: some View {
        VStack(spacing: 10) {
            FeishuIconBadge(icon: "doc.badge.plus", color: FS.primary, size: 48)
            Text("该班级还没有作文任务")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(FS.textPrimary)
            Text("点击右上角「+」发布第一个作文任务。")
                .font(.footnote)
                .foregroundStyle(FS.textSecondary)
            Button("新建任务") { showNewTask = true }
                .buttonStyle(FeishuPrimaryButtonStyle(height: 38, fontSize: 14))
                .padding(.top, 4)
        }
        .padding(24)
        .frame(maxWidth: .infinity)
        .feishuCard()
    }

    private func taskCard(_ task: EssayTask) -> some View {
        HStack(alignment: .center, spacing: 8) {
            NavigationLink {
                TaskDetailView(task: task) {
                    Task { await reload() }
                }
            } label: {
                HStack(spacing: 12) {
                    FeishuIconBadge(icon: "doc.text.fill", color: FS.primary, size: 42)
                    VStack(alignment: .leading, spacing: 8) {
                        Text(task.title)
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(FS.textPrimary)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                        HStack(spacing: 6) {
                            StatusChip(text: task.grade, color: FS.primary)
                            StatusChip(text: task.genre, color: FS.purple)
                            if let wl = task.wordLimit, wl > 0 {
                                StatusChip(text: "约 \(wl) 字", color: FS.textSecondary)
                            }
                        }
                        HStack(spacing: 8) {
                            FeishuProgressBar(
                                value: Double(task.reviewedCount),
                                maxValue: Double(max(1, task.submissionCount)),
                                color: FS.primary,
                                height: 6
                            )
                            .frame(width: 64)
                            Text("已复核 \(task.reviewedCount)/\(task.submissionCount)")
                                .font(.system(size: 12, weight: .medium).monospacedDigit())
                                .foregroundStyle(FS.textSecondary)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .contextMenu {
                Button(role: .destructive) {
                    pendingDeleteTask = task
                } label: {
                    Label("删除任务", systemImage: "trash")
                }
            }
            Menu {
                Button(role: .destructive) {
                    pendingDeleteTask = task
                } label: {
                    Label("删除任务", systemImage: "trash")
                }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(FS.textTertiary)
                    .frame(width: 28, height: 28)
                    .background(FS.fill, in: Circle())
            }
        }
        .padding(14)
        .feishuCard(padding: 0)
    }

    // MARK: - Data

    private func reload() async {
        if !online && app.connectionMode != .directOnly {
            await app.refreshConnectivity()
        }
        if online {
            await app.syncIfNeeded()
            await loadOnline()
        } else {
            loadLocal()
        }
    }

    private func loadLocal() {
        loading = true
        defer { loading = false }
        errorMessage = nil
        let list = app.offline.cachedClasses()
        classes = list
        if selectedClassId == nil || !list.contains(where: { $0.id == selectedClassId }) {
            selectedClassId = list.first?.id
        }
        if let cid = selectedClassId {
            tasks = app.offline.cachedTasks(classId: cid)
        } else {
            tasks = []
        }
    }

    private func loadOnline() async {
        loading = true
        defer { loading = false }
        errorMessage = nil
        do {
            let list = try await app.api.listClasses()
            classes = list
            app.offline.cacheClasses(list)
            if selectedClassId == nil || !list.contains(where: { $0.id == selectedClassId }) {
                selectedClassId = list.first?.id
            }
            await loadTasks()
        } catch let e as APIError where e.statusCode == -1 {
            app.isOffline = true
            loadLocal()
        } catch {
            errorMessage = error.localizedDescription
            let cached = app.offline.cachedClasses()
            if classes.isEmpty && !cached.isEmpty {
                classes = cached
                if selectedClassId == nil { selectedClassId = cached.first?.id }
                tasks = selectedClassId.map { app.offline.cachedTasks(classId: $0) } ?? []
            }
        }
    }

    private func loadTasks() async {
        guard let cid = selectedClassId else {
            tasks = []
            return
        }
        do {
            let list = try await app.api.listTasks(classId: cid)
            tasks = list
            app.offline.cacheTasks(classId: cid, list)
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
            tasks = app.offline.cachedTasks(classId: cid)
        }
    }

    private func deleteTask(_ task: EssayTask) async {
        do {
            if online {
                try await app.api.deleteTask(taskId: task.id)
            } else {
                app.offline.localDeleteTask(taskId: task.id, classId: task.classId)
            }
            if selectedClassId == task.classId {
                await reload()
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func refreshClassCounts() async {
        if !online {
            classes = app.offline.cachedClasses()
            return
        }
        if let list = try? await app.api.listClasses() {
            classes = list
            app.offline.cacheClasses(list)
        }
    }
}

struct NewTaskSheet: View {
    @EnvironmentObject var app: AppState
    @Environment(\.dismiss) private var dismiss

    let classes: [ClassInfo]
    let defaultClassId: Int?
    let online: Bool
    let onCreated: () -> Void

    @State private var title = ""
    @State private var grade = "八年级"
    @State private var genre = "记叙文"
    @State private var wordLimitText = ""
    @State private var selectedClassId: Int?
    @State private var busy = false
    @State private var errorMsg: String?

    private let genres = ["记叙文", "说明文", "议论文", "写景", "状物", "日记", "读后感", "其他"]

    var body: some View {
        NavigationStack {
            Form {
                Section("所属班级") {
                    if classes.isEmpty {
                        Text("暂无班级，请先取消并在「管理班级」中创建。")
                            .foregroundStyle(FS.textSecondary)
                    } else {
                        Picker("班级", selection: $selectedClassId) {
                            ForEach(classes) { c in
                                Text("\(c.name)（\(c.grade)）").tag(Optional(c.id))
                            }
                        }
                        .onChange(of: selectedClassId) { _, newId in
                            if let c = classes.first(where: { $0.id == newId }), !c.grade.isEmpty {
                                grade = c.grade
                            }
                        }
                    }
                }
                .listRowBackground(FS.card)

                Section("作文任务") {
                    TextField("题目，例如《我的暑假》", text: $title)
                    TextField("年级", text: $grade)
                    Picker("体裁", selection: $genre) {
                        ForEach(genres, id: \.self) { g in
                            Text(g).tag(g)
                        }
                    }
                    TextField("字数要求（可选，如 600）", text: $wordLimitText)
                        .keyboardType(.numberPad)
                }
                .listRowBackground(FS.card)

                if let errorMsg {
                    Section {
                        ErrorBanner(message: errorMsg)
                    }
                    .listRowBackground(Color.clear)
                }
            }
            .feishuFormStyle()
            .environment(\.defaultMinListRowHeight, 44)
            .navigationTitle("新建作文任务")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                        .foregroundStyle(FS.textSecondary)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(busy ? "创建中…" : "创建") { save() }
                        .fontWeight(.semibold)
                        .disabled(busy || title.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .onAppear {
                if selectedClassId == nil {
                    selectedClassId = defaultClassId ?? classes.first?.id
                }
                if let c = classes.first(where: { $0.id == selectedClassId }), !c.grade.isEmpty {
                    grade = c.grade
                }
            }
        }
    }

    private func save() {
        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedTitle.isEmpty else {
            errorMsg = "请填写作文题目"
            return
        }
        let effectiveGrade = grade.trimmingCharacters(in: .whitespacesAndNewlines)
        let limit = Int(wordLimitText.trimmingCharacters(in: .whitespaces))
        busy = true
        errorMsg = nil
        Task {
            defer { busy = false }
            do {
                if online {
                    guard let cid = selectedClassId else {
                        errorMsg = "请选择班级"
                        return
                    }
                    _ = try await app.api.createTask(
                        classId: cid, title: trimmedTitle,
                        grade: effectiveGrade.isEmpty ? "八年级" : effectiveGrade,
                        genre: genre, wordLimit: limit
                    )
                } else {
                    guard let cid = selectedClassId else {
                        errorMsg = "请选择班级，或先在「管理班级」中创建班级"
                        return
                    }
                    _ = app.offline.localCreateTask(
                        classId: cid,
                        title: trimmedTitle,
                        grade: effectiveGrade.isEmpty ? "八年级" : effectiveGrade,
                        genre: genre, wordLimit: limit
                    )
                }
                onCreated()
                dismiss()
            } catch {
                errorMsg = error.localizedDescription
            }
        }
    }
}
