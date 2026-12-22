import SwiftUI
import PhotosUI
import UIKit

private struct LocalStudentGroup: Identifiable {
    let key: String
    let latest: Submission
    let older: [Submission]
    var id: String { key }
}

struct LocalTaskDetailView: View {
    @EnvironmentObject var app: AppState
    @Environment(\.dismiss) private var dismiss

    @State private var task: LocalTask
    @State private var submissions: [Submission] = []
    @State private var showAdd = false
    @State private var shareItem: ShareItem?
    @State private var exportError: String?
    @State private var expandedStudents: Set<String> = []
    @State private var pendingDeleteSubmission: Submission?
    @State private var showDeleteTaskConfirm = false

    init(task: LocalTask) {
        _task = State(initialValue: task)
    }

    private var studentGroups: [LocalStudentGroup] {
        let sorted = submissions.sorted { $0.id > $1.id }
        var order: [String] = []
        var allByKey: [String: [Submission]] = [:]
        for sub in sorted {
            let key = sub.studentName.isEmpty ? "未命名学生" : sub.studentName
            if allByKey[key] == nil { order.append(key) }
            allByKey[key, default: []].append(sub)
        }
        return order.compactMap { key in
            guard let list = allByKey[key], let latest = list.first else { return nil }
            return LocalStudentGroup(key: key, latest: latest, older: Array(list.dropFirst()))
        }
    }

    var body: some View {
        List {
            Section("任务信息") {
                LabeledContent("题目", value: task.title)
                LabeledContent("年级 / 体裁", value: "\(task.grade) · \(task.genre)")
                LabeledContent("字数要求", value: task.wordLimit.map { "约 \($0) 字" } ?? "不限")
                LabeledContent("存储位置", value: "本机（直连模式）")
            }
            if let exportError {
                Section {
                    ErrorBanner(message: exportError)
                }
            }
            Section {
                if submissions.isEmpty {
                    Text("还没有学生作文。点击右上角 + 添加作文。")
                        .foregroundStyle(.secondary)
                }
                ForEach(studentGroups) { group in
                    NavigationLink {
                        ReviewWorkspaceView(localSubmission: group.latest, task: task)
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            SubmissionRow(sub: group.latest)
                            if !group.older.isEmpty {
                                Text("另有 \(group.older.count) 篇历史提交（已隐藏）")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                        Button(role: .destructive) {
                            pendingDeleteSubmission = group.latest
                        } label: {
                            Label("删除", systemImage: "trash")
                        }
                    }
                    if !group.older.isEmpty {
                        Button {
                            if expandedStudents.contains(group.key) {
                                expandedStudents.remove(group.key)
                            } else {
                                expandedStudents.insert(group.key)
                            }
                        } label: {
                            Label(
                                expandedStudents.contains(group.key) ? "隐藏历史提交" : "显示历史提交（\(group.older.count)）",
                                systemImage: expandedStudents.contains(group.key) ? "chevron.up.circle" : "chevron.down.circle"
                            )
                            .font(.footnote)
                        }
                        .buttonStyle(.borderless)
                        if expandedStudents.contains(group.key) {
                            ForEach(group.older) { old in
                                NavigationLink {
                                    ReviewWorkspaceView(localSubmission: old, task: task)
                                } label: {
                                    HStack(alignment: .top, spacing: 8) {
                                        Text("历史")
                                            .font(.caption2.weight(.semibold))
                                            .foregroundStyle(.secondary)
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 2)
                                            .background(Color.gray.opacity(0.15), in: Capsule())
                                        SubmissionRow(sub: old)
                                    }
                                }
                                .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                                    Button(role: .destructive) {
                                        pendingDeleteSubmission = old
                                    } label: {
                                        Label("删除", systemImage: "trash")
                                    }
                                }
                            }
                        }
                    }
                }
            } header: {
                Text("学生作文（\(studentGroups.count) 人）")
            } footer: {
                if !app.llmConfig.isConfigured {
                    Text("尚未配置大模型：请到「设置 → AI 模型」填写 Base URL、模型名称与 API Key。")
                } else {
                    Text("每位学生只显示最新一次提交，新提交排在最上方；左滑可删除提交。批改将直连 \(app.llmConfig.model)，结果仅保存在本机。")
                }
            }
            Section {
                Button(role: .destructive) {
                    showDeleteTaskConfirm = true
                } label: {
                    Label("删除该任务", systemImage: "trash")
                }
            } footer: {
                Text("删除任务会同时删除本机保存的该任务下所有提交、图片与批改结果。")
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle(task.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button {
                    exportCSV()
                } label: {
                    Label("导出成绩 CSV", systemImage: "tablecells")
                }
                .disabled(submissions.isEmpty)
                Button {
                    showAdd = true
                } label: {
                    Label("添加作文", systemImage: "plus")
                }
            }
        }
        .sheet(isPresented: $showAdd) {
            AddLocalSubmissionSheet(taskId: task.id) { reload() }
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
                app.offline.deleteLocalSubmission(taskId: task.id, submissionId: sub.id)
                submissions.removeAll { $0.id == sub.id }
                reload()
            }
            Button("取消", role: .cancel) {}
        } message: { _ in
            Text("将删除该次提交及其批改结果，且不可恢复。")
        }
        .confirmationDialog("删除任务", isPresented: $showDeleteTaskConfirm) {
            Button("删除「\(task.title)」", role: .destructive) {
                app.offline.deleteLocalTask(task.id)
                dismiss()
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("将同时删除本机保存的该任务下所有提交、图片与批改结果，且不可恢复。")
        }
        .onAppear { reload() }
    }

