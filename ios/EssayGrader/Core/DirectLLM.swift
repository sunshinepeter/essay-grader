import Foundation

struct DirectCorrectionOutcome {
    let content: ResultContent
    let annotations: [Annotation]
    let model: String
    let degraded: Bool
    let usage: TokenUsagePayload?
}

struct DirectConnectionTest {
    let reply: String
    let latencyMs: Int
}

enum DirectLLMError: LocalizedError {
    case notConfigured
    case invalidURL
    case emptyText
    case network(String)
    case http(Int, String)
    case invalidResponse(String)
    case emptyOutput

    var errorDescription: String? {
        switch self {
        case .notConfigured: return "尚未配置大模型（Base URL / API Key / 模型名称）"
        case .invalidURL: return "大模型 Base URL 格式不正确"
        case .emptyText: return "作文文本为空，无法批改"
        case .network(let msg): return "无法连接大模型服务：\(msg)"
        case .http(let code, let msg): return msg.isEmpty ? "大模型返回错误（HTTP \(code)）" : "大模型返回错误（HTTP \(code)）：\(msg)"
        case .invalidResponse(let msg): return "大模型响应解析失败：\(msg)"
        case .emptyOutput: return "大模型未返回批改内容"
        }
    }
}

/// Client-side correction pipeline that talks straight to an OpenAI-compatible chat API.
/// Prompt, vocabulary and validation rules come from shared/ai-contract.json, the same file the server loads.
struct DirectLLMClient {
    let config: LLMConfig
    private let session: URLSession

    private static var contract: AIContract { AIContractStore.shared }

    static var promptVersion: String { contract.promptVersion }
    static var annotationTypes: [String] { contract.annotationTypes }
    static var validSeverities: Set<String> { Set(contract.severities) }
    static var handwritingKey: String { contract.handwritingDimensionKey }
    static var systemPrompt: String { contract.systemPrompt }
    static var trailingPunct: Set<Character> { Set(contract.quoteMatching.trailingPunct) }

    static var defaultDimensions: [RubricDimension] {
        contract.defaultDimensions.map {
            RubricDimension(
                key: $0.key,
                name: $0.name,
                maxScore: $0.maxScore,
                weight: $0.weight ?? 1.0,
                description: $0.description
            )
        }
    }

    init(config: LLMConfig) {
        self.config = config
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 120
        cfg.timeoutIntervalForResource = 180
        cfg.waitsForConnectivity = false
        self.session = URLSession(configuration: cfg)
    }

    // MARK: - Public API

    func testConnection() async throws -> DirectConnectionTest {
        let messages: [[String: Any]] = [["role": "user", "content": "请只回复：OK"]]
        let started = Date()
        let (content, _) = try await postChat(messages: messages, temperature: 0, jsonMode: false)
        let latencyMs = max(0, Int((Date().timeIntervalSince(started) * 1000).rounded()))
        return DirectConnectionTest(
            reply: content.trimmingCharacters(in: .whitespacesAndNewlines),
            latencyMs: latencyMs
        )
    }

