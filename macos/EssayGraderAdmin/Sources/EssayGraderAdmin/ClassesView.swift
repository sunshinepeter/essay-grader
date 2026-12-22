import SwiftUI

struct ClassesView: View {
    @EnvironmentObject var store: AdminStore
    @State private var classes: [AdminClass] = []
    @State private var loading = true
    @State private var error: String?
    @State private var query = ""
    @State private var selectedClass: AdminClass?

    private var filteredClasses: [AdminClass] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return classes }
        return classes.filter { item in
            item.name.lowercased().contains(q)
                || item.grade.lowercased().contains(q)
                || item.schoolName.lowercased().contains(q)
                || item.teacherName.lowercased().contains(q)
        }
    }

    var body: some View {
        PageScroll {
            if loading && classes.isEmpty {
                LoadingCard()
            } else if let error {
                ErrorBanner(message: error)
            } else {
                Card {
                    CardHeader(
                        title: "后台全部班级（\(classes.count)）",
                        desc: "查看所有学校的班级、学生名单与作文任务；删除班级会级联删除其学生、任务、提交与图片。"
                    )
                    HStack(spacing: 10) {
                        TextField("搜索班级、年级、教师或学校", text: $query)
                            .fsField()
                            .frame(width: 280)
                        Spacer()
                        Text("显示 \(filteredClasses.count) 条")
                            .font(.system(size: 12))
                            .foregroundStyle(FS.text3)
                    }
                    .padding(.bottom, 10)

                    if filteredClasses.isEmpty {
                        EmptyRow(text: "暂无班级数据")
                    } else {
                        VStack(spacing: 0) {
                            HStack(spacing: 10) {
                                Text("学校").frame(width: 120, alignment: .leading)
                                Text("班级 / 年级").frame(maxWidth: .infinity, alignment: .leading)
                                Text("教师").frame(width: 72, alignment: .leading)
                                Text("学生").frame(width: 40, alignment: .leading)
                                Text("任务").frame(width: 40, alignment: .leading)
                                Text("提交").frame(width: 40, alignment: .leading)
                                Text("创建时间").frame(width: 118, alignment: .leading)
                                Text("操作").frame(width: 120, alignment: .leading)
                            }
                            .font(.system(size: 12))
                            .foregroundStyle(FS.text2)
                            .padding(.vertical, 8)

                            ForEach(filteredClasses) { item in
                                Rectangle().fill(FS.border).frame(height: 0.5)
                                HStack(spacing: 10) {
                                    Text(item.schoolName.isEmpty ? "—" : item.schoolName)
                                        .font(.system(size: 12))
                                        .foregroundStyle(FS.text2)
                                        .lineLimit(1)
                                        .frame(width: 120, alignment: .leading)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(item.name)
                                            .font(.system(size: 13, weight: .medium))
                                            .foregroundStyle(FS.text)
                                        Text(item.grade.isEmpty ? "未设置年级" : item.grade)
                                            .font(.system(size: 11))
                                            .foregroundStyle(FS.text3)
                                    }
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    Text(item.teacherName.isEmpty ? "—" : item.teacherName)
                                        .font(.system(size: 12))
                                        .foregroundStyle(FS.text)
                                        .lineLimit(1)
                                        .frame(width: 72, alignment: .leading)
                                    Text("\(item.studentCount)")
                                        .font(.system(size: 13))
                                        .frame(width: 40, alignment: .leading)
                                    Text("\(item.taskCount)")
                                        .font(.system(size: 13))
                                        .frame(width: 40, alignment: .leading)
                                    Text("\(item.submissionCount)")
                                        .font(.system(size: 13))
                                        .frame(width: 40, alignment: .leading)
                                    Text(fmtDate(item.createdAt))
                                        .font(.system(size: 12))
                                        .foregroundStyle(FS.text2)
                                        .frame(width: 118, alignment: .leading)
                                    HStack(spacing: 6) {
                                        FSButton(title: "详情", kind: .secondary, small: true) {
                                            selectedClass = item
                                        }
                                        FSButton(title: "删除", kind: .danger, small: true) {
                                            Task { await deleteClass(item, dismissSheet: false) }
                                        }
                                    }
                                    .frame(width: 120, alignment: .leading)
                                }
                                .padding(.vertical, 9)
                            }
                        }
                    }
                }
            }
        }
        .task(id: store.reloadTick) {
            await load()
        }
        .sheet(item: $selectedClass) { klass in
            ClassDetailSheet(klass: klass, onChanged: {
                Task { await load() }
            })
            .environmentObject(store)
        }
    }

    private func load() async {
        guard store.isAuthenticated else { return }
        loading = true
        error = nil
        do {
            classes = try await store.api.request("GET", "/api/admin/classes")
        } catch {
            if (error as? APIError)?.statusCode != 401 {
                self.error = error.localizedDescription
            }
        }
        loading = false
    }

    private func deleteClass(_ klass: AdminClass, dismissSheet: Bool) async {
        let ok = await store.confirm(
            title: "删除班级",
            message: "确认删除班级「\(klass.name)」吗？其学生、作文任务、提交、图片与导出文件会一并删除，不可恢复。",
            confirmTitle: "确认删除班级"
        )
        guard ok else { return }
        do {
            try await store.api.requestNoContent("DELETE", "/api/admin/classes/\(klass.id)")
            store.showToast("班级已删除", kind: .ok)
            if dismissSheet { selectedClass = nil }
            await load()
        } catch {
            store.showToast(error.localizedDescription, kind: .err)
        }
    }
}