    private func reload() {
        if let fresh = app.offline.localTasks().first(where: { $0.id == task.id }) {
            task = fresh
        }
        submissions = app.offline.localSubmissions(taskId: task.id)
    }

    private func exportCSV() {
        exportError = nil
        let csv = LocalCSV.render(task: task, submissions: submissions) { sid in
            app.offline.localResult(submissionId: sid)
        }
        let safeTitle = task.title
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: ":", with: "_")
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(safeTitle)-成绩.csv")
        do {
            try Data(csv.utf8).write(to: url, options: .atomic)
            shareItem = ShareItem(url: url)
        } catch {
            exportError = "导出 CSV 失败：\(error.localizedDescription)"
        }
    }
}

struct AddLocalSubmissionSheet: View {
    @EnvironmentObject var app: AppState
    @Environment(\.dismiss) private var dismiss

    let taskId: Int
    let onCreated: () -> Void

    @State private var studentName = ""
    @State private var text = ""
    @State private var errorMsg: String?
    @State private var pickerItem: PhotosPickerItem?
    @State private var imageData: Data?
    @State private var previewImage: UIImage?
    @State private var recognizing = false
    @State private var ocrNote: String?

    var body: some View {
        NavigationStack {
            Form {
                Section("学生") {
                    TextField("学生姓名", text: $studentName)
                }
                Section {
                    TextEditor(text: $text)
                        .frame(minHeight: 180)
                } header: {
                    Text("作文文本")
                } footer: {
                    Text("可以直接录入文本，也可以选择手写照片由手机本地离线识别文字（不消耗大模型 token）；识别后请检查并修改文本，再点击批改。照片会一并保存在本机，用于在原文页对比与生成批改合成图。")
                }
                Section("手写拍照（本地识别）") {
                    PhotosPicker(selection: $pickerItem, matching: .images) {
                        Label(previewImage == nil ? "选择手写作文照片" : "重新选择照片", systemImage: "photo.on.rectangle")
                    }
                    .disabled(recognizing)
                    if let previewImage {
                        Image(uiImage: previewImage)
                            .resizable()
                            .scaledToFit()
                            .frame(maxHeight: 180)
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                    }
                    if recognizing {
                        HStack(spacing: 8) {
                            ProgressView()
                            Text("正在本机识别文字…").font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                    if let ocrNote {
                        Text(ocrNote).font(.caption).foregroundStyle(.secondary)
                    }
                }
                if !app.llmConfig.isConfigured {
                    Section {
                        Text("尚未配置大模型，仍可先录入作文；批改前请到「设置 → AI 模型」完成配置。")
                            .font(.footnote)
                            .foregroundStyle(.orange)
                    }
                }
                if let errorMsg {
                    Section {
                        Text(errorMsg).foregroundStyle(.red)
                    }
                }
            }
            .navigationTitle("添加学生作文")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") { save() }
                        .disabled(recognizing || text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .onChange(of: pickerItem) { _, newItem in
                guard let newItem else { return }
                Task { await loadPhoto(newItem) }
            }
        }
    }

    @MainActor
    private func loadPhoto(_ item: PhotosPickerItem) async {
        errorMsg = nil
        ocrNote = nil
        recognizing = true
        defer { recognizing = false }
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
                text = recognized
                ocrNote = "已在本机识别出文字并填入上方文本框（不消耗 token），可自行修改。"
            }
        } catch {
            errorMsg = "本地识别失败：\(error.localizedDescription)"
        }
    }

    private func save() {
        let trimmedText = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedText.isEmpty else {
            errorMsg = "请填写作文文本"
            return
        }
        let name = studentName.trimmingCharacters(in: .whitespacesAndNewlines)
        app.offline.addLocalSubmission(
            taskId: taskId,
            studentName: name.isEmpty ? "未命名学生" : name,
            text: trimmedText,
            imageData: imageData
        )
        onCreated()
        dismiss()
    }
}