    func correct(
        text rawText: String,
        title: String,
        grade: String,
        genre: String,
        wordLimit: Int?,
        dimensions: [RubricDimension]
    ) async throws -> DirectCorrectionOutcome {
        let contract = AIContractStore.shared
        let text = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { throw DirectLLMError.emptyText }
        let dims = dimensions.isEmpty ? Self.defaultDimensions : dimensions
        let textDims = dims.filter { $0.key != contract.handwritingDimensionKey }
        let sentences = Self.buildSentences(text)
        let prompt = Self.buildUserPrompt(
            text: text, sentences: sentences, dimensions: textDims,
            title: title, grade: grade, genre: genre, wordLimit: wordLimit
        )
        let baseMessages: [[String: Any]] = [
            ["role": "system", "content": contract.systemPrompt],
            ["role": "user", "content": prompt],
        ]
        let modelName = config.model.trimmingCharacters(in: .whitespacesAndNewlines)

        var usageTotals = (prompt: 0, completion: 0, total: 0)

        func accumulate(_ usage: TokenUsagePayload?) {
            guard let usage else { return }
            usageTotals.prompt += usage.promptTokens ?? 0
            usageTotals.completion += usage.completionTokens ?? 0
            usageTotals.total += usage.totalTokens ?? ((usage.promptTokens ?? 0) + (usage.completionTokens ?? 0))
        }

        func aggregatedUsage() -> TokenUsagePayload? {
            guard usageTotals.total > 0 else { return nil }
            return TokenUsagePayload(
                promptTokens: usageTotals.prompt,
                completionTokens: usageTotals.completion,
                totalTokens: usageTotals.total,
                provider: modelName
            )
        }

        var lastParseError: DirectLLMError?
        let maxAttempts = 1 + max(0, contract.llm.maxParseRetries)
        for _ in 0..<maxAttempts {
            do {
                let (raw, usage) = try await postChat(messages: baseMessages, temperature: contract.llm.temperature, jsonMode: true)
                accumulate(usage)
                let obj = try Self.parseJSONObject(raw)
                let (content, annotations) = Self.validateOutput(obj, text: text, dimensions: textDims)
                return DirectCorrectionOutcome(
                    content: content,
                    annotations: annotations,
                    model: modelName,
                    degraded: false,
                    usage: aggregatedUsage()
                )
            } catch let e as DirectLLMError where Self.isParseFailure(e) {
                lastParseError = e
            }
        }

        if contract.llm.degradeToScoresAndSummary {
            var degradedMessages = baseMessages
            degradedMessages.append(["role": "user", "content": contract.llm.degradedInstruction])
            do {
                let (raw, usage) = try await postChat(messages: degradedMessages, temperature: contract.llm.temperature, jsonMode: true)
                accumulate(usage)
                let obj = try Self.parseJSONObject(raw)
                let (content, _) = Self.validateOutput(obj, text: text, dimensions: textDims)
                return DirectCorrectionOutcome(
                    content: content,
                    annotations: [],
                    model: modelName,
                    degraded: true,
                    usage: aggregatedUsage()
                )
            } catch let e as DirectLLMError where Self.isParseFailure(e) {
                throw lastParseError ?? e
            }
        }
        throw lastParseError ?? DirectLLMError.invalidResponse("输出不是合法 JSON")
    }

    private static func isParseFailure(_ error: DirectLLMError) -> Bool {
        switch error {
        case .invalidResponse, .emptyOutput: return true
        default: return false
        }
    }

    // MARK: - Transport

    private func endpoint() throws -> URL {
        var base = config.baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        while base.hasSuffix("/") { base.removeLast() }
        guard !base.isEmpty, let url = URL(string: base + "/chat/completions"), url.scheme != nil, url.host != nil else {
            throw DirectLLMError.invalidURL
        }
        return url
    }

