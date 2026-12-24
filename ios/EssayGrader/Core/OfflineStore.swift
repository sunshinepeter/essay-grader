import Foundation
import SwiftData

@Model
final class OfflineBlob {
    @Attribute(.unique) var key: String
    var payload: Data
    var updatedAt: Date

    init(key: String, payload: Data, updatedAt: Date = Date()) {
        self.key = key
        self.payload = payload
        self.updatedAt = updatedAt
    }
}

@MainActor
final class OfflineStore {
    private let container: ModelContainer
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    private static let seqKey = "local_global_seq"
    private static let localTasksKey = "local_tasks"
    private static let dirtySubmissionsKey = "sync_dirty_submissions"
    private static let dirtyResultsKey = "sync_dirty_results"

    init() {
        do {
            container = try ModelContainer(for: OfflineBlob.self)
        } catch {
            fatalError("无法初始化本地存储：\(error)")
        }
        migrateLegacyLocalWorkspace()
    }

    private var context: ModelContext { container.mainContext }

    // MARK: - Generic blob storage

    func save<T: Encodable>(_ key: String, _ value: T) {
        guard let data = try? encoder.encode(value) else { return }
        let target = key
        let descriptor = FetchDescriptor<OfflineBlob>(predicate: #Predicate { $0.key == target })
        if let existing = try? context.fetch(descriptor).first {
            existing.payload = data
            existing.updatedAt = Date()
        } else {
            context.insert(OfflineBlob(key: key, payload: data))
        }
        try? context.save()
    }

    func load<T: Decodable>(_ key: String, as type: T.Type) -> T? {
        let target = key
        let descriptor = FetchDescriptor<OfflineBlob>(predicate: #Predicate { $0.key == target })
        guard let blob = try? context.fetch(descriptor).first else { return nil }
        return try? decoder.decode(T.self, from: blob.payload)
    }

    func remove(_ key: String) {
        let target = key
        let descriptor = FetchDescriptor<OfflineBlob>(predicate: #Predicate { $0.key == target })
        if let blob = try? context.fetch(descriptor).first {
            context.delete(blob)
            try? context.save()
        }
    }

    func wipeAll() {
        let descriptor = FetchDescriptor<OfflineBlob>()
        if let all = try? context.fetch(descriptor) {
            for blob in all { context.delete(blob) }
            try? context.save()
        }
        UserDefaults.standard.removeObject(forKey: Self.seqKey)
    }

    /// Unique negative id for locally-created records (server ids are positive).
    func nextLocalId() -> Int {
        let current = UserDefaults.standard.integer(forKey: Self.seqKey)
        let next = current - 1
        UserDefaults.standard.set(next, forKey: Self.seqKey)
        return next
    }

    static func timestamp() -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.string(from: Date())
    }

    // MARK: - Local tasks & submissions (direct mode)

    func localTasks() -> [LocalTask] {
        load(Self.localTasksKey, as: [LocalTask].self) ?? []
    }

    func saveLocalTasks(_ tasks: [LocalTask]) {
        save(Self.localTasksKey, tasks)
    }

    @discardableResult
    func addLocalTask(title: String, grade: String, genre: String, wordLimit: Int?) -> LocalTask {
        let task = LocalTask(
            id: nextLocalId(),
            title: title,
            grade: grade,
            genre: genre,
            wordLimit: wordLimit,
            rubric: DirectLLMClient.defaultDimensions,
            createdAt: Self.timestamp()
        )
        var tasks = localTasks()
        tasks.append(task)
        saveLocalTasks(tasks)
        return task
    }

    func deleteLocalTask(_ id: Int) {
        let subs = localSubmissions(taskId: id)
        saveLocalTasks(localTasks().filter { $0.id != id })
        remove("local_subs-\(id)")
        for sub in subs {
            remove("local_result-\(sub.id)")
            remove("local_img-\(sub.id)")
        }
    }

    func localSubmissions(taskId: Int) -> [Submission] {
        load("local_subs-\(taskId)", as: [Submission].self) ?? []
    }

    func saveLocalSubmissions(taskId: Int, _ subs: [Submission]) {
        save("local_subs-\(taskId)", subs)
    }

    @discardableResult
    func addLocalSubmission(taskId: Int, studentName: String, text: String, imageData: Data? = nil) -> Submission {
        let id = nextLocalId()
        let now = Self.timestamp()
        let sub = Submission(
            id: id,
            taskId: taskId,
            studentId: 0,
            sourceType: imageData == nil ? "text" : "both",
            rawText: text,
            ocrText: nil,
            cleanText: text,
            imageKeys: [],
            status: "pending",
            createdAt: now,
            updatedAt: now,
            studentName: studentName,
            studentNo: ""
        )
        var subs = localSubmissions(taskId: taskId)
        subs.append(sub)
        saveLocalSubmissions(taskId: taskId, subs)
        if let imageData {
            saveLocalImage(submissionId: id, data: imageData)
        }
        return sub
    }

    func saveLocalImage(submissionId: Int, data: Data) {
        save("local_img-\(submissionId)", data)
    }

    func localImage(submissionId: Int) -> Data? {
        load("local_img-\(submissionId)", as: Data.self)
    }

    func deleteLocalSubmission(taskId: Int, submissionId: Int) {
        var subs = localSubmissions(taskId: taskId)
        subs.removeAll { $0.id == submissionId }
        saveLocalSubmissions(taskId: taskId, subs)
        remove("local_result-\(submissionId)")
        remove("local_img-\(submissionId)")
    }

    func updateLocalSubmission(taskId: Int, submissionId: Int, mutate: (inout Submission) -> Void) {
        var subs = localSubmissions(taskId: taskId)
        guard let idx = subs.firstIndex(where: { $0.id == submissionId }) else { return }
        mutate(&subs[idx])
        subs[idx].updatedAt = Self.timestamp()
        saveLocalSubmissions(taskId: taskId, subs)
    }

    // MARK: - Local results

    func localResult(submissionId: Int) -> CorrectionResult? {
        if let local = load("local_result-\(submissionId)", as: CorrectionResult.self) {
            return local
        }
        return load("cache_result-\(submissionId)", as: CorrectionResult.self)
    }

    func saveLocalResult(_ result: CorrectionResult) {
        save("local_result-\(result.submissionId)", result)
        save("cache_result-\(result.submissionId)", result)
        markDirtyResult(result.submissionId)
        if result.submissionId > 0 {
            markDirtySubmission(result.submissionId)
        }
    }

    // MARK: - Server snapshot cache (also the local workspace store when offline / direct mode)

    func cacheClasses(_ list: [ClassInfo]) {
        let locals = cachedClasses().filter { $0.id < 0 }
        save("cache_classes", list + locals)
    }
    func cachedClasses() -> [ClassInfo] { load("cache_classes", as: [ClassInfo].self) ?? [] }

    func cacheStudents(classId: Int, _ list: [Student]) {
        let locals = cachedStudents(classId: classId).filter { $0.id < 0 }
        save("cache_students-\(classId)", list + locals)
    }
    func cachedStudents(classId: Int) -> [Student] {
        let list = load("cache_students-\(classId)", as: [Student].self) ?? []
        return list.sorted { ($0.studentNo, $0.id) < ($1.studentNo, $1.id) }
    }

    func cacheTasks(classId: Int, _ list: [EssayTask]) {
        let locals = cachedTasks(classId: classId).filter { $0.id < 0 }
        save("cache_tasks-\(classId)", list + locals)
    }
    func cachedTasks(classId: Int) -> [EssayTask] {
        let list = load("cache_tasks-\(classId)", as: [EssayTask].self) ?? []
        return list.map { computedTaskCounts($0) }
    }

    func cacheSubmissions(taskId: Int, _ list: [Submission]) {
        let locals = cachedSubmissions(taskId: taskId).filter { $0.id < 0 }
        save("cache_subs-\(taskId)", list + locals)
    }
    func cachedSubmissions(taskId: Int) -> [Submission] {
        let list = load("cache_subs-\(taskId)", as: [Submission].self) ?? []
        return list.sorted { $0.id < $1.id }
    }

    func cacheResult(submissionId: Int, _ result: CorrectionResult) {
        save("cache_result-\(submissionId)", result)
        save("local_result-\(submissionId)", result)
    }
    func cachedResult(submissionId: Int) -> CorrectionResult? { localResult(submissionId: submissionId) }

    /// Stamp of the server submission state (status + updatedAt) that the cached result corresponds to.
    func saveResultStamp(submissionId: Int, _ stamp: String) {
        save("cache_result_stamp-\(submissionId)", stamp)
    }
    func resultStamp(submissionId: Int) -> String? {
        load("cache_result_stamp-\(submissionId)", as: String.self)
    }
    func clearCachedResult(submissionId: Int) {
        remove("local_result-\(submissionId)")
        remove("cache_result-\(submissionId)")
        remove("cache_result_stamp-\(submissionId)")
    }

    func clearResultStamp(submissionId: Int) {
        remove("cache_result_stamp-\(submissionId)")
    }

    func cacheRubrics(_ list: [Rubric]) { save("cache_rubrics", list) }
    func cachedRubrics() -> [Rubric] { load("cache_rubrics", as: [Rubric].self) ?? [] }

    // MARK: - Local workspace mutations (direct / offline mode, server-shaped models with negative ids)

    private func updateCachedTasks(classId: Int, _ transform: (inout [EssayTask]) -> Void) {
        var list = load("cache_tasks-\(classId)", as: [EssayTask].self) ?? []
        transform(&list)
        save("cache_tasks-\(classId)", list)
    }

    private func updateCachedSubmissions(taskId: Int, _ transform: (inout [Submission]) -> Void) {
        var list = load("cache_subs-\(taskId)", as: [Submission].self) ?? []
        transform(&list)
        save("cache_subs-\(taskId)", list)
        refreshTaskCounts(taskId: taskId)
    }

    private func refreshTaskCounts(taskId: Int) {
        let subs = cachedSubmissions(taskId: taskId)
        let reviewed = subs.filter { $0.status == "reviewed" }.count
        let corrected = subs.filter { $0.status == "corrected" }.count
        for klass in cachedClasses() {
            var tasks = load("cache_tasks-\(klass.id)", as: [EssayTask].self) ?? []
            guard let idx = tasks.firstIndex(where: { $0.id == taskId }) else { continue }
            tasks[idx].submissionCount = subs.count
            tasks[idx].reviewedCount = reviewed
            tasks[idx].correctedCount = corrected
            save("cache_tasks-\(klass.id)", tasks)
            break
        }
    }

    func computedTaskCounts(_ task: EssayTask) -> EssayTask {
        var t = task
        let subs = load("cache_subs-\(task.id)", as: [Submission].self) ?? []
        t.submissionCount = subs.count
        t.reviewedCount = subs.filter { $0.status == "reviewed" }.count
        t.correctedCount = subs.filter { $0.status == "corrected" }.count
        return t
    }

    @discardableResult
    func localCreateClass(name: String, grade: String) -> ClassInfo {
        let klass = ClassInfo(id: nextLocalId(), schoolId: 0, name: name, grade: grade, teacherId: 0, studentCount: 0)
        var list = load("cache_classes", as: [ClassInfo].self) ?? []
        list.append(klass)
        save("cache_classes", list)
        return klass
    }

    @discardableResult
    func localAddStudent(classId: Int, studentNo: String, name: String) -> Student {
        let student = Student(id: nextLocalId(), classId: classId, studentNo: studentNo, name: name)
        var students = load("cache_students-\(classId)", as: [Student].self) ?? []
        students.append(student)
        save("cache_students-\(classId)", students)
        updateStudentCount(classId: classId)
        return student
    }

    func localImportStudents(classId: Int, list: [(studentNo: String, name: String)]) -> ImportResult {
        var students = load("cache_students-\(classId)", as: [Student].self) ?? []
        var created = 0
        var updated = 0
        for item in list {
            let name = item.name.trimmingCharacters(in: .whitespacesAndNewlines)
            let no = item.studentNo.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty else { continue }
            if !no.isEmpty, let idx = students.firstIndex(where: { $0.studentNo == no }) {
                if students[idx].name != name {
                    students[idx].name = name
                    updated += 1
                }
                continue
            }
            if no.isEmpty, students.contains(where: { $0.name == name }) {
                updated += 1
                continue
            }
            students.append(Student(id: nextLocalId(), classId: classId, studentNo: no, name: name))
            created += 1
        }
        save("cache_students-\(classId)", students)
        updateStudentCount(classId: classId)
        return ImportResult(created: created, updated: updated, total: created + updated)
    }

    func removeClass(classId: Int) {
        let tasks = load("cache_tasks-\(classId)", as: [EssayTask].self) ?? []
        for task in tasks {
            for sub in cachedSubmissions(taskId: task.id) {
                deleteLocalSubmissionInternal(taskId: task.id, submissionId: sub.id)
            }
            remove("cache_subs-\(task.id)")
        }
        remove("cache_tasks-\(classId)")
        remove("cache_students-\(classId)")
        var classes = load("cache_classes", as: [ClassInfo].self) ?? []
        classes.removeAll { $0.id == classId }
        save("cache_classes", classes)
    }

    func cacheStudentUpsert(classId: Int, student: Student) {        var list = load("cache_students-\(classId)", as: [Student].self) ?? []
        if let idx = list.firstIndex(where: { $0.id == student.id }) {
            list[idx] = student
        } else {
            list.append(student)
        }
        save("cache_students-\(classId)", list)
        updateStudentCount(classId: classId)
    }

    func cacheStudentRemove(classId: Int, studentId: Int) {
        var list = load("cache_students-\(classId)", as: [Student].self) ?? []
        list.removeAll { $0.id == studentId }
        save("cache_students-\(classId)", list)
        updateStudentCount(classId: classId)
    }

    func localDeleteStudent(classId: Int, studentId: Int) {
        var students = load("cache_students-\(classId)", as: [Student].self) ?? []
        guard let target = students.first(where: { $0.id == studentId }) else { return }
        let tasks = load("cache_tasks-\(classId)", as: [EssayTask].self) ?? []
        for task in tasks {
            let subs = cachedSubmissions(taskId: task.id)
            for sub in subs where sub.studentId == studentId || (sub.studentId == 0 && sub.studentName == target.name) {
                deleteLocalSubmissionInternal(taskId: task.id, submissionId: sub.id)
            }
        }
        students.removeAll { $0.id == studentId }
        save("cache_students-\(classId)", students)
        updateStudentCount(classId: classId)
    }

    private func updateStudentCount(classId: Int) {
        let count = (load("cache_students-\(classId)", as: [Student].self) ?? []).count
        var classes = load("cache_classes", as: [ClassInfo].self) ?? []
        if let idx = classes.firstIndex(where: { $0.id == classId }) {
            classes[idx].studentCount = count
            save("cache_classes", classes)
        }
    }

    @discardableResult
    func localCreateTask(classId: Int, title: String, grade: String, genre: String, wordLimit: Int?) -> EssayTask {
        let task = EssayTask(
            id: nextLocalId(),
            classId: classId,
            title: title,
            grade: grade,
            genre: genre,
            wordLimit: wordLimit,
            rubricId: nil,
            createdBy: 0,
            dueAt: nil,
            createdAt: Self.timestamp(),
            submissionCount: 0,
            reviewedCount: 0,
            correctedCount: 0
        )
        var tasks = load("cache_tasks-\(classId)", as: [EssayTask].self) ?? []
        tasks.append(task)
        save("cache_tasks-\(classId)", tasks)
        return task
    }

    func localDeleteTask(taskId: Int, classId: Int) {
        for sub in cachedSubmissions(taskId: taskId) {
            deleteLocalSubmissionInternal(taskId: taskId, submissionId: sub.id)
        }
        var tasks = load("cache_tasks-\(classId)", as: [EssayTask].self) ?? []
        tasks.removeAll { $0.id == taskId }
        save("cache_tasks-\(classId)", tasks)
        remove("cache_subs-\(taskId)")
    }

    @discardableResult
    func localCreateSubmission(
        taskId: Int,
        studentId: Int,
        studentName: String,
        studentNo: String,
        text: String,
        status: String = "pending"
    ) -> Submission {
        let previous = cachedSubmissions(taskId: taskId).filter { old in
            if studentId != 0 && old.studentId == studentId { return true }
            guard !studentName.isEmpty, old.studentName == studentName else { return false }
            return studentNo.isEmpty || old.studentNo.isEmpty || old.studentNo == studentNo
        }
        for old in previous {
            deleteLocalSubmissionInternal(taskId: taskId, submissionId: old.id)
        }
        let id = nextLocalId()
        let now = Self.timestamp()
        let sub = Submission(
            id: id,
            taskId: taskId,
            studentId: studentId,
            sourceType: status == "ocr_done" ? "image" : "text",
            rawText: status == "ocr_done" ? nil : text,
            ocrText: status == "ocr_done" ? text : nil,
            cleanText: text,
            imageKeys: [],
            status: status,
            createdAt: now,
            updatedAt: now,
            studentName: studentName,
            studentNo: studentNo
        )
        var subs = load("cache_subs-\(taskId)", as: [Submission].self) ?? []
        subs.append(sub)
        save("cache_subs-\(taskId)", subs)
        refreshTaskCounts(taskId: taskId)
        return sub
    }

    @discardableResult
    func localAppendSubmissionImage(taskId: Int, submissionId: Int, imageData: Data, appendedText: String? = nil) -> Submission? {
        var result: Submission?
        updateCachedSubmissions(taskId: taskId) { subs in
            guard let idx = subs.firstIndex(where: { $0.id == submissionId }) else { return }
            let imageIndex = subs[idx].imageKeys.count
            cacheServerImage(submissionId: submissionId, index: imageIndex, data: imageData)
            subs[idx].imageKeys.append("local-\(imageIndex)")
            if let appendedText, !appendedText.isEmpty {
                let existing = subs[idx].ocrText ?? ""
                let merged = existing.isEmpty ? appendedText : existing + "\n\n" + appendedText
                subs[idx].ocrText = merged
                subs[idx].cleanText = merged
            } else if subs[idx].cleanText == nil {
                subs[idx].cleanText = (subs[idx].rawText ?? "")
            }
            if subs[idx].sourceType != "image" {
                subs[idx].sourceType = (subs[idx].rawText != nil || subs[idx].cleanText != nil) ? "both" : "image"
            }
            subs[idx].updatedAt = Self.timestamp()
            result = subs[idx]
            if submissionId > 0 {
                markDirtySubmission(submissionId)
            }
        }
        return result
    }

    func localDeleteSubmission(taskId: Int, submissionId: Int) {
        deleteLocalSubmissionInternal(taskId: taskId, submissionId: submissionId)
    }

    private func deleteLocalSubmissionInternal(taskId: Int, submissionId: Int) {
        var subs = load("cache_subs-\(taskId)", as: [Submission].self) ?? []
        subs.removeAll { $0.id == submissionId }
        save("cache_subs-\(taskId)", subs)
        remove("local_result-\(submissionId)")
        remove("cache_result-\(submissionId)")
        remove("cache_result_stamp-\(submissionId)")
        remove("local_img-\(submissionId)")
        removeCachedServerImages(submissionId: submissionId)
        clearDirtyForSubmission(submissionId)
        refreshTaskCounts(taskId: taskId)
    }

    func updateSubmission(
        taskId: Int,
        submissionId: Int,
        markDirty: Bool = false,
        mutate: (inout Submission) -> Void
    ) {
        updateCachedSubmissions(taskId: taskId) { subs in
            guard let idx = subs.firstIndex(where: { $0.id == submissionId }) else { return }
            mutate(&subs[idx])
            subs[idx].updatedAt = Self.timestamp()
        }
        if markDirty {
            markDirtySubmission(submissionId)
        }
    }

    func localSubmissionsForStudent(taskId: Int, studentId: Int) -> [Submission] {
        cachedSubmissions(taskId: taskId).filter { $0.studentId == studentId }
    }

    private func migrateLegacyLocalWorkspace() {
        guard let legacyTasks = load(Self.localTasksKey, as: [LocalTask].self), !legacyTasks.isEmpty else { return }
        guard !UserDefaults.standard.bool(forKey: "local_workspace_migrated_v2") else { return }
        var classes = load("cache_classes", as: [ClassInfo].self) ?? []
        let classId: Int
        if let existing = classes.first(where: { $0.id < 0 }) {
            classId = existing.id
        } else {
            let klass = ClassInfo(
                id: nextLocalId(),
                schoolId: 0,
                name: "我的班级",
                grade: legacyTasks.first?.grade ?? "八年级",
                teacherId: 0,
                studentCount: 0
            )
            classes.append(klass)
            classId = klass.id
        }
        var tasks = load("cache_tasks-\(classId)", as: [EssayTask].self) ?? []
        for legacy in legacyTasks {
            let legacySubs = load("local_subs-\(legacy.id)", as: [Submission].self) ?? []
            var subs: [Submission] = []
            for var sub in legacySubs {
                if sub.imageKeys.isEmpty, let data = localImage(submissionId: sub.id) {
                    cacheServerImage(submissionId: sub.id, index: 0, data: data)
                    sub.imageKeys = ["local-0"]
                }
                subs.append(sub)
            }
            let existingSubs = load("cache_subs-\(legacy.id)", as: [Submission].self) ?? []
            if existingSubs.isEmpty {
                save("cache_subs-\(legacy.id)", subs)
            }
            var essayTask = EssayTask(
                id: legacy.id,
                classId: classId,
                title: legacy.title,
                grade: legacy.grade,
                genre: legacy.genre,
                wordLimit: legacy.wordLimit,
                rubricId: nil,
                createdBy: 0,
                dueAt: nil,
                createdAt: legacy.createdAt,
                submissionCount: subs.count,
                reviewedCount: legacy.reviewedCount,
                correctedCount: subs.filter { $0.status == "corrected" }.count
            )
            essayTask = computedTaskCounts(essayTask)
            if !tasks.contains(where: { $0.id == legacy.id }) {
                tasks.append(essayTask)
            }
        }
        save("cache_tasks-\(classId)", tasks)
        save("cache_classes", classes)
        UserDefaults.standard.set(true, forKey: "local_workspace_migrated_v2")
    }

    // MARK: - Local -> server sync bookkeeping

    private func dirtySet(_ key: String) -> Set<Int> {
        Set(load(key, as: [Int].self) ?? [])
    }

    private func saveDirtySet(_ key: String, _ set: Set<Int>) {
        save(key, Array(set).sorted())
    }

    func dirtySubmissionIds() -> Set<Int> { dirtySet(Self.dirtySubmissionsKey) }
    func dirtyResultIds() -> Set<Int> { dirtySet(Self.dirtyResultsKey) }

    func markDirtySubmission(_ id: Int) {
        var set = dirtySubmissionIds()
        if set.insert(id).inserted {
            saveDirtySet(Self.dirtySubmissionsKey, set)
        }
    }

    func markDirtyResult(_ id: Int) {
        var set = dirtyResultIds()
        if set.insert(id).inserted {
            saveDirtySet(Self.dirtyResultsKey, set)
        }
    }

    private func clearDirtyForSubmission(_ id: Int) {
        var subs = dirtySubmissionIds()
        if subs.remove(id) != nil {
            saveDirtySet(Self.dirtySubmissionsKey, subs)
        }
        var results = dirtyResultIds()
        if results.remove(id) != nil {
            saveDirtySet(Self.dirtyResultsKey, results)
        }
    }

    func clearDirtySubmission(_ id: Int) {
        clearDirtyForSubmission(id)
    }

    func pendingSyncCount() -> Int {
        let classes = cachedClasses()
        var count = classes.filter { $0.id < 0 }.count
        var taskIds = Set<Int>()
        var countedSubs = Set<Int>()
        var cachedPositiveSubs = Set<Int>()
        for klass in classes {
            count += cachedStudents(classId: klass.id).filter { $0.id < 0 }.count
            for task in cachedTasks(classId: klass.id) {
                if task.id < 0 { count += 1 }
                taskIds.insert(task.id)
            }
        }
        for taskId in taskIds {
            for sub in cachedSubmissions(taskId: taskId) {
                if sub.id < 0, countedSubs.insert(sub.id).inserted {
                    count += 1
                } else if sub.id > 0 {
                    cachedPositiveSubs.insert(sub.id)
                }
            }
        }
        for id in dirtySubmissionIds() where cachedPositiveSubs.contains(id) && !countedSubs.contains(id) {
            count += 1
        }
        return count
    }

    /// Move local artifacts (images / saved result / composites) from the temporary negative id to the server id.
    func migrateLocalSubmission(localId: Int, serverId: Int) {
        let dir = imageCacheDirectory
        if let names = try? FileManager.default.contentsOfDirectory(atPath: dir.path) {
            let prefix = "sub-\(localId)-img-"
            for name in names where name.hasPrefix(prefix) {
                let suffix = String(name.dropFirst(prefix.count))
                let src = dir.appendingPathComponent(name)
                let dst = dir.appendingPathComponent("sub-\(serverId)-img-\(suffix)")
                try? FileManager.default.removeItem(at: dst)
                try? FileManager.default.moveItem(at: src, to: dst)
            }
        }
        let local = load("local_result-\(localId)", as: CorrectionResult.self)
        let cached = load("cache_result-\(localId)", as: CorrectionResult.self)
        if let source = local ?? cached {
            var updated = source
            updated.submissionId = serverId
            save("local_result-\(serverId)", updated)
            save("cache_result-\(serverId)", updated)
        }
        remove("local_result-\(localId)")
        remove("cache_result-\(localId)")
        remove("cache_result_stamp-\(localId)")
        remove("local_img-\(localId)")
        removeCacheFiles(prefix: "comp-\(localId)-")
        clearDirtyForSubmission(localId)
    }

    func applySyncedClasses(_ server: [ClassInfo], syncedLocalIds: Set<Int>) {
        let leftovers = cachedClasses().filter { $0.id < 0 && !syncedLocalIds.contains($0.id) }
        save("cache_classes", server + leftovers)
    }

    func replaceSyncedStudents(classId: Int, _ server: [Student], syncedLocalIds: Set<Int>) {
        let raw = load("cache_students-\(classId)", as: [Student].self) ?? []
        let leftovers = raw.filter { $0.id < 0 && !syncedLocalIds.contains($0.id) }
        save("cache_students-\(classId)", server + leftovers)
        updateStudentCount(classId: classId)
    }

    func replaceSyncedTasks(classId: Int, _ server: [EssayTask], syncedLocalIds: Set<Int>) {
        let raw = load("cache_tasks-\(classId)", as: [EssayTask].self) ?? []
        let leftovers = raw.filter { $0.id < 0 && !syncedLocalIds.contains($0.id) }
        save("cache_tasks-\(classId)", server + leftovers)
    }

    func replaceSyncedSubmissions(taskId: Int, _ server: [Submission], syncedLocalIds: Set<Int>) {
        let raw = load("cache_subs-\(taskId)", as: [Submission].self) ?? []
        let leftovers = raw.filter { $0.id < 0 && !syncedLocalIds.contains($0.id) }
        save("cache_subs-\(taskId)", server + leftovers)
        refreshTaskCounts(taskId: taskId)
    }

    func cleanupSyncedLocalCaches(localClassIds: Set<Int>, localTaskIds: Set<Int>) {
        for id in localClassIds {
            remove("cache_students-\(id)")
            remove("cache_tasks-\(id)")
        }
        for id in localTaskIds {
            remove("cache_subs-\(id)")
        }
    }

    // MARK: - Server image disk cache

    private var imageCacheDirectory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let dir = base.appendingPathComponent("EssayGraderImageCache", isDirectory: true)
        if !FileManager.default.fileExists(atPath: dir.path) {
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        return dir
    }

    private func cacheFileURL(_ name: String) -> URL {
        imageCacheDirectory.appendingPathComponent(name)
    }

    private func removeCacheFiles(prefix: String) {
        let dir = imageCacheDirectory
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: dir.path) else { return }
        for name in names where name.hasPrefix(prefix) {
            try? FileManager.default.removeItem(at: dir.appendingPathComponent(name))
        }
    }

    func cacheServerImage(submissionId: Int, index: Int, data: Data) {
        try? data.write(to: cacheFileURL("sub-\(submissionId)-img-\(index).bin"), options: .atomic)
    }

    func cachedServerImage(submissionId: Int, index: Int) -> Data? {
        try? Data(contentsOf: cacheFileURL("sub-\(submissionId)-img-\(index).bin"))
    }

    func removeCachedServerImages(submissionId: Int) {
        removeCacheFiles(prefix: "sub-\(submissionId)-img-")
        removeCacheFiles(prefix: "comp-\(submissionId)-")
    }

    func cacheComposite(submissionId: Int, key: String, images: [Data]) {
        removeCacheFiles(prefix: "comp-\(submissionId)-")
        try? Data(key.utf8).write(to: cacheFileURL("comp-\(submissionId)-key.txt"), options: .atomic)
        try? Data(String(images.count).utf8).write(to: cacheFileURL("comp-\(submissionId)-count.txt"), options: .atomic)
        for (idx, data) in images.enumerated() {
            try? data.write(to: cacheFileURL("comp-\(submissionId)-\(idx).bin"), options: .atomic)
        }
    }

    func cachedComposite(submissionId: Int, key: String) -> [Data]? {
        guard let keyData = try? Data(contentsOf: cacheFileURL("comp-\(submissionId)-key.txt")),
              String(data: keyData, encoding: .utf8) == key,
              let countData = try? Data(contentsOf: cacheFileURL("comp-\(submissionId)-count.txt")),
              let count = Int(String(data: countData, encoding: .utf8) ?? "") else { return nil }
        var result: [Data] = []
        for idx in 0..<count {
            guard let data = try? Data(contentsOf: cacheFileURL("comp-\(submissionId)-\(idx).bin")) else { return nil }
            result.append(data)
        }
        return result
    }
}
