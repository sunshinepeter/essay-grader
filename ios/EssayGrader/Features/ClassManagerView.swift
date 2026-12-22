import SwiftUI
import UniformTypeIdentifiers

struct ClassManagerView: View {
    @EnvironmentObject var app: AppState
    @Environment(\.dismiss) private var dismiss
    @Environment(\.horizontalSizeClass) private var hSize

    @State private var classes: [ClassInfo] = []
    @State private var selectedClassId: Int?
    @State private var students: [Student] = []
    @State private var newStudentNo = ""
    @State private var newStudentName = ""
    @State private var errorMessage: String?
    @State private var importMessage: String?
    @State private var showImporter = false
    @State private var busy = false
    @State private var pendingDeleteStudent: Student?
    @State private var pendingDeleteClass: ClassInfo?

    var body: some View {
        NavigationStack {
            Group {
                if hSize == .compact {
                    compactContent
                } else {
                    regularContent
                }
            }
            .navigationTitle("班级与学生")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    NavigationLink {
                        CreateClassView { created in
                            Task { await loadClasses(select: created.id) }
                        }
                    } label: {
                        Label("新建班级", systemImage: "plus")
                    }
                    Menu {
                        if let cid = selectedClassId, let klass = classes.first(where: { $0.id == cid }) {
                            Button(role: .destructive) {
                                pendingDeleteClass = klass
                            } label: {
                                Label("删除「\(klass.name)」", systemImage: "trash")
                            }
                        } else {
                            Text("请先选择班级")
                        }
                    } label: {
                        Label("更多", systemImage: "ellipsis.circle")
                    }
                    Button("完成") { dismiss() }
                        .fontWeight(.semibold)
                }
            }
            .fileImporter(
                isPresented: $showImporter,
                allowedContentTypes: importContentTypes
            ) { result in
                handleImport(result)
            }
            .confirmationDialog(
                "删除学生",
                isPresented: Binding(
                    get: { pendingDeleteStudent != nil },
                    set: { if !$0 { pendingDeleteStudent = nil } }
                ),
                presenting: pendingDeleteStudent
            ) { student in
                Button("删除 \(student.name)", role: .destructive) {
                    Task { await deleteStudent(student) }
                }
                Button("取消", role: .cancel) {}
            } message: { student in
                Text("将同时删除「\(student.name)」在该班所有任务中的作文提交、图片与批改结果，且不可恢复。")
            }
            .confirmationDialog(
                "删除班级",
                isPresented: Binding(
                    get: { pendingDeleteClass != nil },
                    set: { if !$0 { pendingDeleteClass = nil } }
                ),
                presenting: pendingDeleteClass
            ) { klass in
                Button("删除「\(klass.name)」", role: .destructive) {
                    Task { await deleteClass(klass) }
                }
                Button("取消", role: .cancel) {}
            } message: { klass in
                Text("将同时删除「\(klass.name)」下的所有学生、作文任务、提交、图片与批改结果，且不可恢复。")
            }
            .overlay {
                if busy {
                    ZStack {
                        Color.black.opacity(0.2).ignoresSafeArea()
                        VStack(spacing: 10) {
                            ProgressView().tint(FS.primary)
                            Text("处理中…")
                                .font(.footnote)
                                .foregroundStyle(FS.textSecondary)
                        }
                        .padding(22)
                        .background(FS.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .shadow(color: .black.opacity(0.08), radius: 16, y: 6)
                    }
                }
            }
            .task { await loadClasses() }
        }
    }

    private var importContentTypes: [UTType] {
        var types: [UTType] = []
        for ext in ["xlsx", "xls"] {
            if let type = UTType(filenameExtension: ext) {
                types.append(type)
            }
        }
        types.append(contentsOf: [.spreadsheet, .commaSeparatedText, .plainText, .data])
        return types
    }

    // MARK: - Compact (iPhone) layout

    private var classGridColumns: [GridItem] {
        Array(repeating: GridItem(.flexible(), spacing: 10), count: 3)
    }

    private var compactContent: some View {
        ZStack {
            FS.bg.ignoresSafeArea()
            ScrollView {
                VStack(spacing: 14) {
                    if let errorMessage {
                        ErrorBanner(message: errorMessage)
                    }
                    classSectionCard
                    if let cid = selectedClassId, let klass = classes.first(where: { $0.id == cid }) {
                        studentSectionCard(klass: klass, cid: cid)
                    } else {
                        selectClassHintCard
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 12)
                .padding(.bottom, 28)
            }
        }
    }

    // MARK: - Regular (iPad) layout

    private var regularContent: some View {
        HStack(alignment: .top, spacing: 0) {
            classColumn
                .frame(width: 330)
            Rectangle()
                .fill(FS.separator)
                .frame(width: 0.5)
                .ignoresSafeArea()
            studentColumn
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(FS.bg.ignoresSafeArea())
    }

    private var classColumn: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text("班级")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(FS.textPrimary)
                Text("\(classes.count) 个")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(FS.primary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(FS.primarySoft, in: Capsule())
                Spacer()
            }
            .padding(.horizontal, 16)
            .padding(.top, 16)
            if let errorMessage {
                ErrorBanner(message: errorMessage)
                    .padding(.horizontal, 16)
            }
            ScrollView {
                if classes.isEmpty {
                    VStack(spacing: 10) {
                        FeishuIconBadge(icon: "person.3.fill", color: FS.primary, size: 44)
                        Text("还没有班级")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(FS.textPrimary)
                        Text("点击下方「新建班级」开始创建。")
                            .font(.footnote)
                            .foregroundStyle(FS.textSecondary)
                    }
                    .padding(.top, 40)
                    .frame(maxWidth: .infinity)
                } else {
                    LazyVGrid(columns: classGridColumns, spacing: 10) {
                        ForEach(classes) { c in
                            Button {
                                selectedClassId = c.id
                                Task { await loadStudents(c.id) }
                            } label: {
                                ClassFolderCell(klass: c, selected: selectedClassId == c.id, compact: true)
                            }
                            .buttonStyle(.plain)
                            .contextMenu {
                                Button(role: .destructive) {
                                    pendingDeleteClass = c
                                } label: {
                                    Label("删除班级", systemImage: "trash")
                                }
                            }
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                }
            }
            NavigationLink {
                CreateClassView { created in
                    Task { await loadClasses(select: created.id) }
                }
            } label: {
                Label("新建班级", systemImage: "plus")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(FeishuPrimaryButtonStyle(height: 42, fontSize: 14))
            .padding(16)
        }
        .background(FS.bg)
    }

    private var studentColumn: some View {
        ScrollView {
            VStack(spacing: 14) {
                if let cid = selectedClassId, let klass = classes.first(where: { $0.id == cid }) {
                    studentSectionCard(klass: klass, cid: cid)
                } else {
                    selectClassHintCard
                }
            }
            .padding(20)
        }
    }

    // MARK: - Shared cards

    private var classSectionCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            FeishuSectionHeader(title: "我的班级", subtitle: "点击文件夹查看学生，长按可删除班级", count: "\(classes.count) 个")
            if classes.isEmpty {
                HStack(spacing: 10) {
                    FeishuIconBadge(icon: "plus.circle.fill", color: FS.primary, size: 34)
                    Text("还没有班级，点击右上角「+」新建班级。")
                        .font(.footnote)
                        .foregroundStyle(FS.textSecondary)
                }
            } else {
                LazyVGrid(columns: classGridColumns, spacing: 10) {
                    ForEach(classes) { c in
                        Button {
                            selectedClassId = c.id
                            Task { await loadStudents(c.id) }
                        } label: {
                            ClassFolderCell(klass: c, selected: selectedClassId == c.id)
                        }
                        .buttonStyle(.plain)
                        .contextMenu {
                            Button(role: .destructive) {
                                pendingDeleteClass = c
                            } label: {
                                Label("删除班级", systemImage: "trash")
                            }
                        }
                    }
                }
            }
        }
        .feishuCard()
    }

    private func studentSectionCard(klass: ClassInfo, cid: Int) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(klass.name)
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(FS.textPrimary)
                            .lineLimit(1)
                        Text("\(students.count) 人")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(FS.primary)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(FS.primarySoft, in: Capsule())
                    }
                    if !klass.grade.isEmpty {
                        Text(klass.grade)
                            .font(.caption)
                            .foregroundStyle(FS.textSecondary)
                    }
                }
                Spacer(minLength: 4)
                Button {
                    showImporter = true
                } label: {
                    Label("导入花名册", systemImage: "square.and.arrow.down")
                }
                .buttonStyle(FeishuSecondaryButtonStyle(height: 34, fontSize: 13, horizontalPadding: 10))
            }

            if let importMessage {
                HStack(spacing: 6) {
                    Image(systemName: "checkmark.circle.fill")
                    Text(importMessage)
                        .font(.footnote)
                    Spacer(minLength: 0)
                }
                .foregroundStyle(FS.success)
                .padding(9)
                .background(FS.successSoft, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            }

            if students.isEmpty {
                VStack(spacing: 8) {
                    FeishuIconBadge(icon: "person.badge.plus", color: FS.primary, size: 40)
                    Text("还没有学生")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(FS.textPrimary)
                    Text("可在下方手动添加，或点击「导入花名册」导入 Excel .xlsx 与 CSV 名单。")
                        .font(.footnote)
                        .foregroundStyle(FS.textSecondary)
                        .multilineTextAlignment(.center)
                        .lineSpacing(2)
                }
                .padding(.vertical, 14)
                .frame(maxWidth: .infinity)
                .background(FS.cardAlt, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(students.enumerated()), id: \.element.id) { idx, s in
                        studentRow(s)
                        if idx < students.count - 1 {
                            FeishuDivider()
                                .padding(.leading, 44)
                        }
                    }
                }
            }

            FeishuDivider()

            HStack(spacing: 8) {
                TextField("学号", text: $newStudentNo)
                    .font(.system(size: 14))
                    .feishuFieldBackground(radius: 10)
                    .frame(width: 82)
                TextField("姓名", text: $newStudentName)
                    .font(.system(size: 14))
                    .feishuFieldBackground(radius: 10)
                Button {
                    Task { await addStudent(cid) }
                } label: {
                    Text("添加")
                }
                .buttonStyle(FeishuPrimaryButtonStyle(height: 40, fontSize: 14, horizontalPadding: 14))
                .disabled(newStudentName.trimmingCharacters(in: .whitespaces).isEmpty || busy)
            }
        }
        .feishuCard()
    }

    private func studentRow(_ s: Student) -> some View {
        HStack(spacing: 10) {
            ZStack {
                Circle()
                    .fill(FS.primarySoft)
                    .frame(width: 34, height: 34)
                Text(String(s.name.prefix(1)))
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(FS.primary)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(s.name)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(FS.textPrimary)
                Text(s.studentNo.isEmpty ? "未填学号" : "学号 \(s.studentNo)")
                    .font(.system(size: 11, weight: .medium).monospacedDigit())
                    .foregroundStyle(FS.textTertiary)
            }
            Spacer(minLength: 4)
            Button {
                pendingDeleteStudent = s
            } label: {
                Image(systemName: "trash")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(FS.danger)
                    .frame(width: 30, height: 30)
                    .background(FS.dangerSoft, in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("删除 \(s.name)")
        }
        .padding(.vertical, 7)
        .contextMenu {
            Button(role: .destructive) {
                pendingDeleteStudent = s
            } label: {
                Label("删除学生", systemImage: "trash")
            }
        }
    }

    private var selectClassHintCard: some View {
        VStack(spacing: 10) {
            FeishuIconBadge(icon: "person.3.fill", color: FS.primary, size: 46)
            Text("请选择一个班级")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(FS.textPrimary)
            Text("在上方点击班级文件夹查看学生，或点击右上角「+」新建班级。")
                .font(.footnote)
                .foregroundStyle(FS.textSecondary)
                .multilineTextAlignment(.center)
                .lineSpacing(2)
        }
        .padding(24)
        .frame(maxWidth: .infinity)
        .feishuCard()
    }

    private var localMode: Bool { app.usesLocalData }

    private func loadClasses(select targetId: Int? = nil) async {
        do {
            let list: [ClassInfo]
            if localMode {
                list = app.offline.cachedClasses()
            } else {
                list = try await app.api.listClasses()
                app.offline.cacheClasses(list)
            }
            classes = list
            errorMessage = nil
            if let targetId, list.contains(where: { $0.id == targetId }) {
                selectedClassId = targetId
            } else if selectedClassId == nil || !list.contains(where: { $0.id == selectedClassId }) {
                selectedClassId = list.first?.id
            }
            await loadStudents(selectedClassId)
        } catch {
            errorMessage = error.localizedDescription
            let cached = app.offline.cachedClasses()
            if classes.isEmpty && !cached.isEmpty {
                classes = cached
                selectedClassId = cached.first?.id
                await loadStudents(selectedClassId)
            }
        }
    }

    private func loadStudents(_ classId: Int?) async {
        guard let classId else {
            students = []
            return
        }
        if localMode {
            students = app.offline.cachedStudents(classId: classId)
            errorMessage = nil
            return
        }
        do {
            let list = try await app.api.listStudents(classId: classId)
            students = list
            app.offline.cacheStudents(classId: classId, list)
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
            students = app.offline.cachedStudents(classId: classId)
        }
    }

    private func addStudent(_ classId: Int) async {
        let name = newStudentName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        busy = true
        defer { busy = false }
        do {
            let no = newStudentNo.trimmingCharacters(in: .whitespacesAndNewlines)
            if localMode {
                _ = app.offline.localAddStudent(classId: classId, studentNo: no, name: name)
            } else {
                let created = try await app.api.addStudent(classId: classId, studentNo: no, name: name)
                app.offline.cacheStudentUpsert(classId: classId, student: created)
            }
            newStudentNo = ""
            newStudentName = ""
            await loadStudents(classId)
            await refreshClassCounts()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func deleteStudent(_ student: Student) async {
        busy = true
        defer { busy = false }
        do {
            if localMode {
                app.offline.localDeleteStudent(classId: student.classId, studentId: student.id)
            } else {
                try await app.api.deleteStudent(classId: student.classId, studentId: student.id)
                app.offline.cacheStudentRemove(classId: student.classId, studentId: student.id)
            }
            errorMessage = nil
            await loadStudents(selectedClassId)
            await refreshClassCounts()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func deleteClass(_ klass: ClassInfo) async {
        busy = true
        defer { busy = false }
        do {
            if localMode {
                app.offline.removeClass(classId: klass.id)
            } else {
                try await app.api.deleteClass(classId: klass.id)
                app.offline.removeClass(classId: klass.id)
            }
            errorMessage = nil
            importMessage = nil
            if selectedClassId == klass.id {
                selectedClassId = nil
                students = []
            }
            await loadClasses()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func refreshClassCounts() async {
        if localMode {
            classes = app.offline.cachedClasses()
            return
        }
        if let list = try? await app.api.listClasses() {
            classes = list
            app.offline.cacheClasses(list)
        }
    }

    private func handleImport(_ result: Result<URL, Error>) {
        switch result {
        case .failure(let error):
            errorMessage = error.localizedDescription
        case .success(let url):
            guard let cid = selectedClassId else {
                errorMessage = "请先选择班级"
                return
            }
            let accessing = url.startAccessingSecurityScopedResource()
            defer { if accessing { url.stopAccessingSecurityScopedResource() } }
            do {
                let data = try Data(contentsOf: url)
                Task {
                    busy = true
                    defer { busy = false }
                    do {
                        let res: ImportResult
                        if localMode {
                            let parsed = try LocalRoster.parse(filename: url.lastPathComponent, data: data)
                            res = app.offline.localImportStudents(classId: cid, list: parsed)
                        } else {
                            res = try await app.api.importStudentsCSV(classId: cid, filename: url.lastPathComponent, data: data)
                        }
                        importMessage = "导入完成：新增 \(res.created) 人，更新 \(res.updated) 人，共 \(res.total) 条"
                        errorMessage = nil
                        await loadStudents(cid)
                        await refreshClassCounts()
                    } catch {
                        errorMessage = error.localizedDescription
                    }
                }
            } catch {
                errorMessage = "读取文件失败：\(error.localizedDescription)"
            }
        }
    }
}

private struct ClassFolderCell: View {
    let klass: ClassInfo
    let selected: Bool
    var compact: Bool = false

    var body: some View {
        VStack(spacing: compact ? 6 : 8) {
            ZStack(alignment: .bottomTrailing) {
                RoundedRectangle(cornerRadius: compact ? 10 : 12, style: .continuous)
                    .fill(selected ? FS.primary : FS.primarySoft)
                    .frame(width: compact ? 36 : 44, height: compact ? 36 : 44)
                    .overlay(
                        Image(systemName: "folder.fill")
                            .font(.system(size: compact ? 17 : 21, weight: .semibold))
                            .foregroundStyle(selected ? Color.white : FS.primary)
                    )
                if selected {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: compact ? 13 : 15))
                        .foregroundStyle(FS.primary, Color.white)
                        .offset(x: 4, y: 4)
                }
            }
            Text(klass.name)
                .font(.system(size: compact ? 12 : 14, weight: .semibold))
                .foregroundStyle(FS.textPrimary)
                .lineLimit(2)
                .multilineTextAlignment(.center)
                .minimumScaleFactor(0.75)
            if !subtitle.isEmpty {
                Text(subtitle)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(FS.textSecondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, compact ? 10 : 12)
        .padding(.horizontal, 6)
        .background(
            selected ? FS.primarySoft : FS.cardAlt,
            in: RoundedRectangle(cornerRadius: 12, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(selected ? FS.primary : FS.border.opacity(0.6), lineWidth: selected ? 1.5 : 0.5)
        )
    }

    private var subtitle: String {
        var parts: [String] = []
        if !klass.grade.isEmpty { parts.append(klass.grade) }
        if let count = klass.studentCount { parts.append("\(count) 人") }
        return parts.joined(separator: " · ")
    }
}

struct CreateClassView: View {
    @EnvironmentObject var app: AppState
    @Environment(\.dismiss) private var dismiss

    let onCreated: (ClassInfo) -> Void

    @State private var className = ""
    @State private var grade = "八年级"
    @State private var busy = false
    @State private var errorMsg: String?

    var body: some View {
        Form {
            Section("班级信息") {
                TextField("班级名称，如 初二(4)班", text: $className)
                TextField("年级，如 八年级", text: $grade)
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
        .navigationTitle("新建班级")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button(busy ? "创建中…" : "创建") { save() }
                    .fontWeight(.semibold)
                    .disabled(busy || className.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
    }

    private func save() {
        let name = className.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else {
            errorMsg = "请填写班级名称"
            return
        }
        busy = true
        errorMsg = nil
        Task {
            defer { busy = false }
            do {
                let created: ClassInfo
                let trimmedGrade = grade.trimmingCharacters(in: .whitespacesAndNewlines)
                if app.usesLocalData {
                    created = app.offline.localCreateClass(name: name, grade: trimmedGrade)
                } else {
                    created = try await app.api.createClass(name: name, grade: trimmedGrade)
                }
                onCreated(created)
                dismiss()
            } catch {
                errorMsg = error.localizedDescription
            }
        }
    }
}
