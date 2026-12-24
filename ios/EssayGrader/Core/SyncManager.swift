import Foundation

/// Uploads data created or edited in direct / offline mode to the school server once it is reachable.
@MainActor
struct LocalSyncManager {
    let api: APIClient
    let offline: OfflineStore
    let user: User?

    func run() async throws -> Int {
        let built = buildPayload()
        let payload = built.payload
        guard payload.hasWork else { return 0 }

        let response = try await api.syncLocal(payload)
        let classMap = Dictionary(uniqueKeysWithValues: response.classes.map { ($0.clientId, $0.serverId) })
        let studentMap = Dictionary(uniqueKeysWithValues: response.students.map { ($0.clientId, $0.serverId) })
        let taskMap = Dictionary(uniqueKeysWithValues: response.tasks.map { ($0.clientId, $0.serverId) })
        let submissionMappings = Dictionary(uniqueKeysWithValues: response.submissions.map { ($0.clientId, $0) })

        // Upload local images after the text/result sync created (or matched) the server submissions.
        for sub in payload.submissions where sub.clientId < 0 {
            guard let mapping = submissionMappings[sub.clientId] else { continue }
            var images: [Data] = []
            let count = built.imageCounts[sub.clientId] ?? 0
            if count > 0 {
                for idx in 0..<count {
                    if let data = offline.cachedServerImage(submissionId: sub.clientId, index: idx) {
                        images.append(data)
                    }
                }
            }
            if images.isEmpty, let single = offline.localImage(submissionId: sub.clientId) {
                images = [single]
            }
            let startIndex = min(mapping.imageCount, images.count)
            for idx in startIndex..<images.count {
                _ = try await api.uploadImage(
                    submissionId: mapping.serverId,
                    filename: "essay-\(mapping.serverId)-\(idx).jpg",
                    data: images[idx],
                    mimeType: "image/jpeg"
                )
            }
        }

        // Pull authoritative server snapshots before rewriting local caches.
        var touchedClassIds = Set(classMap.values)
        for item in payload.students {
            touchedClassIds.insert(classMap[item.classClientId] ?? item.classClientId)
        }
        for item in payload.tasks {
            touchedClassIds.insert(classMap[item.classClientId] ?? item.classClientId)
        }
        var touchedTaskIds = Set(taskMap.values)
        for item in payload.submissions {
            touchedTaskIds.insert(taskMap[item.taskClientId] ?? item.taskClientId)
        }

        let serverClasses = try await api.listClasses()
        var classSnapshots: [Int: (students: [Student], tasks: [EssayTask])] = [:]
        for cid in touchedClassIds {
            let students = try await api.listStudents(classId: cid)
            let tasks = try await api.listTasks(classId: cid)
            classSnapshots[cid] = (students, tasks)
        }
        var submissionSnapshots: [Int: [Submission]] = [:]
        for tid in touchedTaskIds {
            submissionSnapshots[tid] = try await api.listTaskSubmissions(taskId: tid)
        }

        // Everything remote succeeded; now migrate local ids and refresh caches.
        let syncedClassIds = Set(classMap.keys)
        let syncedStudentIds = Set(studentMap.keys)
        let syncedTaskIds = Set(taskMap.keys)
        let syncedSubmissionIds = Set(submissionMappings.keys)
        for mapping in response.submissions where mapping.clientId < 0 {
            offline.migrateLocalSubmission(localId: mapping.clientId, serverId: mapping.serverId)
        }
        offline.applySyncedClasses(serverClasses, syncedLocalIds: syncedClassIds)
        for (cid, snapshot) in classSnapshots {
            offline.replaceSyncedStudents(classId: cid, snapshot.students, syncedLocalIds: syncedStudentIds)
            offline.replaceSyncedTasks(classId: cid, snapshot.tasks, syncedLocalIds: syncedTaskIds)
        }
        for (tid, subs) in submissionSnapshots {
            offline.replaceSyncedSubmissions(taskId: tid, subs, syncedLocalIds: syncedSubmissionIds)
        }
        offline.cleanupSyncedLocalCaches(localClassIds: syncedClassIds, localTaskIds: syncedTaskIds)
        for item in payload.submissions {
            if item.clientId > 0 {
                offline.clearResultStamp(submissionId: item.clientId)
            }
            offline.clearDirtySubmission(item.clientId)
        }

        return payload.classes.count + payload.students.count + payload.tasks.count + payload.submissions.count
    }

