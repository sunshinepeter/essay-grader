import Foundation

struct APIError: LocalizedError {
    let statusCode: Int
    let message: String
    var errorDescription: String? { message.isEmpty ? "请求失败（HTTP \(statusCode)）" : message }
}

private struct AnyEncodable: Encodable {
    let value: Encodable
    func encode(to encoder: Encoder) throws {
        try value.encode(to: encoder)
    }
}

struct UploadFilePart {
    let filename: String
    let data: Data
    let mimeType: String
}

@MainActor
final class APIClient {
    var baseURL: String
    private var accessToken: String?
    private var refreshToken: String?
    private let session: URLSession
    private let decoder: JSONDecoder
    private let encoder: JSONEncoder

    var onTokensRefreshed: ((String, String) -> Void)?
    var onUnauthorized: (() -> Void)?

    init(baseURL: String = AppConfig.defaultServerURL) {
        self.baseURL = baseURL
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 120
        cfg.timeoutIntervalForResource = 900
        cfg.waitsForConnectivity = false
        self.session = URLSession(configuration: cfg)

        let dec = JSONDecoder()
        dec.keyDecodingStrategy = .convertFromSnakeCase
        self.decoder = dec

        let enc = JSONEncoder()
        enc.keyEncodingStrategy = .convertToSnakeCase
        self.encoder = enc
    }

    func setTokens(access: String?, refresh: String?) {
        accessToken = access
        refreshToken = refresh
    }

    private func normalized(_ url: String) -> String {
        var b = url.trimmingCharacters(in: .whitespacesAndNewlines)
        while b.hasSuffix("/") { b.removeLast() }
        return b
    }

    var normalizedBaseURL: String { normalized(baseURL) }

    // MARK: - Core transport

    private func buildURL(_ path: String, query: [URLQueryItem] = [], base: String? = nil) throws -> URL {
        guard var comps = URLComponents(string: normalized(base ?? baseURL) + path) else {
            throw APIError(statusCode: 0, message: "服务器地址格式不正确")
        }
        if !query.isEmpty { comps.queryItems = query }
        guard let url = comps.url else {
            throw APIError(statusCode: 0, message: "服务器地址格式不正确")
        }
        return url
    }

    private func decodeDetail(_ data: Data) -> String {
        struct DetailBody: Decodable { let detail: String }
        if let body = try? JSONDecoder().decode(DetailBody.self, from: data), !body.detail.isEmpty {
            return body.detail
        }
        return ""
    }

