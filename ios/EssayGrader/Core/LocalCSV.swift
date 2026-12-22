import Foundation

enum LocalCSV {
    static func render(
        task: LocalTask,
        submissions: [Submission],
        resultFor: (Int) -> CorrectionResult?
    ) -> String {
        let dims = task.rubric.isEmpty ? DirectLLMClient.defaultDimensions : task.rubric
        var headers = ["学号", "姓名", "提交状态", "AI初评总分", "教师终评总分", "满分", "复核时间"]
        headers += dims.map { "维度-\($0.name)" }

        var lines = [headers.map(escape).joined(separator: ",")]
        for sub in submissions {
            let result = resultFor(sub.id)
            let current = result?.currentContent
            var row: [String] = [
                sub.studentNo,
                sub.studentName,
                sub.statusLabel,
                result.map { fmtScore($0.aiResult.totalScore) } ?? "",
                current.map { fmtScore($0.totalScore) } ?? "",
                current.map { fmtScore($0.totalMax) } ?? "",
                formatTimestamp(result?.reviewedAt),
            ]
            for d in dims {
                row.append(current?.scores[d.key].map { fmtScore($0.score) } ?? "")
            }
            lines.append(row.map(escape).joined(separator: ","))
        }
        return "\u{FEFF}" + lines.joined(separator: "\r\n") + "\r\n"
    }

    private static func formatTimestamp(_ iso: String?) -> String {
        guard let iso, !iso.isEmpty else { return "" }
        let trimmed = String(iso.prefix(16))
        return trimmed.replacingOccurrences(of: "T", with: " ")
    }

    private static func escape(_ field: String) -> String {
        if field.contains(",") || field.contains("\"") || field.contains("\n") || field.contains("\r") {
            return "\"" + field.replacingOccurrences(of: "\"", with: "\"\"") + "\""
        }
        return field
    }
}
