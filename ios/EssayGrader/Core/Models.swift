import Foundation

struct User: Codable, Identifiable, Equatable {
    let id: Int
    let schoolId: Int
    let role: String
    let name: String
    let login: String
    var isAdmin: Bool { role == "admin" }
}

struct TokenResponse: Codable {
    let accessToken: String
    let refreshToken: String
    let tokenType: String
    let user: User
}

struct RegisterResponse: Codable {
    let accessToken: String?
    let refreshToken: String?
    let tokenType: String?
    let user: User?
    let pending: Bool?
    let message: String?
}

struct LoginPayload: Codable {
    let login: String
    let password: String
}

struct RegisterPayload: Codable {
    let name: String
    let login: String
    let password: String
    let schoolName: String
}

struct RefreshPayload: Codable {
    let refreshToken: String
}

struct ClassCreatePayload: Codable {
    let name: String
    let grade: String
}

struct ClassInfo: Codable, Identifiable, Equatable {
    let id: Int
    let schoolId: Int
    var name: String
    var grade: String
    let teacherId: Int
    var studentCount: Int?
}

struct StudentCreatePayload: Codable {
    let studentNo: String
    let name: String
}

struct Student: Codable, Identifiable, Equatable {
    let id: Int
    let classId: Int
    var studentNo: String
    var name: String
}

struct ImportResult: Codable, Equatable {
    let created: Int
    let updated: Int
    let total: Int
}

struct RubricDimension: Codable, Identifiable, Equatable {
    var key: String
    var name: String
    var maxScore: Double
    var weight: Double = 1.0
    var description: String = ""
    var id: String { key }
}

struct Rubric: Codable, Identifiable, Equatable {
    let id: Int
    let schoolId: Int?
    var name: String
    var grade: String
    var genre: String
    var dimensions: [RubricDimension]
    var isDefault: Bool
}

struct TaskCreatePayload: Codable {
    let classId: Int
    let title: String
    let grade: String
    let genre: String
    let wordLimit: Int?
    let rubricId: Int?
}

struct TaskPatchPayload: Codable {
    var title: String?
    var wordLimit: Int?
}

struct EssayTask: Codable, Identifiable, Equatable {
    let id: Int
    let classId: Int
    var title: String
    var grade: String
    var genre: String
    var wordLimit: Int?
    var rubricId: Int?
    var createdBy: Int
    var dueAt: String?
    var createdAt: String
    var submissionCount: Int
    var reviewedCount: Int
    var correctedCount: Int
}

struct SubmissionCreatePayload: Codable {
    let taskId: Int
    let studentId: Int
    let text: String
}

struct SubmissionTextPayload: Codable {
    let text: String
}

struct Submission: Codable, Identifiable, Equatable {
    let id: Int
    let taskId: Int
    let studentId: Int
    var sourceType: String
    var rawText: String?
    var ocrText: String?
    var cleanText: String?
    var imageKeys: [String]
    var status: String
    var createdAt: String
    var updatedAt: String
    var studentName: String
    var studentNo: String

    var displayText: String {
        if let clean = cleanText, !clean.isEmpty { return clean }
        return rawText ?? ""
    }

    /// Text came from handwriting recognition, so its line breaks follow the paper, not the essay.
    var isOCRText: Bool { sourceType == "image" || sourceType == "both" }

    var statusLabel: String {
        switch status {
        case "pending": return "待录入"
        case "ocr_done": return "待批改"
        case "correcting": return "批改中"
        case "corrected": return "待复核"
        case "reviewed": return "已复核"
        case "archived": return "已归档"
        default: return status
        }
    }
}

struct BatchSubmissionItem: Codable {
    let filename: String
    let detectedName: String
    let status: String
    let reason: String
    let studentId: Int?
    let studentName: String
    let studentNo: String
    let submission: Submission?
}

struct BatchSubmissionResult: Codable {
    let total: Int
    let matched: Int
    let created: Int
    var replaced: Int? = nil
    let unmatched: Int
    let items: [BatchSubmissionItem]

    var replacedCount: Int { replaced ?? 0 }
}