struct ClassDetailSheet: View {
    @EnvironmentObject var store: AdminStore
    @Environment(\.dismiss) private var dismiss
    let klass: AdminClass
    let onChanged: () -> Void

    @State private var detail: AdminClassDetail?
    @State private var loading = true
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("班级详情 · \(klass.name)")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(FS.text)
                Spacer()
                FSButton(title: "关闭", kind: .ghost, small: true) {
                    dismiss()
                }
            }

            if loading && detail == nil {
                ProgressView("加载中…")
                    .controlSize(.small)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let error {
                ErrorBanner(message: error)
                Spacer()
            } else if let detail {
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                            KVItem(label: "学校", value: detail.klass.schoolName.isEmpty ? "—" : detail.klass.schoolName)
                            KVItem(label: "班级 / 年级", value: "\(detail.klass.name) · \(detail.klass.grade.isEmpty ? "未设置" : detail.klass.grade)")
                            KVItem(label: "创建教师", value: detail.klass.teacherName.isEmpty ? "—" : detail.klass.teacherName)
                            KVItem(label: "学生 / 任务 / 提交", value: "\(detail.klass.studentCount) / \(detail.klass.taskCount) / \(detail.klass.submissionCount)")
                        }

                        Text("学生名单（\(detail.students.count)）")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(FS.text2)
                        if detail.students.isEmpty {
                            EmptyRow(text: "暂无学生")
                        } else {
                            VStack(spacing: 6) {
                                ForEach(detail.students) { student in
                                    HStack(spacing: 8) {
                                        Text(student.name)
                                            .font(.system(size: 13))
                                            .foregroundStyle(FS.text)
                                        Text(student.studentNo.isEmpty ? "无学号" : student.studentNo)
                                            .font(.system(size: 11))
                                            .foregroundStyle(FS.text3)
                                        Spacer()
                                        FSButton(title: "删除", kind: .danger, small: true) {
                                            Task { await deleteStudent(student) }
                                        }
                                    }
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 8)
                                    .background(FS.fill, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                                }
                            }
                        }

                        Text("作文任务（\(detail.tasks.count)）")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(FS.text2)
                        if detail.tasks.isEmpty {
                            EmptyRow(text: "暂无作文任务")
                        } else {
                            VStack(spacing: 6) {
                                ForEach(detail.tasks) { task in
                                    HStack(spacing: 8) {
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(task.title)
                                                .font(.system(size: 13))
                                                .foregroundStyle(FS.text)
                                            Text("提交 \(task.submissionCount) · 已复核 \(task.reviewedCount)")
                                                .font(.system(size: 11))
                                                .foregroundStyle(FS.text3)
                                        }
                                        Spacer()
                                        FSButton(title: "删除", kind: .danger, small: true) {
                                            Task { await deleteTask(task) }
                                        }
                                    }
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 8)
                                    .background(FS.fill, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                                }
                            }
                        }
                    }
                    .padding(.bottom, 6)
                }
            }

            HStack {
                FSButton(title: "删除班级", systemImage: "trash", kind: .danger) {
                    Task { await deleteClass() }
                }
                Spacer()
            }
            .padding(.top, 2)
        }
        .padding(24)
        .frame(width: 700, height: 620)
        .background(FS.card)
        .task {
            await load()
        }
    }

    private func load() async {
        loading = true
        error = nil
        do {
            detail = try await store.api.request("GET", "/api/admin/classes/\(klass.id)")
        } catch {
            if (error as? APIError)?.statusCode != 401 {
                self.error = error.localizedDescription
            }
        }
        loading = false
    }

    private func deleteClass() async {
        let ok = await store.confirm(
            title: "删除班级",
            message: "确认删除班级「\(klass.name)」吗？其学生、作文任务、提交、图片与导出文件会一并删除，不可恢复。",
            confirmTitle: "确认删除班级"
        )
        guard ok else { return }
        do {
            try await store.api.requestNoContent("DELETE", "/api/admin/classes/\(klass.id)")
            store.showToast("班级已删除", kind: .ok)
            onChanged()
            dismiss()
        } catch {
            store.showToast(error.localizedDescription, kind: .err)
        }
    }

    private func deleteStudent(_ student: ClassStudent) async {
        let ok = await store.confirm(
            title: "删除学生",
            message: "确认删除学生「\(student.name)」吗？该学生的作文提交与批改结果也会一并删除。",
            confirmTitle: "确认删除"
        )
        guard ok else { return }
        do {
            try await store.api.requestNoContent("DELETE", "/api/admin/students/\(student.id)")
            store.showToast("学生已删除", kind: .ok)
            await load()
            onChanged()
        } catch {
            store.showToast(error.localizedDescription, kind: .err)
        }
    }

    private func deleteTask(_ task: AdminTask) async {
        let ok = await store.confirm(
            title: "删除任务",
            message: "确认删除作文任务「\(task.title)」吗？任务下所有提交、批改结果与图片也会一并删除。",
            confirmTitle: "确认删除"
        )
        guard ok else { return }
        do {
            try await store.api.requestNoContent("DELETE", "/api/admin/tasks/\(task.id)")
            store.showToast("任务已删除", kind: .ok)
            await load()
            onChanged()
        } catch {
            store.showToast(error.localizedDescription, kind: .err)
        }
    }
}