    private func rawRequest(
        _ method: String,
        _ path: String,
        query: [URLQueryItem] = [],
        bodyData: Data? = nil,
        contentType: String? = nil,
        requiresAuth: Bool = true,
        retryOn401: Bool = true,
        timeout: TimeInterval = 120,
        baseOverride: String? = nil
    ) async throws -> Data {
        let url = try buildURL(path, query: query, base: baseOverride)
        var req = URLRequest(url: url)
        req.httpMethod = method
        req.timeoutInterval = timeout
        if let contentType {
            req.setValue(contentType, forHTTPHeaderField: "Content-Type")
        } else if bodyData != nil {
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        if requiresAuth, let token = accessToken {
            req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        req.httpBody = bodyData

        var data = Data()
        var response: URLResponse?
        var attempt = 0
        let transientCodes: Set<URLError.Code> = [.timedOut, .cannotConnectToHost, .networkConnectionLost, .dnsLookupFailed, .notConnectedToInternet]
        let maxRetries = method == "GET" ? 2 : 0
        while true {
            do {
                (data, response) = try await session.data(for: req)
                break
            } catch let e as URLError {
                if attempt < maxRetries, transientCodes.contains(e.code) {
                    attempt += 1
                    try? await Task.sleep(nanoseconds: UInt64(attempt) * 1_000_000_000)
                    continue
                }
                throw APIError(statusCode: -1, message: "无法连接服务器：\(e.localizedDescription)")
            } catch {
                throw APIError(statusCode: -1, message: "网络错误：\(error.localizedDescription)")
            }
        }
        guard let http = response as? HTTPURLResponse else {
            throw APIError(statusCode: 0, message: "网络响应异常")
        }
        if http.statusCode == 401, requiresAuth, retryOn401, refreshToken != nil {
            do {
                try await performRefresh()
                return try await rawRequest(
                    method, path, query: query, bodyData: bodyData,
                    contentType: contentType, requiresAuth: requiresAuth, retryOn401: false, timeout: timeout,
                    baseOverride: baseOverride
                )
            } catch {
                onUnauthorized?()
                throw APIError(statusCode: 401, message: "登录已过期，请重新登录")
            }
        }
        if (200..<300).contains(http.statusCode) {
            return data
        }
        let detail = decodeDetail(data)
        if http.statusCode == 401 {
            throw APIError(statusCode: 401, message: detail.isEmpty ? "未登录或登录已过期" : detail)
        }
        throw APIError(statusCode: http.statusCode, message: detail.isEmpty ? "请求失败（HTTP \(http.statusCode)）" : detail)
    }

    private func request<T: Decodable>(_ method: String, _ path: String, query: [URLQueryItem] = [], body: Encodable? = nil) async throws -> T {
        var bodyData: Data?
        if let body {
            bodyData = try encoder.encode(AnyEncodable(value: body))
        }
        let data = try await rawRequest(method, path, query: query, bodyData: bodyData)
        do {
            return try decoder.decode(T.self, from: data)
        } catch {
            throw APIError(statusCode: 0, message: "响应解析失败：\(error.localizedDescription)")
        }
    }

    private func performRefresh() async throws {
        guard let rt = refreshToken else { throw APIError(statusCode: 401, message: "缺少刷新令牌") }
        let url = try buildURL("/api/auth/refresh")
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = 30
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try encoder.encode(RefreshPayload(refreshToken: rt))
        let (data, response) = try await session.data(for: req)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw APIError(statusCode: 401, message: "刷新登录失败")
        }
        let token = try decoder.decode(TokenResponse.self, from: data)
        accessToken = token.accessToken
        refreshToken = token.refreshToken
        onTokensRefreshed?(token.accessToken, token.refreshToken)
    }

    // MARK: - Health & auth

    func checkHealth() async -> Bool {
        do {
            _ = try await rawRequest("GET", "/api/health", requiresAuth: false, retryOn401: false, timeout: 15)
            return true
        } catch {
            return false
        }
    }

    func login(login: String, password: String) async throws -> TokenResponse {
        let token: TokenResponse = try await request("POST", "/api/auth/login", body: LoginPayload(login: login, password: password))
        accessToken = token.accessToken
        refreshToken = token.refreshToken
        return token
    }

    func register(name: String, login: String, password: String, schoolName: String) async throws -> RegisterResponse {
        let payload = RegisterPayload(name: name, login: login, password: password, schoolName: schoolName)
        let result: RegisterResponse = try await request("POST", "/api/auth/register", body: payload)
        if let access = result.accessToken, let refresh = result.refreshToken {
            accessToken = access
            refreshToken = refresh
        }
        return result
    }

    func me() async throws -> User {
        try await request("GET", "/api/auth/me")
    }

    func quotaStatus() async throws -> QuotaStatus {
        try await request("GET", "/api/quota/me")
    }

    // MARK: - Classes & students

    func listClasses() async throws -> [ClassInfo] {
        try await request("GET", "/api/classes")
    }

    func createClass(name: String, grade: String) async throws -> ClassInfo {
        try await request("POST", "/api/classes", body: ClassCreatePayload(name: name, grade: grade))
    }

    func deleteClass(classId: Int) async throws {
        _ = try await rawRequest("DELETE", "/api/classes/\(classId)")
    }

    func listStudents(classId: Int) async throws -> [Student] {
        try await request("GET", "/api/classes/\(classId)/students")
    }

    func addStudent(classId: Int, studentNo: String, name: String) async throws -> Student {
        try await request("POST", "/api/classes/\(classId)/students", body: StudentCreatePayload(studentNo: studentNo, name: name))
    }

    func deleteStudent(classId: Int, studentId: Int) async throws {
        _ = try await rawRequest("DELETE", "/api/classes/\(classId)/students/\(studentId)")
    }

    func importStudentsCSV(classId: Int, filename: String, data: Data) async throws -> ImportResult {
        let boundary = "----EssayGrader\(UUID().uuidString)"
        var body = Data()
        func append(_ s: String) { body.append(Data(s.utf8)) }
        append("--\(boundary)\r\n")
        append("Content-Disposition: form-data; name=\"file\"; filename=\"\(filename)\"\r\n")
        append("Content-Type: text/csv\r\n\r\n")
        body.append(data)
        append("\r\n--\(boundary)--\r\n")
        let respData = try await rawRequest(
            "POST", "/api/classes/\(classId)/students/import",
            bodyData: body, contentType: "multipart/form-data; boundary=\(boundary)"
        )
        return try decoder.decode(ImportResult.self, from: respData)
    }

    // MARK: - Rubrics & tasks

    func listRubrics() async throws -> [Rubric] {
        try await request("GET", "/api/rubrics")
    }

    func listTasks(classId: Int?) async throws -> [EssayTask] {
        var query: [URLQueryItem] = []
        if let classId { query.append(URLQueryItem(name: "class_id", value: String(classId))) }
        return try await request("GET", "/api/tasks", query: query)
    }

    func createTask(classId: Int, title: String, grade: String, genre: String, wordLimit: Int?, rubricId: Int? = nil) async throws -> EssayTask {
        try await request("POST", "/api/tasks", body: TaskCreatePayload(classId: classId, title: title, grade: grade, genre: genre, wordLimit: wordLimit, rubricId: rubricId))
    }

    func getTask(taskId: Int) async throws -> EssayTask {
        try await request("GET", "/api/tasks/\(taskId)")
    }

    func deleteTask(taskId: Int) async throws {
        _ = try await rawRequest("DELETE", "/api/tasks/\(taskId)")
    }

    // MARK: - Submissions

    func listTaskSubmissions(taskId: Int) async throws -> [Submission] {
        try await request("GET", "/api/tasks/\(taskId)/submissions")
    }

    func getSubmission(submissionId: Int) async throws -> Submission {
        try await request("GET", "/api/submissions/\(submissionId)")
    }

    func createSubmission(taskId: Int, studentId: Int, text: String) async throws -> Submission {
        try await request("POST", "/api/submissions", body: SubmissionCreatePayload(taskId: taskId, studentId: studentId, text: text))
    }

    func updateSubmissionText(submissionId: Int, text: String) async throws -> Submission {
        try await request("PATCH", "/api/submissions/\(submissionId)", body: SubmissionTextPayload(text: text))
    }

    private func fetchUploadBase() async -> String? {
        struct UploadEndpoint: Decodable { let baseUrl: String? }
        guard let resp: UploadEndpoint = try? await request("GET", "/api/uploads/endpoint"),
              let raw = resp.baseUrl?.trimmingCharacters(in: .whitespacesAndNewlines),
              raw.hasPrefix("https://"), !raw.isEmpty else { return nil }
        return raw
    }

    /// Image payloads exceed the main tunnel's request-body limit, so uploads target the secondary tunnel base URL.
    private func uploadRawRequest(_ path: String, bodyData: Data, contentType: String, timeout: TimeInterval) async throws -> Data {
        var lastError: Error?
        for attempt in 0..<2 {
            let base = await fetchUploadBase()
            do {
                return try await rawRequest("POST", path, bodyData: bodyData, contentType: contentType, timeout: timeout, baseOverride: base)
            } catch let e as APIError where e.statusCode == -1 || e.statusCode == 0 || (500..<600).contains(e.statusCode) {
                lastError = e
                if attempt == 0 { try? await Task.sleep(nanoseconds: 3_000_000_000) }
            }
        }
        throw lastError ?? APIError(statusCode: -1, message: "图片上传失败")
    }

    func uploadImage(submissionId: Int, filename: String, data: Data, mimeType: String) async throws -> Submission {
        let boundary = "----EssayGrader\(UUID().uuidString)"
        var body = Data()
        func append(_ s: String) { body.append(Data(s.utf8)) }
        append("--\(boundary)\r\n")
        append("Content-Disposition: form-data; name=\"file\"; filename=\"\(filename)\"\r\n")
        append("Content-Type: \(mimeType)\r\n\r\n")
        body.append(data)
        append("\r\n--\(boundary)--\r\n")
        let respData = try await uploadRawRequest(
            "/api/submissions/\(submissionId)/images",
            bodyData: body, contentType: "multipart/form-data; boundary=\(boundary)", timeout: 300
        )
        return try decoder.decode(Submission.self, from: respData)
    }

    /// Upload multiple handwritten essay photos in one request; the server matches students by name using locally OCR'd texts.
    func batchUploadImages(taskId: Int, files: [UploadFilePart], localTexts: [String]? = nil) async throws -> BatchSubmissionResult {
        let boundary = "----EssayGrader\(UUID().uuidString)"
        var body = Data()
        func append(_ s: String) { body.append(Data(s.utf8)) }
        if let localTexts, let json = try? encoder.encode(localTexts), let jsonString = String(data: json, encoding: .utf8) {
            append("--\(boundary)\r\n")
            append("Content-Disposition: form-data; name=\"local_texts\"\r\n")
            append("Content-Type: application/json\r\n\r\n")
            append(jsonString)
            append("\r\n")
        }
        for file in files {
            append("--\(boundary)\r\n")
            append("Content-Disposition: form-data; name=\"files\"; filename=\"\(file.filename)\"\r\n")
            append("Content-Type: \(file.mimeType)\r\n\r\n")
            body.append(file.data)
            append("\r\n")
        }
        append("--\(boundary)--\r\n")
        let respData = try await uploadRawRequest(
            "/api/tasks/\(taskId)/submissions/batch",
            bodyData: body, contentType: "multipart/form-data; boundary=\(boundary)", timeout: 600
        )
        return try decoder.decode(BatchSubmissionResult.self, from: respData)
    }

    func runOCR(submissionId: Int) async throws -> Submission {
        try await request("POST", "/api/submissions/\(submissionId)/ocr")
    }

    func deleteSubmission(submissionId: Int) async throws {
        _ = try await rawRequest("DELETE", "/api/submissions/\(submissionId)")
    }

    func fetchSubmissionImage(submissionId: Int, index: Int) async throws -> Data {
        try await rawRequest("GET", "/api/submissions/\(submissionId)/images/\(index)", timeout: 120)
    }

    // MARK: - Corrections & review

    func startCorrection(submissionId: Int) async throws -> JobStatus {
        try await request("POST", "/api/submissions/\(submissionId)/correct")
    }

    func getJob(jobId: Int) async throws -> JobStatus {
        try await request("GET", "/api/jobs/\(jobId)")
    }

    func waitForJob(jobId: Int, timeout: TimeInterval = 120) async throws -> JobStatus {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            let job = try await getJob(jobId: jobId)
            if job.status == "succeeded" || job.status == "failed" {
                return job
            }
            try? await Task.sleep(nanoseconds: 500_000_000)
        }
        throw APIError(statusCode: 0, message: "批改任务超时，请稍后重试")
    }

