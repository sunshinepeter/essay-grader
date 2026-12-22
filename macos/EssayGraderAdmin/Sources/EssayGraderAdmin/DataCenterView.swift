import SwiftUI

private enum DataTab: String, CaseIterable, Identifiable {
    case classes, tasks, submissions, rubrics, exports, audit

    var id: String { rawValue }

    var title: String {
        switch self {
        case .classes: return "班级"
        case .tasks: return "作文任务"
        case .submissions: return "作文提交"
        case .rubrics: return "评分模板"
        case .exports: return "导出文件"
        case .audit: return "审计日志"
        }
    }
}

struct DataCenterView: View {
    @EnvironmentObject var store: AdminStore
    @State private var overview: OverviewResponse?
    @State private var tab: DataTab = .classes
    @State private var classes: [AdminClass] = []
    @State private var tasks: [AdminTask] = []
    @State private var submissions: [AdminSubmission] = []
    @State private var rubrics: [AdminRubric] = []
    @State private var exports: [AdminExport] = []
    @State private var audit: [AuditLog] = []
    @State private var loading = true
    @State private var loadingTab = false
    @State private var error: String?
    @State private var selectedClass: AdminClass?

    var body: some View {
        PageScroll {
            if loading && overview == nil {
                LoadingCard()
            } else if let error {
                ErrorBanner(message: error)
            } else {
                if let overview {
                    statsGrid(overview.counts)
                }
                Card {
                    CardHeader(title: "后台数据浏览", desc: "按类别查看并删除后台记录")
                    HStack(spacing: 6) {
                        ForEach(DataTab.allCases) { item in
                            Button {
                                tab = item
                            } label: {
                                Text(item.title)
                                    .font(.system(size: 13, weight: tab == item ? .semibold : .medium))
                                    .foregroundStyle(tab == item ? FS.primary : FS.text2)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 7)
                                    .background(tab == item ? FS.primarySoft : Color.clear, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                            }
                            .buttonStyle(.plain)
                        }
                        Spacer()
                        if loadingTab {
                            ProgressView().controlSize(.small)
                        }
                    }
                    .padding(.bottom, 10)

                    tabContent
                }

                Card {
                    CardHeader(
                        title: "危险操作",
                        desc: "以下操作会永久删除后台数据且不可恢复，需要输入「确认清空」二次确认。"
                    )
                    VStack(spacing: 0) {
                        dangerRow(
                            title: "清空所有班级与作文数据",
                            desc: "删除全部班级，并级联删除学生、任务、提交、批改结果、图片与导出文件",
                            scope: "classes"
                        )
                        Rectangle().fill(FS.border).frame(height: 0.5)
                        dangerRow(
                            title: "清空全部作文提交",
                            desc: "仅删除所有作文提交及其批改结果、批注和图片，保留班级、学生与任务",
                            scope: "submissions"
                        )
                        Rectangle().fill(FS.border).frame(height: 0.5)
                        dangerRow(
                            title: "清空全部导出文件",
                            desc: "删除所有 PDF / CSV 导出记录及磁盘文件",
                            scope: "exports"
                        )
                        Rectangle().fill(FS.border).frame(height: 0.5)
                        dangerRow(
                            title: "清空全部评分模板",
                            desc: "删除所有评分模板（含全局模板），任务将回退到默认维度",
                            scope: "rubrics"
                        )
                        Rectangle().fill(FS.border).frame(height: 0.5)
                        dangerRow(
                            title: "清空审计日志",
                            desc: "删除全部后台操作审计记录",
                            scope: "audit_logs"
                        )
                    }
                }
            }
        }
        .task(id: store.reloadTick) {
            await loadAll()
        }
        .onChange(of: tab) { _, _ in
            Task { await loadTab() }
        }
        .sheet(item: $selectedClass) { klass in
            ClassDetailSheet(klass: klass, onChanged: {
                Task { await loadAll() }
            })
            .environmentObject(store)
        }
    }