struct ScoreItem: Codable, Equatable {
    var score: Double
    var max: Double
    var comment: String = ""
    var evidence: [String] = []
}

struct Annotation: Codable, Equatable, Identifiable {
    var id: Int?
    var sentenceId: String = ""
    var quote: String = ""
    var type: String = "其他"
    var severity: String = "suggestion"
    var problem: String = ""
    var suggestion: String = ""
    var revised: String = ""
    var source: String = "ai"
    var status: String = "pending"
    var localId: String?

    /// Stable identity for SwiftUI lists: server id when present, otherwise a generated local id.
    var rowId: String {
        if let id { return "id-\(id)" }
        if let localId, !localId.isEmpty { return "local-\(localId)" }
        return "tmp-\(quote)-\(type)"
    }

    enum CodingKeys: String, CodingKey {
        case id, sentenceId, quote, type, severity, problem, suggestion, revised, source, status
    }

    init(
        id: Int? = nil,
        sentenceId: String = "",
        quote: String = "",
        type: String = "其他",
        severity: String = "suggestion",
        problem: String = "",
        suggestion: String = "",
        revised: String = "",
        source: String = "ai",
        status: String = "pending",
        localId: String? = nil
    ) {
        self.id = id
        self.sentenceId = sentenceId
        self.quote = quote
        self.type = type
        self.severity = severity
        self.problem = problem
        self.suggestion = suggestion
        self.revised = revised
        self.source = source
        self.status = status
        self.localId = localId
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(Int.self, forKey: .id)
        sentenceId = try c.decodeIfPresent(String.self, forKey: .sentenceId) ?? ""
        quote = try c.decodeIfPresent(String.self, forKey: .quote) ?? ""
        type = try c.decodeIfPresent(String.self, forKey: .type) ?? "其他"
        severity = try c.decodeIfPresent(String.self, forKey: .severity) ?? "suggestion"
        problem = try c.decodeIfPresent(String.self, forKey: .problem) ?? ""
        suggestion = try c.decodeIfPresent(String.self, forKey: .suggestion) ?? ""
        revised = try c.decodeIfPresent(String.self, forKey: .revised) ?? ""
        source = try c.decodeIfPresent(String.self, forKey: .source) ?? "ai"
        status = try c.decodeIfPresent(String.self, forKey: .status) ?? "pending"
        localId = UUID().uuidString
    }
}

struct ResultContent: Codable, Equatable {
    var scores: [String: ScoreItem]
    var totalScore: Double
    var totalMax: Double
    var summary: String
    var strengths: [String]
    var improvements: [String]
    var nextSteps: String
}

func fmtCNY(_ value: Double?, digits: Int = 2) -> String {
    let n = value ?? 0
    return String(format: "¥%.\(digits)f", n)
}

struct TokenUsagePayload: Codable, Equatable {
    var promptTokens: Int?
    var completionTokens: Int?
    var totalTokens: Int?
    var provider: String?
    var costCny: Double?
    var quotaCharged: Bool?
    var billedTo: Int?

    var hasTokens: Bool { (totalTokens ?? 0) > 0 || (promptTokens ?? 0) > 0 || (completionTokens ?? 0) > 0 }
}

struct QuotaStatus: Codable, Equatable {
    let enabled: Bool
    let quotaCny: Double
    let customQuotaCny: Double?
    let defaultQuotaCny: Double
    let usedCny: Double
    let remainingCny: Double
    let exceeded: Bool
    let inputPriceCnyPerMillion: Double
    let outputPriceCnyPerMillion: Double

    var isExceeded: Bool { enabled && exceeded }
}

struct CorrectionResult: Codable, Equatable {
    var id: Int
    var submissionId: Int
    var version: Int
    var aiResult: ResultContent
    var teacherResult: ResultContent?
    var model: String
    var promptVersion: String
    var finalScore: Double?
    var reviewedBy: Int?
    var reviewedAt: String?
    var annotations: [Annotation]
    var tokenUsage: TokenUsagePayload? = nil

    var currentContent: ResultContent { teacherResult ?? aiResult }
    var isReviewed: Bool { teacherResult != nil }
}