    func getResult(submissionId: Int) async throws -> CorrectionResult {
        try await request("GET", "/api/submissions/\(submissionId)/result")
    }

    func listTaskResults(taskId: Int) async throws -> [CorrectionResult] {
        try await request("GET", "/api/tasks/\(taskId)/results")
    }

    func review(submissionId: Int, payload: ReviewPayload) async throws -> CorrectionResult {
        try await request("PATCH", "/api/submissions/\(submissionId)/review", body: payload)
    }

    // MARK: - Local workspace sync

    func syncLocal(_ payload: SyncRequestPayload) async throws -> SyncResponsePayload {
        try await request("POST", "/api/sync", body: payload)
    }

    // MARK: - Exports

    func createExport(exportType: String, submissionId: Int?, taskId: Int?) async throws -> ExportInfo {
        try await request("POST", "/api/exports", body: ExportCreatePayload(exportType: exportType, submissionId: submissionId, taskId: taskId))
    }

    func downloadExport(downloadUrl: String) async throws -> Data {
        try await rawRequest("GET", downloadUrl)
    }

    // MARK: - Stats

    func taskStats(taskId: Int) async throws -> TaskStats {
        try await request("GET", "/api/stats/tasks/\(taskId)")
    }

    func classStats(classId: Int) async throws -> ClassStats {
        try await request("GET", "/api/stats/classes/\(classId)")
    }
}
