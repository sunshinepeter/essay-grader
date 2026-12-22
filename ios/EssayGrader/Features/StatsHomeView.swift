import SwiftUI
import UIKit

struct StatsHomeView: View {
    @EnvironmentObject var app: AppState

    // Online (server) state
    @State private var classes: [ClassInfo] = []
    @State private var selectedClassId: Int?
    @State private var tasks: [EssayTask] = []
    @State private var selectedTaskId: Int?
    @State private var taskStats: TaskStats?
    @State private var classStats: ClassStats?

    @State private var loading = false
    @State private var errorMessage: String?

    private var online: Bool { app.isOnline }

    var body: some View {
        NavigationStack {
            Group {
                onlineContent
            }
            .navigationTitle("学情分析")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        Task { await reload() }
                    } label: {
                        Label("刷新", systemImage: "arrow.clockwise")
                    }
                }
            }
            .task(id: online) { await reload() }
        }
    }

    // MARK: - Online

    private var onlineContent: some View {
        ZStack {
            FS.bg.ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if let errorMessage {
                        ErrorBanner(message: errorMessage)
                    }
                    onlinePickers
                    if loading && taskStats == nil && classStats == nil {
                        VStack(spacing: 10) {
                            ProgressView().tint(FS.primary)
                            Text("加载中…")
                                .font(.footnote)
                                .foregroundStyle(FS.textSecondary)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.top, 48)
                    } else if let ts = taskStats {
                        taskStatsContent(ts)
                    } else if let cs = classStats {
                        classStatsContent(cs)
                    } else {
                        FeishuEmptyState(
                            icon: "chart.bar.fill",
                            title: "暂无可统计的数据",
                            message: "先创建班级与作文任务，并完成至少一次批改。"
                        )
                        .padding(.top, 8)
                    }
                }
                .padding(16)
            }
        }
    }

    private var selectedClass: ClassInfo? {
        classes.first { $0.id == selectedClassId }
    }

    private var selectedTask: EssayTask? {
        tasks.first { $0.id == selectedTaskId }
    }

    private var classDisplayName: String {
        guard let c = selectedClass else { return "选择班级" }
        return c.grade.isEmpty ? c.name : "\(c.name)（\(c.grade)）"
    }

    private var onlinePickers: some View {
        VStack(alignment: .leading, spacing: 0) {
            if classes.isEmpty {
                HStack(spacing: 10) {
                    FeishuIconBadge(icon: "info.circle.fill", color: FS.warning, size: 30)
                    Text("还没有班级。请先在「任务」页的「管理班级」中创建班级。")
                        .font(.footnote)
                        .foregroundStyle(FS.textSecondary)
                }
                .padding(.vertical, 4)
            } else {
                HStack(spacing: 10) {
                    FeishuIconBadge(icon: "person.2.fill", color: FS.primary, size: 30)
                    Text("班级")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(FS.textSecondary)
                    Spacer(minLength: 8)
                    Menu {
                        ForEach(classes) { c in
                            Button {
                                selectedClassId = c.id
                                Task { await loadTasksAndStats() }
                            } label: {
                                if c.id == selectedClassId {
                                    Label(c.grade.isEmpty ? c.name : "\(c.name)（\(c.grade)）", systemImage: "checkmark")
                                } else {
                                    Text(c.grade.isEmpty ? c.name : "\(c.name)（\(c.grade)）")
                                }
                            }
                        }
                    } label: {
                        selectorPill(text: classDisplayName, color: FS.primary, soft: FS.primarySoft)
                    }
                    .frame(maxWidth: 220, alignment: .trailing)
                }
                .padding(.vertical, 4)
                FeishuDivider()
                HStack(spacing: 10) {
                    FeishuIconBadge(icon: "doc.text.fill", color: FS.purple, size: 30)
                    Text("范围")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(FS.textSecondary)
                    Spacer(minLength: 8)
                    Menu {
                        Button {
                            selectedTaskId = nil
                            Task { await loadClassStats() }
                        } label: {
                            if selectedTaskId == nil {
                                Label("全部任务（班级学情）", systemImage: "checkmark")
                            } else {
                                Text("全部任务（班级学情）")
                            }
                        }
                        ForEach(tasks) { t in
                            Button {
                                selectedTaskId = t.id
                                Task { await loadTaskStats(t.id) }
                            } label: {
                                if t.id == selectedTaskId {
                                    Label(t.title, systemImage: "checkmark")
                                } else {
                                    Text(t.title)
                                }
                            }
                        }
                    } label: {
                        selectorPill(text: selectedTask?.title ?? "全部任务", color: FS.purple, soft: FS.purple.opacity(0.12))
                    }
                    .frame(maxWidth: 220, alignment: .trailing)
                }
                .padding(.vertical, 4)
            }
        }
        .feishuCard(padding: 12)
    }

    private func selectorPill(text: String, color: Color, soft: Color) -> some View {
        HStack(spacing: 4) {
            Text(text)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(color)
                .lineLimit(1)
                .truncationMode(.tail)
            Image(systemName: "chevron.down")
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(color.opacity(0.8))
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(soft, in: Capsule())
    }

    private func sectionHeading(_ title: String, _ subtitle: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(FS.textPrimary)
            if !subtitle.isEmpty {
                Text(subtitle)
                    .font(.footnote)
                    .foregroundStyle(FS.textSecondary)
            }
        }
        .padding(.horizontal, 4)
        .padding(.top, 2)
    }

    private func taskStatsContent(_ s: TaskStats) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionHeading("任务学情", s.title)

            LazyVGrid(columns: [GridItem(.adaptive(minimum: 140), spacing: 10)], spacing: 10) {
                MetricCard(title: "提交作文", value: "\(s.submissionCount)", subtitle: "已复核 \(s.reviewedCount)", icon: "doc.text.fill", color: FS.primary)
                MetricCard(title: "已评分", value: "\(s.scoredCount)", subtitle: "含 AI 初评或教师终评", icon: "checkmark.seal.fill", color: FS.purple)
                MetricCard(title: "平均得分率", value: s.avgPercent.map { String(format: "%.1f%%", $0) } ?? "—", subtitle: "教师终评 / AI 初评", icon: "chart.line.uptrend.xyaxis", color: FS.success)
                MetricCard(title: "AI 初评得分率", value: s.avgAiPercent.map { String(format: "%.1f%%", $0) } ?? "—", icon: "sparkles", color: FS.cyan)
            }

            distributionCard(s.distribution)
            dimensionsCard(s.dimensions)
            annotationTypesCard(s.annotationTypes)
        }
    }

    private func classStatsContent(_ s: ClassStats) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionHeading("班级学情", s.className)

            LazyVGrid(columns: [GridItem(.adaptive(minimum: 140), spacing: 10)], spacing: 10) {
                MetricCard(title: "作文任务", value: "\(s.taskCount)", subtitle: "提交 \(s.submissionCount)", icon: "folder.fill", color: FS.primary)
                MetricCard(title: "已复核", value: "\(s.reviewedCount)", subtitle: "已评分 \(s.scoredCount)", icon: "checkmark.seal.fill", color: FS.success)
                MetricCard(title: "平均得分率", value: s.avgPercent.map { String(format: "%.1f%%", $0) } ?? "—", icon: "chart.bar.fill", color: FS.purple)
            }

            distributionCard(s.distribution)
            dimensionsCard(s.dimensions)
            annotationTypesCard(s.annotationTypes)

            SectionCard("各任务概况", icon: "folder.fill") {
                if s.tasks.isEmpty {
                    Text("暂无任务").font(.footnote).foregroundStyle(FS.textSecondary)
                }
                ForEach(Array(s.tasks.enumerated()), id: \.element.id) { idx, t in
                    HStack(spacing: 10) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(FS.primarySoft)
                                .frame(width: 32, height: 32)
                            Text("\(idx + 1)")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(FS.primary)
                        }
                        VStack(alignment: .leading, spacing: 2) {
                            Text(t.title)
                                .font(.system(size: 14, weight: .medium))
                                .foregroundStyle(FS.textPrimary)
                                .lineLimit(2)
                            Text("提交 \(t.submissionCount) · 已复核 \(t.reviewedCount)")
                                .font(.caption)
                                .foregroundStyle(FS.textSecondary)
                        }
                        Spacer(minLength: 4)
                        Text(t.avgPercent.map { String(format: "%.1f%%", $0) } ?? "—")
                            .font(.system(size: 13, weight: .semibold).monospacedDigit())
                            .foregroundStyle(FS.primary)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(FS.primarySoft, in: Capsule())
                    }
                    if idx < s.tasks.count - 1 { FeishuDivider() }
                }
            }
        }
    }

    private func distributionCard(_ distribution: [String: Int]) -> some View {
        let buckets = ["90%+", "80-89%", "70-79%", "60-69%", "<60%"]
        let maxCount = max(1, distribution.values.max() ?? 0)
        let colors: [String: Color] = [
            "90%+": FS.success,
            "80-89%": FS.primary,
            "70-79%": FS.cyan,
            "60-69%": FS.warning,
            "<60%": FS.danger
        ]
        return SectionCard("得分率分布", subtitle: "按当前终评统计", icon: "chart.bar.fill") {
            ForEach(buckets, id: \.self) { b in
                let count = distribution[b] ?? 0
                BarRow(
                    label: b,
                    value: Double(count),
                    maxValue: Double(maxCount),
                    valueText: "\(count) 人",
                    color: colors[b] ?? FS.primary
                )
            }
        }
    }

    private func dimensionsCard(_ dims: [DimensionStat]) -> some View {
        SectionCard("各维度平均得分率", icon: "slider.horizontal.3") {
            if dims.isEmpty {
                Text("完成批改后显示各维度统计。").font(.footnote).foregroundStyle(FS.textSecondary)
            }
            ForEach(dims) { d in
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 8) {
                        Text(d.name)
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(FS.textPrimary)
                            .lineLimit(1)
                        Spacer(minLength: 4)
                        Text("均分 \(fmtScore(d.avgScore))")
                            .font(.caption)
                            .foregroundStyle(FS.textSecondary)
                        Text(String(format: "%.0f%%", d.avgPercent))
                            .font(.system(size: 13, weight: .semibold).monospacedDigit())
                            .foregroundStyle(FS.primary)
                            .frame(minWidth: 36, alignment: .trailing)
                    }
                    FeishuProgressBar(value: d.avgPercent, maxValue: 100, color: FS.primary, height: 6)
                }
                .padding(.vertical, 2)
            }
        }
    }

    private func annotationTypesCard(_ types: [String: Int]) -> some View {
        let sorted = types.sorted { $0.value > $1.value }
        let maxCount = max(1, sorted.first?.value ?? 1)
        return SectionCard("批注类型分布", subtitle: "不含已忽略批注", icon: "highlighter") {
            if sorted.isEmpty {
                Text("暂无批注。").font(.footnote).foregroundStyle(FS.textSecondary)
            }
            ForEach(sorted, id: \.key) { pair in
                BarRow(
                    label: pair.key,
                    value: Double(pair.value),
                    maxValue: Double(maxCount),
                    valueText: "\(pair.value) 处",
                    color: FS.cyan
                )
            }
        }
    }

    private func loadClasses() async {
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
            await loadTasksAndStats()
        } catch {
            errorMessage = error.localizedDescription
            let cached = app.offline.cachedClasses()
            if classes.isEmpty && !cached.isEmpty {
                classes = cached
                if selectedClassId == nil || !cached.contains(where: { $0.id == selectedClassId }) {
                    selectedClassId = cached.first?.id
                }
                await loadTasksAndStats()
            }
        }
    }

    private func loadTasksAndStats() async {
        guard let cid = selectedClassId else {
            tasks = []
            selectedTaskId = nil
            taskStats = nil
            classStats = nil
            return
        }
        if !online {
            tasks = app.offline.cachedTasks(classId: cid)
            selectedTaskId = nil
            loadLocalStats()
            return
        }
        do {
            let list = try await app.api.listTasks(classId: cid)
            tasks = list
            app.offline.cacheTasks(classId: cid, list)
        } catch {
            errorMessage = error.localizedDescription
            tasks = app.offline.cachedTasks(classId: cid)
        }
        selectedTaskId = nil
        await loadClassStats()
    }

    private func loadClassStats() async {
        guard let cid = selectedClassId else { return }
        if !online {
            loadLocalStats()
            return
        }
        loading = true
        defer { loading = false }
        do {
            classStats = try await app.api.classStats(classId: cid)
            taskStats = nil
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func loadTaskStats(_ taskId: Int) async {
        if !online {
            if let t = tasks.first(where: { $0.id == taskId }) {
                taskStats = Self.computeLocalTaskStats(task: t, rubric: rubricDims(for: t), offline: app.offline)
                classStats = nil
            }
            return
        }
        loading = true
        defer { loading = false }
        do {
            taskStats = try await app.api.taskStats(taskId: taskId)
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    // MARK: - Local data (same UI for direct / offline mode)

    private func reload() async {
        if online {
            await loadClasses()
        } else {
            loadLocal()
        }
    }

    @MainActor
    private func loadLocal() {
        errorMessage = nil
        let cached = app.offline.cachedClasses()
        classes = cached
        if selectedClassId == nil || !cached.contains(where: { $0.id == selectedClassId }) {
            selectedClassId = cached.first?.id
        }
        guard let cid = selectedClassId else {
            tasks = []
            selectedTaskId = nil
            taskStats = nil
            classStats = nil
            return
        }
        tasks = app.offline.cachedTasks(classId: cid)
        if let tid = selectedTaskId, !tasks.contains(where: { $0.id == tid }) {
            selectedTaskId = nil
        }
        loadLocalStats()
    }

    @MainActor
    private func loadLocalStats() {
        guard let cid = selectedClassId else {
            taskStats = nil
            classStats = nil
            return
        }
        if let tid = selectedTaskId, let t = tasks.first(where: { $0.id == tid }) {
            taskStats = Self.computeLocalTaskStats(task: t, rubric: rubricDims(for: t), offline: app.offline)
            classStats = nil
        } else if let c = classes.first(where: { $0.id == cid }) {
            classStats = Self.computeLocalClassStats(
                klass: c, tasks: tasks,
                rubricsProvider: { self.rubricDims(for: $0) },
                offline: app.offline
            )
            taskStats = nil
        } else {
            taskStats = nil
            classStats = nil
        }
    }

    @MainActor
    private func rubricDims(for task: EssayTask) -> [RubricDimension] {
        let rubrics = app.offline.cachedRubrics()
        if let rid = task.rubricId, let r = rubrics.first(where: { $0.id == rid }) {
            return r.dimensions
        }
        if let def = rubrics.first(where: { $0.isDefault }) {
            return def.dimensions
        }
        return DirectLLMClient.defaultDimensions
    }

    @MainActor
    private struct LocalStatsAccumulator {
        private var names: [String: String] = [:]
        private(set) var distribution: [String: Int] = [:]
        private var finalPcts: [Double] = []
        private var aiPcts: [Double] = []
        private var dimAccum: [String: [(Double, Double)]] = [:]
        private var typeCounts: [String: Int] = [:]
        private(set) var submissionCount = 0
        private(set) var reviewedCount = 0
        private(set) var scoredCount = 0

        init(rubrics: [RubricDimension]) {
            for d in DirectLLMClient.defaultDimensions { names[d.key] = d.name }
            for d in rubrics { names[d.key] = d.name }
            for b in ["90%+", "80-89%", "70-79%", "60-69%", "<60%"] { distribution[b] = 0 }
        }

        mutating func add(subs: [Submission], offline: OfflineStore) {
            submissionCount += subs.count
            reviewedCount += subs.filter { $0.status == "reviewed" }.count
            for sub in subs {
                guard let result = offline.localResult(submissionId: sub.id) else { continue }
                let ai = result.aiResult
                if ai.totalMax > 0 {
                    aiPcts.append(ai.totalScore / ai.totalMax * 100.0)
                }
                let src = result.teacherResult ?? ai
                if src.totalMax > 0 {
                    let pct = src.totalScore / src.totalMax * 100.0
                    finalPcts.append(pct)
                    scoredCount += 1
                    let bucket: String
                    if pct >= 90 { bucket = "90%+" }
                    else if pct >= 80 { bucket = "80-89%" }
                    else if pct >= 70 { bucket = "70-79%" }
                    else if pct >= 60 { bucket = "60-69%" }
                    else { bucket = "<60%" }
                    distribution[bucket, default: 0] += 1
                    for (k, item) in src.scores where item.max > 0 {
                        dimAccum[k, default: []].append((item.score, item.max))
                    }
                }
                for a in result.annotations where a.status != "rejected" {
                    typeCounts[a.type, default: 0] += 1
                }
            }
        }

        var avgPercent: Double? {
            finalPcts.isEmpty ? nil : StatsHomeView.round1(finalPcts.reduce(0, +) / Double(finalPcts.count))
        }

        var avgAiPercent: Double? {
            aiPcts.isEmpty ? nil : StatsHomeView.round1(aiPcts.reduce(0, +) / Double(aiPcts.count))
        }

        var dimensions: [DimensionStat] {
            let order = DirectLLMClient.defaultDimensions.map { $0.key }
            let keys = order.filter { dimAccum[$0] != nil } + dimAccum.keys.filter { k in !order.contains(k) }.sorted()
            return keys.compactMap { key in
                guard let vals = dimAccum[key], !vals.isEmpty else { return nil }
                let avgScore = StatsHomeView.round1(vals.reduce(0) { acc, pair in acc + pair.0 } / Double(vals.count))
                let avgPct = StatsHomeView.round1(vals.reduce(0) { acc, pair in acc + pair.0 / pair.1 * 100.0 } / Double(vals.count))
                return DimensionStat(key: key, name: names[key] ?? key, avgScore: avgScore, avgPercent: avgPct)
            }
        }

        var annotationTypes: [String: Int] {
            var dict: [String: Int] = [:]
            for (k, v) in typeCounts.sorted(by: { $0.value > $1.value }) { dict[k] = v }
            return dict
        }
    }

    @MainActor
    static func computeLocalTaskStats(task: EssayTask, rubric: [RubricDimension], offline: OfflineStore) -> TaskStats {
        let subs = offline.cachedSubmissions(taskId: task.id)
        var acc = LocalStatsAccumulator(rubrics: rubric)
        acc.add(subs: subs, offline: offline)
        return TaskStats(
            taskId: task.id,
            title: task.title,
            submissionCount: acc.submissionCount,
            reviewedCount: acc.reviewedCount,
            scoredCount: acc.scoredCount,
            avgPercent: acc.avgPercent,
            avgAiPercent: acc.avgAiPercent,
            distribution: acc.distribution,
            dimensions: acc.dimensions,
            annotationTypes: acc.annotationTypes
        )
    }

    @MainActor
    static func computeLocalClassStats(
        klass: ClassInfo,
        tasks: [EssayTask],
        rubricsProvider: @MainActor (EssayTask) -> [RubricDimension],
        offline: OfflineStore
    ) -> ClassStats {
        var allRubrics: [RubricDimension] = DirectLLMClient.defaultDimensions
        for t in tasks { allRubrics.append(contentsOf: rubricsProvider(t)) }
        var acc = LocalStatsAccumulator(rubrics: allRubrics)
        var taskItems: [ClassStatsTask] = []
        for t in tasks {
            let subs = offline.cachedSubmissions(taskId: t.id)
            acc.add(subs: subs, offline: offline)
            var tAcc = LocalStatsAccumulator(rubrics: rubricsProvider(t))
            tAcc.add(subs: subs, offline: offline)
            taskItems.append(ClassStatsTask(
                taskId: t.id,
                title: t.title,
                submissionCount: tAcc.submissionCount,
                reviewedCount: tAcc.reviewedCount,
                avgPercent: tAcc.avgPercent
            ))
        }
        return ClassStats(
            classId: klass.id,
            className: klass.name,
            taskCount: tasks.count,
            submissionCount: acc.submissionCount,
            reviewedCount: acc.reviewedCount,
            scoredCount: acc.scoredCount,
            avgPercent: acc.avgPercent,
            distribution: acc.distribution,
            dimensions: acc.dimensions,
            annotationTypes: acc.annotationTypes,
            tasks: taskItems
        )
    }

    private static func round1(_ v: Double) -> Double {
        (v * 10).rounded() / 10
    }
}