struct JobStatus: Codable, Equatable {
    let id: Int
    let submissionId: Int
    let jobType: String
    var status: String
    var error: String?
    var retries: Int
    var startedAt: String?
    var finishedAt: String?
    var createdAt: String
}

struct ExportCreatePayload: Codable {
    let exportType: String
    let submissionId: Int?
    let taskId: Int?
}

struct ExportInfo: Codable, Equatable {
    let id: Int
    let exportType: String
    let submissionId: Int?
    let taskId: Int?
    let downloadUrl: String
    let createdAt: String
}

struct DimensionStat: Codable, Equatable, Identifiable {
    let key: String
    let name: String
    let avgScore: Double
    let avgPercent: Double
    var id: String { key }
}

struct TaskStats: Codable, Equatable {
    let taskId: Int
    let title: String
    let submissionCount: Int
    let reviewedCount: Int
    let scoredCount: Int
    let avgPercent: Double?
    let avgAiPercent: Double?
    let distribution: [String: Int]
    let dimensions: [DimensionStat]
    let annotationTypes: [String: Int]
}

struct ClassStatsTask: Codable, Equatable, Identifiable {
    let taskId: Int
    let title: String
    let submissionCount: Int
    let reviewedCount: Int
    let avgPercent: Double?
    var id: Int { taskId }
}

struct ClassStats: Codable, Equatable {
    let classId: Int
    let className: String
    let taskCount: Int
    let submissionCount: Int
    let reviewedCount: Int
    let scoredCount: Int
    let avgPercent: Double?
    let distribution: [String: Int]
    let dimensions: [DimensionStat]
    let annotationTypes: [String: Int]
    let tasks: [ClassStatsTask]
}

struct ReviewPayload: Codable {
    var annotations: [Annotation]
    var scores: [String: ScoreItem]
    var summary: String
    var strengths: [String]
    var improvements: [String]
    var nextSteps: String
}

struct LocalTask: Codable, Identifiable, Equatable {
    var id: Int
    var title: String
    var grade: String
    var genre: String
    var wordLimit: Int?
    var rubric: [RubricDimension]
    var createdAt: String

    var submissionCount: Int = 0
    var reviewedCount: Int = 0
}

// MARK: - Local workspace sync (direct / offline -> server)

struct SyncClassPayload: Codable {
    let clientId: Int
    let name: String
    let grade: String
}

struct SyncStudentPayload: Codable {
    let clientId: Int
    let classClientId: Int
    let studentNo: String
    let name: String
}

struct SyncTaskPayload: Codable {
    let clientId: Int
    let classClientId: Int
    let title: String
    let grade: String
    let genre: String
    let wordLimit: Int?
}

struct SyncResultPayload: Codable {
    let version: Int?
    let aiResult: ResultContent
    let teacherResult: ResultContent?
    let model: String
    let promptVersion: String
    let finalScore: Double?
    let reviewedAt: String?
    let annotations: [Annotation]
    let tokenUsage: TokenUsagePayload?
}

struct SyncSubmissionPayload: Codable {
    let clientId: Int
    let taskClientId: Int
    let studentClientId: Int
    let studentName: String
    let studentNo: String
    let sourceType: String
    let rawText: String?
    let ocrText: String?
    let cleanText: String?
    let status: String
    let result: SyncResultPayload?
}

struct SyncRequestPayload: Codable {
    let classes: [SyncClassPayload]
    let students: [SyncStudentPayload]
    let tasks: [SyncTaskPayload]
    let submissions: [SyncSubmissionPayload]

    var hasWork: Bool {
        !classes.isEmpty || !students.isEmpty || !tasks.isEmpty || !submissions.isEmpty
    }
}

struct SyncMappingItem: Codable, Equatable {
    let clientId: Int
    let serverId: Int
}

struct SyncSubmissionMappingItem: Codable, Equatable {
    let clientId: Int
    let serverId: Int
    let studentId: Int
    let imageCount: Int
}

struct SyncResponsePayload: Codable {
    let classes: [SyncMappingItem]
    let students: [SyncMappingItem]
    let tasks: [SyncMappingItem]
    let submissions: [SyncSubmissionMappingItem]
}
