import Foundation

@MainActor
struct DirectCorrectionRunner {
    let app: AppState

    @discardableResult
    func correct(
        submission: Submission,
        taskId: Int,
        taskTitle: String,
        taskGrade: String,
        taskGenre: String,
        wordLimit: Int?,
        dimensions: [RubricDimension]
    ) async throws -> DirectCorrectionOutcome {
        let cfg = app.llmConfig
        guard cfg.isConfigured else { throw DirectLLMError.notConfigured }
        let text = submission.displayText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { throw DirectLLMError.emptyText }
        let outcome = try await DirectLLMClient(config: cfg).correct(
            text: text,
            title: taskTitle,
            grade: taskGrade,
            genre: taskGenre,
            wordLimit: wordLimit,
            dimensions: dimensions
        )
        let existing = app.offline.localResult(submissionId: submission.id)
        let result = CorrectionResult(
            id: submission.id,
            submissionId: submission.id,
            version: (existing?.version ?? 0) + 1,
            aiResult: outcome.content,
            teacherResult: nil,
            model: outcome.model,
            promptVersion: DirectLLMClient.promptVersion,
            finalScore: nil,
            reviewedBy: nil,
            reviewedAt: nil,
            annotations: outcome.annotations,
            tokenUsage: outcome.usage
        )
        app.offline.saveLocalResult(result)
        app.offline.updateSubmission(taskId: taskId, submissionId: submission.id, markDirty: true) {
            $0.status = "corrected"
        }
        app.noteLocalDirectUsage(outcome.usage)
        return outcome
    }
}
