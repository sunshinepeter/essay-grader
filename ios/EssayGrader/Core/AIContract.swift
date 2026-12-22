import Foundation

/// Shared AI contract (`shared/ai-contract.json`) bundled as `ai-contract.json`.
/// The server loads the exact same file so both pipelines use one prompt, vocabulary and set of validation rules.
struct AIContract: Decodable {
    struct Dimension: Decodable {
        let key: String
        let name: String
        let maxScore: Double
        let weight: Double?
        let description: String

        enum CodingKeys: String, CodingKey {
            case key, name, weight, description
            case maxScore = "max_score"
        }
    }

    struct SentenceSplit: Decodable {
        let regex: String
        let idFormat: String

        enum CodingKeys: String, CodingKey {
            case regex
            case idFormat = "id_format"
        }
    }

    struct QuoteMatching: Decodable {
        let trailingPunct: String

        enum CodingKeys: String, CodingKey {
            case trailingPunct = "trailing_punct"
        }
    }

    struct Scoring: Decodable {
        let step: Double
        let defaultRatio: Double
        let minScore: Double
        let evidenceMax: Int

        enum CodingKeys: String, CodingKey {
            case step
            case defaultRatio = "default_ratio"
            case minScore = "min"
            case evidenceMax = "evidence_max"
        }
    }

    struct Limits: Decodable {
        let strengthsMax: Int
        let improvementsMax: Int
        let nextStepsKeys: [String]

        enum CodingKeys: String, CodingKey {
            case strengthsMax = "strengths_max"
            case improvementsMax = "improvements_max"
            case nextStepsKeys = "next_steps_keys"
        }
    }

    struct LLM: Decodable {
        let temperature: Double
        let maxParseRetries: Int
        let degradeToScoresAndSummary: Bool
        let degradedInstruction: String

        enum CodingKeys: String, CodingKey {
            case temperature
            case maxParseRetries = "max_parse_retries"
            case degradeToScoresAndSummary = "degrade_to_scores_and_summary"
            case degradedInstruction = "degraded_instruction"
        }
    }

    let contractVersion: String
    let promptVersion: String
    let systemPrompt: String
    let userPromptTemplate: String
    let annotationTypes: [String]
    let defaultAnnotationType: String
    let severities: [String]
    let defaultSeverity: String
    let defaultDimensions: [Dimension]
    let handwritingDimensionKey: String
    let sentenceSplit: SentenceSplit
    let quoteMatching: QuoteMatching
    let scoring: Scoring
    let limits: Limits
    let llm: LLM

    enum CodingKeys: String, CodingKey {
        case contractVersion = "contract_version"
        case promptVersion = "prompt_version"
        case systemPrompt = "system_prompt"
        case userPromptTemplate = "user_prompt_template"
        case annotationTypes = "annotation_types"
        case defaultAnnotationType = "default_annotation_type"
        case severities
        case defaultSeverity = "default_severity"
        case defaultDimensions = "default_dimensions"
        case handwritingDimensionKey = "handwriting_dimension_key"
        case sentenceSplit = "sentence_split"
        case quoteMatching = "quote_matching"
        case scoring, limits, llm
    }
}

enum AIContractStore {
    static let shared: AIContract = load()

    private static func load() -> AIContract {
        var candidates: [URL] = []
        if let env = ProcessInfo.processInfo.environment["EG_AI_CONTRACT_PATH"], !env.isEmpty {
            candidates.append(URL(fileURLWithPath: env))
        }
        if let bundled = Bundle.main.url(forResource: "ai-contract", withExtension: "json") {
            candidates.append(bundled)
        }
        candidates.append(
            URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
                .appendingPathComponent("shared/ai-contract.json")
        )
        for url in candidates {
            if let data = try? Data(contentsOf: url),
               let contract = try? JSONDecoder().decode(AIContract.self, from: data) {
                return contract
            }
        }
        fatalError("缺少共享契约文件 shared/ai-contract.json（构建时应复制为 App Bundle 中的 ai-contract.json）")
    }
}