    private func postChat(messages: [[String: Any]], temperature: Double, jsonMode: Bool) async throws -> (content: String, usage: TokenUsagePayload?) {
        let apiKey = config.apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        let model = config.model.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !apiKey.isEmpty, !model.isEmpty else { throw DirectLLMError.notConfigured }
        let url = try endpoint()

        func makeBody(jsonMode: Bool) -> Data {
            var body: [String: Any] = [
                "model": model,
                "temperature": temperature,
                "messages": messages,
            ]
            if jsonMode { body["response_format"] = ["type": "json_object"] }
            return (try? JSONSerialization.data(withJSONObject: body)) ?? Data()
        }

        func send(jsonMode: Bool) async throws -> (status: Int, data: Data) {
            var req = URLRequest(url: url)
            req.httpMethod = "POST"
            req.timeoutInterval = 120
            req.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = makeBody(jsonMode: jsonMode)
            do {
                let (data, response) = try await session.data(for: req)
                guard let http = response as? HTTPURLResponse else {
                    throw DirectLLMError.invalidResponse("网络响应异常")
                }
                return (http.statusCode, data)
            } catch let e as DirectLLMError {
                throw e
            } catch let e as URLError {
                throw DirectLLMError.network(e.localizedDescription)
            } catch {
                throw DirectLLMError.network(error.localizedDescription)
            }
        }

        var (status, data) = try await send(jsonMode: jsonMode)
        if jsonMode, status == 400 || status == 422 {
            // Some compatible providers reject response_format; retry without it and rely on the prompt.
            (status, data) = try await send(jsonMode: false)
        }
        guard (200..<300).contains(status) else {
            throw DirectLLMError.http(status, Self.errorMessage(from: data))
        }
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let choices = obj["choices"] as? [[String: Any]],
              let message = choices.first?["message"] as? [String: Any] else {
            throw DirectLLMError.invalidResponse("缺少 choices 字段")
        }
        let usage = Self.parseUsage(from: obj, provider: model)
        if let content = message["content"] as? String {
            return (content, usage)
        }
        if let parts = message["content"] as? [[String: Any]] {
            return (parts.compactMap { $0["text"] as? String }.joined(), usage)
        }
        throw DirectLLMError.emptyOutput
    }

    private static func intValue(_ raw: Any?) -> Int {
        if let n = raw as? NSNumber { return max(0, n.intValue) }
        if let s = raw as? String, let d = Double(s) { return max(0, Int(d)) }
        return 0
    }

    private static func parseUsage(from obj: [String: Any], provider: String) -> TokenUsagePayload? {
        guard let usage = obj["usage"] as? [String: Any] else { return nil }
        let prompt = intValue(usage["prompt_tokens"] ?? usage["input_tokens"])
        let completion = intValue(usage["completion_tokens"] ?? usage["output_tokens"])
        var total = intValue(usage["total_tokens"])
        if total <= 0 { total = prompt + completion }
        guard total > 0 else { return nil }
        return TokenUsagePayload(
            promptTokens: prompt,
            completionTokens: completion,
            totalTokens: total,
            provider: provider
        )
    }

