import Foundation

struct AuthUser: Codable, Equatable {
    let id: Int
    let schoolId: Int
    let role: String
    let name: String
    let login: String
    var isAdmin: Bool { role == "admin" }
}

struct LoginResponse: Codable {
    let accessToken: String
    let refreshToken: String
    let tokenType: String
    let user: AuthUser
}

struct AdminUser: Codable, Identifiable, Hashable {
    let id: Int
    let schoolId: Int
    let role: String
    let name: String
    let login: String
    var status: String?
    var schoolName: String?
    var classCount: Int?
    var createdAt: String?
    var quotaCny: Double?
    var effectiveQuotaCny: Double?
    var usedCny: Double?
    var remainingCny: Double?

    var hasCustomQuota: Bool { quotaCny != nil }
    var effectiveQuota: Double { effectiveQuotaCny ?? 0 }
    var used: Double { usedCny ?? 0 }
    var remaining: Double { remainingCny ?? 0 }
}

struct Counts: Codable {
    let schools: Int
    let users: Int
    let activeUsers: Int
    let pendingUsers: Int
    let admins: Int
    let classes: Int
    let students: Int
    let tasks: Int
    let submissions: Int
    let results: Int
    let annotations: Int
    let jobs: Int
    let exports: Int
    let rubrics: Int
    let auditLogs: Int
}

struct StorageStats: Codable {
    let storageBytes: Int
    let storageFiles: Int
}

struct HealthInfo: Codable {
    let status: String
    let app: String
    let llmProvider: String
    let llmModel: String
    let ocrProvider: String
    let version: String
}

struct JSONValue: Codable {
    let raw: Any

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let value = try? container.decode(String.self) { raw = value }
        else if let value = try? container.decode(Bool.self) { raw = value }
        else if let value = try? container.decode(Int.self) { raw = value }
        else if let value = try? container.decode(Double.self) { raw = value }
        else if let value = try? container.decode([String: JSONValue].self) { raw = value.mapValues { $0.raw } }
        else if let value = try? container.decode([JSONValue].self) { raw = value.map { $0.raw } }
        else { raw = NSNull() }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        if let value = raw as? String { try container.encode(value) }
        else if let value = raw as? Bool { try container.encode(value) }
        else if let value = raw as? Int { try container.encode(value) }
        else if let value = raw as? Double { try container.encode(value) }
        else if let value = raw as? [String: Any] {
            try container.encode(value.mapValues { _ in JSONValue(raw: NSNull()) })
        } else if let value = raw as? [Any] {
            try container.encode(value.map { _ in JSONValue(raw: NSNull()) })
        } else {
            try container.encodeNil()
        }
    }

    init(raw: Any) { self.raw = raw }

    func compactText() -> String {
        if let value = raw as? [String: Any] {
            if JSONSerialization.isValidJSONObject(value),
               let data = try? JSONSerialization.data(withJSONObject: value, options: [.sortedKeys]),
               let text = String(data: data, encoding: .utf8) {
                return text
            }
            return "\(value)"
        }
        if raw is NSNull { return "{}" }
        return "\(raw)"
    }
}

struct AuditLog: Codable, Identifiable {
    let id: Int
    let userId: Int?
    let userName: String
    let action: String
    let target: String
    let detail: [String: JSONValue]
    let createdAt: String

    var detailText: String {
        let dict = detail.mapValues { $0.raw }
        guard JSONSerialization.isValidJSONObject(dict),
              let data = try? JSONSerialization.data(withJSONObject: dict, options: [.sortedKeys]),
              let text = String(data: data, encoding: .utf8),
              text != "{}" else {
            return "—"
        }
        return text
    }
}

struct OverviewResponse: Codable {
    let counts: Counts
    let storage: StorageStats
    let recentAudit: [AuditLog]
    let health: HealthInfo
}

struct AdminClass: Codable, Identifiable, Hashable {
    let id: Int
    let schoolId: Int
    let schoolName: String
    let name: String
    let grade: String
    let teacherId: Int
    let teacherName: String
    let studentCount: Int
    let taskCount: Int
    let submissionCount: Int
    let createdAt: String
}

struct ClassStudent: Codable, Identifiable, Hashable {
    let id: Int
    let classId: Int
    let studentNo: String
    let name: String
}

struct AdminTask: Codable, Identifiable, Hashable {
    let id: Int
    let classId: Int
    let className: String
    let schoolId: Int
    let schoolName: String
    let title: String
    let grade: String
    let genre: String
    let wordLimit: Int?
    let createdBy: Int
    let teacherName: String
    let submissionCount: Int
    let reviewedCount: Int
    let createdAt: String
}

struct AdminClassDetail: Codable {
    let klass: AdminClass
    let students: [ClassStudent]
    let tasks: [AdminTask]
}

struct AdminSubmission: Codable, Identifiable, Hashable {
    let id: Int
    let taskId: Int
    let taskTitle: String
    let classId: Int
    let className: String
    let schoolName: String
    let studentId: Int
    let studentName: String
    let sourceType: String
    let status: String
    let createdAt: String
    let updatedAt: String
}

struct AdminRubric: Codable, Identifiable, Hashable {
    let id: Int
    let schoolId: Int?
    let schoolName: String
    let name: String
    let grade: String
    let genre: String
    let dimensionCount: Int
    let isDefault: Bool
    let createdAt: String
}

struct AdminExport: Codable, Identifiable, Hashable {
    let id: Int
    let schoolId: Int
    let schoolName: String
    let exportType: String
    let submissionId: Int?
    let taskId: Int?
    let createdBy: Int
    let createdByName: String
    let fileKey: String
    let fileExists: Bool
    let createdAt: String
}

struct AdminLlmConfig: Codable {
    let provider: String
    let baseUrl: String
    let model: String
    let timeoutSec: Int
    let ocrProvider: String
    let apiKeyConfigured: Bool
    let apiKeyMasked: String
    let updatedAt: String?
}

struct LlmTestResponse: Codable {
    let ok: Bool
    let provider: String?
    let model: String?
    let latencyMs: Int?
    let message: String?
    let reply: String?
}

struct AdminServerConfig: Codable {
    let appName: String
    let corsOrigins: String
    let maxUploadMb: Int
    let accessTokenMinutes: Int
    let refreshTokenDays: Int
    let registrationRequireApproval: Bool
    let version: String
    let databaseUrl: String
    let storageDir: String
    let storageBytes: Int
    let storageFiles: Int
    let uploadTunnelUrl: String?
    let updatedAt: String?
}

struct ClearDataResponse: Codable {
    let cleared: String
    let count: Int
}

struct AdminQuotaConfig: Codable {
    let enabled: Bool
    let defaultQuotaCny: Double
    let inputPriceCnyPerMillion: Double
    let outputPriceCnyPerMillion: Double
    let totalUsedCny: Double
    let updatedAt: String?
}

struct AdminQuotaUsage: Codable, Identifiable, Hashable {
    let id: Int
    let userId: Int
    let userName: String
    let userLogin: String
    let submissionId: Int?
    let resultId: Int?
    let source: String
    let model: String
    let promptTokens: Int
    let completionTokens: Int
    let totalTokens: Int
    let costCny: Double
    let createdAt: String
}