    private func buildPayload() -> (payload: SyncRequestPayload, imageCounts: [Int: Int]) {
        let allClasses = offline.cachedClasses()
        let localClasses = allClasses.filter { $0.id < 0 }

        var localStudents: [Student] = []
        var localTasks: [EssayTask] = []
        var seenStudents = Set<Int>()
        var seenTasks = Set<Int>()
        let allClassIds = allClasses.map(\.id)
        for cid in allClassIds {
            for student in offline.cachedStudents(classId: cid) where student.id < 0 {
                if seenStudents.insert(student.id).inserted {
                    localStudents.append(student)
                }
            }
            for task in offline.cachedTasks(classId: cid) where task.id < 0 {
                if seenTasks.insert(task.id).inserted {
                    localTasks.append(task)
                }
            }
        }

        var localSubs: [Submission] = []
        var seenSubs = Set<Int>()
        for task in localTasks {
            for sub in offline.cachedSubmissions(taskId: task.id) where sub.id < 0 {
                if seenSubs.insert(sub.id).inserted {
                    localSubs.append(sub)
                }
            }
        }
        var positiveTaskIds = Set<Int>()
        for cid in allClassIds {
            for task in offline.cachedTasks(classId: cid) where task.id > 0 {
                positiveTaskIds.insert(task.id)
            }
        }
        for tid in positiveTaskIds {
            for sub in offline.cachedSubmissions(taskId: tid) where sub.id < 0 {
                if seenSubs.insert(sub.id).inserted {
                    localSubs.append(sub)
                }
            }
        }
        let dirtySubs = offline.dirtySubmissionIds()
        let dirtyResults = offline.dirtyResultIds()
        for tid in positiveTaskIds {
            for sub in offline.cachedSubmissions(taskId: tid)
            where sub.id > 0 && dirtySubs.contains(sub.id) && seenSubs.insert(sub.id).inserted {
                localSubs.append(sub)
            }
        }

        var imageCounts: [Int: Int] = [:]
        let submissionPayloads: [SyncSubmissionPayload] = localSubs.map { sub in
            if sub.id < 0 {
                imageCounts[sub.id] = sub.imageKeys.count
            }
            let includeResult = sub.id < 0 || dirtyResults.contains(sub.id)
            let result = includeResult ? offline.localResult(submissionId: sub.id) : nil
            let resultPayload = result.map {
                SyncResultPayload(
                    version: $0.version,
                    aiResult: $0.aiResult,
                    teacherResult: $0.teacherResult,
                    model: $0.model,
                    promptVersion: $0.promptVersion,
                    finalScore: $0.finalScore,
                    reviewedAt: $0.reviewedAt,
                    annotations: $0.annotations,
                    tokenUsage: $0.tokenUsage
                )
            }
            let status: String
            if let result {
                status = result.teacherResult != nil ? "reviewed" : "corrected"
            } else {
                status = sub.status
            }
            return SyncSubmissionPayload(
                clientId: sub.id,
                taskClientId: sub.taskId,
                studentClientId: sub.studentId,
                studentName: sub.studentName,
                studentNo: sub.studentNo,
                sourceType: sub.sourceType,
                rawText: sub.rawText,
                ocrText: sub.ocrText,
                cleanText: sub.cleanText,
                status: status,
                result: resultPayload
            )
        }

        let payload = SyncRequestPayload(
            classes: localClasses.map { SyncClassPayload(clientId: $0.id, name: $0.name, grade: $0.grade) },
            students: localStudents.map {
                SyncStudentPayload(clientId: $0.id, classClientId: $0.classId, studentNo: $0.studentNo, name: $0.name)
            },
            tasks: localTasks.map {
                SyncTaskPayload(
                    clientId: $0.id,
                    classClientId: $0.classId,
                    title: $0.title,
                    grade: $0.grade,
                    genre: $0.genre,
                    wordLimit: $0.wordLimit
                )
            },
            submissions: submissionPayloads
        )
        return (payload, imageCounts)
    }
}