    private static func errorMessage(from data: Data) -> String {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines).prefix(300).description ?? ""
        }
        if let err = obj["error"] as? [String: Any], let msg = err["message"] as? String, !msg.isEmpty {
            return msg
        }
        if let err = obj["error"] as? String, !err.isEmpty { return err }
        if let detail = obj["detail"] as? String, !detail.isEmpty { return detail }
        if let msg = obj["message"] as? String, !msg.isEmpty { return msg }
        return ""
    }

    // MARK: - Prompt & parsing

    static func renderTemplate(_ template: String, values: [String: String]) -> String {
        var out = ""
        var rest = template[...]
        while let open = rest.firstIndex(of: "{"), let close = rest[open...].firstIndex(of: "}") {
            out += rest[rest.startIndex..<open]
            let key = String(rest[rest.index(after: open)..<close])
            if let value = values[key] {
                out += value
            } else {
                out += "{\(key)}"
            }
            rest = rest[rest.index(after: close)...]
        }
        out += rest
        return out
    }

    private static func formatNumber(_ v: Double) -> String {
        if v == v.rounded() { return String(Int(v)) }
        return String(format: "%.1f", v)
    }

    static func buildUserPrompt(
        text: String,
        sentences: [(id: String, text: String)],
        dimensions: [RubricDimension],
        title: String,
        grade: String,
        genre: String,
        wordLimit: Int?
    ) -> String {
        let wordLimitLine: String
        if let wordLimit, wordLimit > 0 {
            wordLimitLine = "字数要求：约 \(wordLimit) 字\n"
        } else {
            wordLimitLine = ""
        }
        let dimensionLines = dimensions
            .map { "- \($0.key) / \($0.name) / \(formatNumber($0.maxScore)) / \($0.description)" }
            .joined(separator: "\n")
        let sentenceLines = sentences
            .map { "[\($0.id)] \($0.text)" }
            .joined(separator: "\n")
        return renderTemplate(contract.userPromptTemplate, values: [
            "title": title.isEmpty ? "（未提供）" : title,
            "grade": grade.isEmpty ? "（未提供）" : grade,
            "genre": genre.isEmpty ? "（未提供）" : genre,
            "word_limit_line": wordLimitLine,
            "dimension_lines": dimensionLines,
            "sentence_lines": sentenceLines,
            "text": text,
        ])
    }

    static func stripCodeFence(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("```") else { return trimmed }
        let afterOpen = trimmed.dropFirst(3)
        var inner: String
        if let close = afterOpen.range(of: "```", options: .backwards) {
            inner = String(afterOpen[afterOpen.startIndex..<close.lowerBound])
        } else {
            inner = String(afterOpen)
        }
        inner = inner.trimmingCharacters(in: .whitespacesAndNewlines)
        if inner.lowercased().hasPrefix("json") {
            inner = String(inner.dropFirst(4)).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return inner
    }

    static func parseJSONObject(_ raw: String) throws -> [String: Any] {
        let cleaned = stripCodeFence(raw)
        if let obj = try? JSONSerialization.jsonObject(with: Data(cleaned.utf8)) as? [String: Any] {
            return obj
        }
        if let start = cleaned.firstIndex(of: "{"), let end = cleaned.lastIndex(of: "}"), start < end {
            let sub = String(cleaned[start...end])
            if let obj = try? JSONSerialization.jsonObject(with: Data(sub.utf8)) as? [String: Any] {
                return obj
            }
        }
        throw DirectLLMError.invalidResponse("输出不是合法 JSON")
    }

    // MARK: - Validation (driven by shared/ai-contract.json, same rules as server/app/ai/validation.py)

    private static func normalizeWS(_ s: String) -> String {
        s.components(separatedBy: .whitespacesAndNewlines).joined()
    }

    static func quoteMatches(_ quote: String, in text: String) -> Bool {
        let q = normalizeWS(quote)
        if q.isEmpty { return false }
        let t = normalizeWS(text)
        if t.contains(q) { return true }
        var stripped = q
        while let last = stripped.last, trailingPunct.contains(last) { stripped.removeLast() }
        return !stripped.isEmpty && t.contains(stripped)
    }

    static func buildSentences(_ text: String) -> [(id: String, text: String)] {
        let c = AIContractStore.shared
        var out: [(id: String, text: String)] = []
        let paragraphs = text
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard let regex = try? NSRegularExpression(pattern: c.sentenceSplit.regex) else { return out }
        for (pi, para) in paragraphs.enumerated() {
            let ns = para as NSString
            let matches = regex.matches(in: para, range: NSRange(location: 0, length: ns.length))
            let parts = matches
                .map { ns.substring(with: $0.range).trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            for (si, sent) in parts.enumerated() {
                let sid = renderTemplate(c.sentenceSplit.idFormat, values: [
                    "paragraph": String(pi + 1),
                    "sentence": String(si + 1),
                ])
                out.append((sid, sent))
            }
        }
        return out
    }

    private static func stringify(_ value: Any?) -> String {
        guard let value else { return "" }
        if let s = value as? String { return s }
        if let n = value as? NSNumber { return n.stringValue }
        return ""
    }

    private static func camelKey(_ key: String) -> String {
        let parts = key.split(separator: "_")
        guard let first = parts.first else { return key }
        return String(first) + parts.dropFirst().map { String($0.prefix(1)).uppercased() + $0.dropFirst().lowercased() }.joined()
    }

    private static func roundToStep(_ value: Double, step: Double) -> Double {
        guard step > 0 else { return value }
        return ((value / step).rounded(.toNearestOrAwayFromZero) * step * 10).rounded() / 10
    }

    static func validateScores(_ rawScores: Any?, dimensions: [RubricDimension]) -> [String: ScoreItem] {
        let scoring = contract.scoring
        var result: [String: ScoreItem] = [:]
        let raw = rawScores as? [String: Any] ?? [:]
        for d in dimensions {
            let maxScore = d.maxScore
            let item = (raw[d.key] as? [String: Any]) ?? (raw[camelKey(d.key)] as? [String: Any]) ?? [:]
            var score = (maxScore * scoring.defaultRatio * 10).rounded() / 10
            if let v = item["score"] {
                if let n = v as? NSNumber {
                    score = n.doubleValue
                } else if let s = v as? String, let parsed = Double(s.trimmingCharacters(in: .whitespacesAndNewlines)) {
                    score = parsed
                }
            }
            score = max(scoring.minScore, min(maxScore, roundToStep(score, step: scoring.step)))
            var evidence: [String] = []
            if let arr = item["evidence"] as? [Any] {
                evidence = arr.prefix(scoring.evidenceMax).map { stringify($0) }
            }
            result[d.key] = ScoreItem(score: score, max: maxScore, comment: stringify(item["comment"]), evidence: evidence)
        }
        return result
    }

    static func validateAnnotations(_ rawAnnotations: Any?, text: String, sentenceIds: Set<String>) -> [Annotation] {
        let c = AIContractStore.shared
        guard let list = rawAnnotations as? [Any] else { return [] }
        var valid: [Annotation] = []
        for case let item as [String: Any] in list {
            let quote = stringify(item["quote"]).trimmingCharacters(in: .whitespacesAndNewlines)
            if !quoteMatches(quote, in: text) { continue }
            var sev = stringify(item["severity"])
            if sev.isEmpty { sev = c.defaultSeverity }
            if !c.severities.contains(sev) { sev = c.defaultSeverity }
            var atype = stringify(item["type"])
            if atype.isEmpty { atype = c.defaultAnnotationType }
            if !c.annotationTypes.contains(atype) { atype = c.defaultAnnotationType }
            var sid = stringify(item["sentence_id"])
            if !sentenceIds.contains(sid) { sid = "" }
            valid.append(Annotation(
                sentenceId: sid,
                quote: quote,
                type: atype,
                severity: sev,
                problem: stringify(item["problem"]),
                suggestion: stringify(item["suggestion"]),
                revised: stringify(item["revised"]),
                source: "ai",
                status: "pending"
            ))
        }
        return valid
    }

    static func validateOutput(_ ai: [String: Any], text: String, dimensions: [RubricDimension]) -> (ResultContent, [Annotation]) {
        let c = AIContractStore.shared
        let sentences = buildSentences(text)
        let ids = Set(sentences.map { $0.id })
        let annotations = validateAnnotations(ai["annotations"], text: text, sentenceIds: ids)
        let scores = validateScores(ai["scores"], dimensions: dimensions)
        let totalScore = ((scores.values.reduce(0) { $0 + $1.score }) * 10).rounded() / 10
        let totalMax = ((scores.values.reduce(0) { $0 + $1.max }) * 10).rounded() / 10

        func strList(_ v: Any?, limit: Int) -> [String] {
            guard let arr = v as? [Any] else { return [] }
            let cleaned = arr.map { stringify($0) }.filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            return Array(cleaned.prefix(limit))
        }

        var nextSteps = ""
        for key in c.limits.nextStepsKeys {
            let value = stringify(ai[key])
            if !value.isEmpty {
                nextSteps = value
                break
            }
        }

        let content = ResultContent(
            scores: scores,
            totalScore: totalScore,
            totalMax: totalMax,
            summary: stringify(ai["summary"]),
            strengths: strList(ai["strengths"], limit: c.limits.strengthsMax),
            improvements: strList(ai["improvements"], limit: c.limits.improvementsMax),
            nextSteps: nextSteps
        )
        return (content, annotations)
    }
}