    @ViewBuilder
    private func statsGrid(_ c: Counts) -> some View {
        let specs: [(String, String, String, Color)] = [
            ("班级", "\(c.classes)", "全部学校", FS.primary),
            ("学生", "\(c.students)", "花名册", FS.cyan),
            ("作文任务", "\(c.tasks)", "", FS.purple),
            ("作文提交", "\(c.submissions)", "", FS.primary),
            ("批改结果", "\(c.results)", "批注 \(c.annotations) 条", FS.success),
            ("评分模板", "\(c.rubrics)", "", FS.warning),
            ("导出记录", "\(c.exports)", "", FS.success),
            ("审计日志", "\(c.auditLogs)", "", FS.text2),
        ]
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 160), spacing: 12)], spacing: 12) {
            ForEach(Array(specs.enumerated()), id: \.offset) { _, spec in
                StatCard(label: spec.0, value: spec.1, sub: spec.2, color: spec.3)
            }
        }
    }

    @ViewBuilder
    private var tabContent: some View {
        if loadingTab && currentCount == 0 {
            HStack {
                ProgressView().controlSize(.small)
                Text("加载中…").font(.system(size: 12)).foregroundStyle(FS.text2)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 22)
        } else if tab == .classes {
            classesTable
        } else if tab == .tasks {
            tasksTable
        } else if tab == .submissions {
            submissionsTable
        } else if tab == .rubrics {
            rubricsTable
        } else if tab == .exports {
            exportsTable
        } else {
            auditTable
        }
    }

    private var currentCount: Int {
        switch tab {
        case .classes: return classes.count
        case .tasks: return tasks.count
        case .submissions: return submissions.count
        case .rubrics: return rubrics.count
        case .exports: return exports.count
        case .audit: return audit.count
        }
    }

    private var classesTable: some View {
        VStack(spacing: 0) {
            tableHeader([
                ("学校", 110, .leading), ("班级", 0, .leading), ("教师", 66, .leading),
                ("学生", 38, .leading), ("任务", 38, .leading), ("提交", 38, .leading),
                ("创建时间", 116, .leading), ("操作", 112, .leading),
            ])
            if classes.isEmpty {
                EmptyRow(text: "暂无班级")
            } else {
                ForEach(classes) { item in
                    Rectangle().fill(FS.border).frame(height: 0.5)
                    HStack(spacing: 10) {
                        Text(item.schoolName.isEmpty ? "—" : item.schoolName)
                            .font(.system(size: 12)).foregroundStyle(FS.text2).lineLimit(1)
                            .frame(width: 110, alignment: .leading)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.name).font(.system(size: 13, weight: .medium)).foregroundStyle(FS.text)
                            Text(item.grade.isEmpty ? "未设置年级" : item.grade).font(.system(size: 11)).foregroundStyle(FS.text3)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        Text(item.teacherName.isEmpty ? "—" : item.teacherName)
                            .font(.system(size: 12)).lineLimit(1).frame(width: 66, alignment: .leading)
                        Text("\(item.studentCount)").font(.system(size: 13)).frame(width: 38, alignment: .leading)
                        Text("\(item.taskCount)").font(.system(size: 13)).frame(width: 38, alignment: .leading)
                        Text("\(item.submissionCount)").font(.system(size: 13)).frame(width: 38, alignment: .leading)
                        Text(fmtDate(item.createdAt)).font(.system(size: 12)).foregroundStyle(FS.text2)
                            .frame(width: 116, alignment: .leading)
                        HStack(spacing: 5) {
                            FSButton(title: "详情", kind: .secondary, small: true) { selectedClass = item }
                            FSButton(title: "删除", kind: .danger, small: true) { Task { await deleteClass(item) } }
                        }
                        .frame(width: 112, alignment: .leading)
                    }
                    .padding(.vertical, 9)
                }
            }
        }
    }

    private var tasksTable: some View {
        VStack(spacing: 0) {
            tableHeader([
                ("学校 / 班级", 160, .leading), ("任务", 0, .leading), ("教师", 66, .leading),
                ("提交 / 已复核", 90, .leading), ("创建时间", 116, .leading), ("操作", 48, .leading),
            ])
            if tasks.isEmpty {
                EmptyRow(text: "暂无作文任务")
            } else {
                ForEach(tasks) { item in
                    Rectangle().fill(FS.border).frame(height: 0.5)
                    HStack(spacing: 10) {
                        Text("\(item.schoolName) · \(item.className)")
                            .font(.system(size: 12)).foregroundStyle(FS.text2).lineLimit(1)
                            .frame(width: 160, alignment: .leading)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.title).font(.system(size: 13, weight: .medium)).foregroundStyle(FS.text)
                            Text("\(item.genre.isEmpty ? "—" : item.genre)\(item.wordLimit.map { " · \($0) 字" } ?? "")")
                                .font(.system(size: 11)).foregroundStyle(FS.text3)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        Text(item.teacherName.isEmpty ? "—" : item.teacherName)
                            .font(.system(size: 12)).lineLimit(1).frame(width: 66, alignment: .leading)
                        Text("\(item.submissionCount) / \(item.reviewedCount)")
                            .font(.system(size: 12)).frame(width: 90, alignment: .leading)
                        Text(fmtDate(item.createdAt)).font(.system(size: 12)).foregroundStyle(FS.text2)
                            .frame(width: 116, alignment: .leading)
                        FSButton(title: "删除", kind: .danger, small: true) { Task { await deleteTask(item) } }
                            .frame(width: 48, alignment: .leading)
                    }
                    .padding(.vertical, 9)
                }
            }
        }
    }

    private var submissionsTable: some View {
        VStack(spacing: 0) {
            tableHeader([
                ("学生", 82, .leading), ("作文任务", 0, .leading), ("学校 / 班级", 160, .leading),
                ("状态", 68, .leading), ("提交时间", 116, .leading), ("操作", 48, .leading),
            ])
            if submissions.isEmpty {
                EmptyRow(text: "暂无作文提交")
            } else {
                ForEach(submissions) { item in
                    Rectangle().fill(FS.border).frame(height: 0.5)
                    HStack(spacing: 10) {
                        Text(item.studentName).font(.system(size: 13, weight: .medium)).foregroundStyle(FS.text)
                            .lineLimit(1).frame(width: 82, alignment: .leading)
                        Text(item.taskTitle).font(.system(size: 13)).lineLimit(1)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Text("\(item.schoolName) · \(item.className)")
                            .font(.system(size: 12)).foregroundStyle(FS.text2).lineLimit(1)
                            .frame(width: 160, alignment: .leading)
                        FSBadge(text: item.status, small: true).frame(width: 68, alignment: .leading)
                        Text(fmtDate(item.createdAt)).font(.system(size: 12)).foregroundStyle(FS.text2)
                            .frame(width: 116, alignment: .leading)
                        FSButton(title: "删除", kind: .danger, small: true) { Task { await deleteSubmission(item) } }
                            .frame(width: 48, alignment: .leading)
                    }
                    .padding(.vertical, 9)
                }
            }
        }
    }

    private var rubricsTable: some View {
        VStack(spacing: 0) {
            tableHeader([
                ("学校", 110, .leading), ("模板名称", 0, .leading), ("年级 / 体裁", 110, .leading),
                ("维度", 40, .leading), ("默认", 48, .leading), ("创建时间", 116, .leading), ("操作", 48, .leading),
            ])
            if rubrics.isEmpty {
                EmptyRow(text: "暂无评分模板")
            } else {
                ForEach(rubrics) { item in
                    Rectangle().fill(FS.border).frame(height: 0.5)
                    HStack(spacing: 10) {
                        Text(item.schoolName).font(.system(size: 12)).foregroundStyle(FS.text2).lineLimit(1)
                            .frame(width: 110, alignment: .leading)
                        Text(item.name).font(.system(size: 13, weight: .medium)).foregroundStyle(FS.text)
                            .lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                        Text("\(item.grade.isEmpty ? "—" : item.grade) / \(item.genre.isEmpty ? "—" : item.genre)")
                            .font(.system(size: 12)).foregroundStyle(FS.text2).lineLimit(1)
                            .frame(width: 110, alignment: .leading)
                        Text("\(item.dimensionCount)").font(.system(size: 13)).frame(width: 40, alignment: .leading)
                        Group {
                            if item.isDefault {
                                FSBadge(text: "默认", foreground: FS.primary, background: FS.primarySoft, small: true)
                            } else {
                                FSBadge(text: "否", small: true)
                            }
                        }
                        .frame(width: 48, alignment: .leading)
                        Text(fmtDate(item.createdAt)).font(.system(size: 12)).foregroundStyle(FS.text2)
                            .frame(width: 116, alignment: .leading)
                        FSButton(title: "删除", kind: .danger, small: true) { Task { await deleteRubric(item) } }
                            .frame(width: 48, alignment: .leading)
                    }
                    .padding(.vertical, 9)
                }
            }
        }
    }

    private var exportsTable: some View {
        VStack(spacing: 0) {
            tableHeader([
                ("学校", 110, .leading), ("类型", 52, .leading), ("关联", 76, .leading),
                ("创建人", 74, .leading), ("文件", 64, .leading), ("创建时间", 116, .leading), ("操作", 48, .leading),
            ])
            if exports.isEmpty {
                EmptyRow(text: "暂无导出记录")
            } else {
                ForEach(exports) { item in
                    Rectangle().fill(FS.border).frame(height: 0.5)
                    HStack(spacing: 10) {
                        Text(item.schoolName).font(.system(size: 12)).foregroundStyle(FS.text2).lineLimit(1)
                            .frame(width: 110, alignment: .leading)
                        FSBadge(text: item.exportType.uppercased(), foreground: FS.purple, background: FS.purpleSoft, small: true)
                            .frame(width: 52, alignment: .leading)
                        Text(item.submissionId.map { "提交 #\($0)" } ?? (item.taskId.map { "任务 #\($0)" } ?? "—"))
                            .font(.system(size: 12)).foregroundStyle(FS.text2).lineLimit(1)
                            .frame(width: 76, alignment: .leading)
                        Text(item.createdByName.isEmpty ? "—" : item.createdByName)
                            .font(.system(size: 12)).lineLimit(1).frame(width: 74, alignment: .leading)
                        Group {
                            if item.fileExists {
                                FSBadge(text: "文件存在", foreground: FS.success, background: FS.successSoft, small: true)
                            } else {
                                FSBadge(text: "已缺失", small: true)
                            }
                        }
                        .frame(width: 64, alignment: .leading)
                        Text(fmtDate(item.createdAt)).font(.system(size: 12)).foregroundStyle(FS.text2)
                            .frame(width: 116, alignment: .leading)
                        FSButton(title: "删除", kind: .danger, small: true) { Task { await deleteExport(item) } }
                            .frame(width: 48, alignment: .leading)
                    }
                    .padding(.vertical, 9)
                }
            }
        }
    }

    private var auditTable: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("显示最近 \(audit.count) 条操作记录")
                    .font(.system(size: 12))
                    .foregroundStyle(FS.text2)
                Spacer()
                FSButton(title: "清空审计日志", kind: .danger, small: true) {
                    Task { await clearAuditLogs() }
                }
            }
            .padding(.bottom, 8)
            tableHeader([
                ("时间", 116, .leading), ("操作人", 80, .leading), ("动作", 150, .leading),
                ("对象", 80, .leading), ("详情", 0, .leading),
            ])
            if audit.isEmpty {
                EmptyRow(text: "暂无审计日志")
            } else {
                ForEach(audit) { log in
                    Rectangle().fill(FS.border).frame(height: 0.5)
                    HStack(alignment: .top, spacing: 10) {
                        Text(fmtDate(log.createdAt)).font(.system(size: 12)).foregroundStyle(FS.text2)
                            .frame(width: 116, alignment: .leading)
                        Text(log.userName).font(.system(size: 12)).lineLimit(1)
                            .frame(width: 80, alignment: .leading)
                        FSBadge(text: log.action, small: true)
                            .frame(width: 150, alignment: .leading)
                        Text(log.target.isEmpty ? "—" : log.target)
                            .font(.system(size: 12)).foregroundStyle(FS.text2).lineLimit(1)
                            .frame(width: 80, alignment: .leading)
                        Text(log.detailText)
                            .font(.system(size: 11))
                            .foregroundStyle(FS.text2)
                            .lineLimit(2)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(.vertical, 8)
                }
            }
        }
    }

    private struct ColumnSpec {
        let title: String
        let width: CGFloat?
        let alignment: Alignment
    }

    private func tableHeader(_ cols: [(String, CGFloat, Alignment)]) -> some View {
        HStack(spacing: 10) {
            ForEach(Array(cols.enumerated()), id: \.offset) { _, col in
                if let width = Optional(col.1), width > 0 {
                    Text(col.0).frame(width: width, alignment: col.2)
                } else {
                    Text(col.0).frame(maxWidth: .infinity, alignment: col.2)
                }
            }
        }
        .font(.system(size: 12))
        .foregroundStyle(FS.text2)
        .padding(.vertical, 8)
    }

    private func dangerRow(title: String, desc: String, scope: String) -> some View {
        HStack(alignment: .center, spacing: 14) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.system(size: 13, weight: .medium)).foregroundStyle(FS.text)
                Text(desc).font(.system(size: 12)).foregroundStyle(FS.text2).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            FSButton(title: "清空", kind: .danger, small: true) {
                Task { await clearScope(scope, title: title) }
            }
        }
        .padding(.vertical, 11)
    }

    private func loadAll() async {
        guard store.isAuthenticated else { return }
        loading = true
        error = nil
        do {
            overview = try await store.api.request("GET", "/api/admin/overview")
            try await loadTabData()
        } catch {
            if (error as? APIError)?.statusCode != 401 {
                self.error = error.localizedDescription
            }
        }
        loading = false
    }

    private func loadTab() async {
        loadingTab = true
        do {
            try await loadTabData()
        } catch {
            if (error as? APIError)?.statusCode != 401 {
                store.showToast(error.localizedDescription, kind: .err)
            }
        }
        loadingTab = false
    }

    private func loadTabData() async throws {
        switch tab {
        case .classes:
            classes = try await store.api.request("GET", "/api/admin/classes")
        case .tasks:
            tasks = try await store.api.request("GET", "/api/admin/tasks")
        case .submissions:
            submissions = try await store.api.request("GET", "/api/admin/submissions")
        case .rubrics:
            rubrics = try await store.api.request("GET", "/api/admin/rubrics")
        case .exports:
            exports = try await store.api.request("GET", "/api/admin/exports")
        case .audit:
            audit = try await store.api.request("GET", "/api/admin/audit-logs?limit=300")
        }
    }

    private func deleteClass(_ klass: AdminClass) async {
        let ok = await store.confirm(
            title: "删除班级",
            message: "确认删除班级「\(klass.name)」吗？其学生、作文任务、提交、图片与导出文件会一并删除，不可恢复。",
            confirmTitle: "确认删除班级"
        )
        guard ok else { return }
        do {
            try await store.api.requestNoContent("DELETE", "/api/admin/classes/\(klass.id)")
            store.showToast("班级已删除", kind: .ok)
            await loadAll()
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
            await loadAll()
        } catch {
            store.showToast(error.localizedDescription, kind: .err)
        }
    }

    private func deleteSubmission(_ item: AdminSubmission) async {
        let ok = await store.confirm(
            title: "删除提交",
            message: "确认删除「\(item.studentName)」的作文提交吗？其批改结果、批注、图片与导出记录也会一并删除。",
            confirmTitle: "确认删除"
        )
        guard ok else { return }
        do {
            try await store.api.requestNoContent("DELETE", "/api/admin/submissions/\(item.id)")
            store.showToast("提交已删除", kind: .ok)
            await loadAll()
        } catch {
            store.showToast(error.localizedDescription, kind: .err)
        }
    }

    private func deleteRubric(_ item: AdminRubric) async {
        let ok = await store.confirm(
            title: "删除评分模板",
            message: "确认删除评分模板「\(item.name)」吗？使用中的任务将回落为默认评分维度。",
            confirmTitle: "确认删除"
        )
        guard ok else { return }
        do {
            try await store.api.requestNoContent("DELETE", "/api/admin/rubrics/\(item.id)")
            store.showToast("模板已删除", kind: .ok)
            await loadAll()
        } catch {
            store.showToast(error.localizedDescription, kind: .err)
        }
    }

    private func deleteExport(_ item: AdminExport) async {
        let ok = await store.confirm(
            title: "删除导出记录",
            message: "确认删除该导出记录及对应的磁盘文件吗？",
            confirmTitle: "确认删除"
        )
        guard ok else { return }
        do {
            try await store.api.requestNoContent("DELETE", "/api/admin/exports/\(item.id)")
            store.showToast("导出记录已删除", kind: .ok)
            await loadAll()
        } catch {
            store.showToast(error.localizedDescription, kind: .err)
        }
    }

    private func clearAuditLogs() async {
        let ok = await store.confirm(
            title: "清空审计日志",
            message: "确认清空全部审计日志吗？此操作不可恢复。",
            confirmTitle: "确认清空"
        )
        guard ok else { return }
        do {
            try await store.api.requestNoContent("DELETE", "/api/admin/audit-logs")
            store.showToast("审计日志已清空", kind: .ok)
            await loadAll()
        } catch {
            store.showToast(error.localizedDescription, kind: .err)
        }
    }

    private func clearScope(_ scope: String, title: String) async {
        let ok = await store.confirm(
            title: title,
            message: "此操作会永久删除对应数据且不可恢复：\(title)。",
            confirmTitle: "确认清空",
            destructive: true,
            typedText: "确认清空"
        )
        guard ok else { return }
        do {
            let res: ClearDataResponse = try await store.api.request(
                "POST",
                "/api/admin/data/clear",
                body: ["scope": scope, "confirm": "确认清空"]
            )
            store.showToast("已清空：\(title)（\(res.count) 条）", kind: .ok)
            await loadAll()
        } catch {
            store.showToast(error.localizedDescription, kind: .err)
        }
    }
}
