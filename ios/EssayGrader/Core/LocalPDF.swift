import UIKit

enum LocalPDF {
    struct ReportData {
        struct ScoreLine {
            let name: String
            let score: Double
            let max: Double
            let comment: String
        }

        let taskTitle: String
        let grade: String
        let genre: String
        let studentName: String
        let studentNo: String
        let statusLabel: String
        let model: String
        let scores: [ScoreLine]
        let totalScore: Double
        let totalMax: Double
        let summary: String
        let strengths: [String]
        let improvements: [String]
        let nextSteps: String
        let annotations: [Annotation]
        let essayText: String
        var essayFromOCR: Bool = false
        var hasResult: Bool = true
    }

    private static let ink = UIColor(white: 0.1, alpha: 1)
    private static let subInk = UIColor(white: 0.38, alpha: 1)
    private static let accent = UIColor(red: 0.13, green: 0.33, blue: 0.68, alpha: 1)

    static func severityLabel(_ s: String) -> String {
        switch s {
        case "error": return "错误"
        case "warning": return "提醒"
        default: return "建议"
        }
    }

    static func severityColor(_ s: String) -> UIColor {
        switch s {
        case "error": return UIColor(red: 0.78, green: 0.16, blue: 0.16, alpha: 1)
        case "warning": return UIColor(red: 0.78, green: 0.45, blue: 0.05, alpha: 1)
        default: return UIColor(red: 0.13, green: 0.33, blue: 0.68, alpha: 1)
        }
    }

    private static func fmt(_ v: Double) -> String {
        if v == v.rounded() { return String(Int(v)) }
        return String(format: "%.1f", v)
    }

    private static func needsLatinSpace(_ left: String, _ right: String) -> Bool {
        guard let l = left.last, let r = right.first else { return false }
        let lASCII = l.unicodeScalars.allSatisfy(\.isASCII)
        let rASCII = r.unicodeScalars.allSatisfy(\.isASCII)
        return lASCII && rASCII && (l.isLetter || l.isNumber) && (r.isLetter || r.isNumber)
    }

    private static let sentenceEndMarks: Set<Character> = ["。", "！", "？", "…", "”", "』", "」", "）", ")", "!", "?"]

    private static func endsWithSentenceMark(_ text: String) -> Bool {
        guard let last = text.last else { return false }
        return sentenceEndMarks.contains(last)
    }

    /// Flows the essay into full-width lines.
    ///
    /// OCR text carries one entry per handwritten line plus stray blank lines from page gaps, so its
    /// line breaks are layout noise: lines are joined and a new paragraph starts only after a sentence
    /// mark. Typed text keeps the author's own line breaks.
    private static func normalizedEssay(_ raw: String, fromOCR: Bool) -> String {
        let unified = raw
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let lines = unified
            .split(separator: "\n", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespaces) }
        guard fromOCR else {
            return lines.filter { !$0.isEmpty }.joined(separator: "\n")
        }

        var paragraphs: [String] = []
        var index = 0
        while index < lines.count, lines[index].isEmpty { index += 1 }
        // The first line of a handwritten essay is usually the title; keep it on its own line.
        if index < lines.count, lines[index].count <= 16, !endsWithSentenceMark(lines[index]),
           lines.dropFirst(index + 1).contains(where: { !$0.isEmpty }) {
            paragraphs.append(lines[index])
            index += 1
        }

        var current = ""
        while index < lines.count {
            let line = lines[index]
            index += 1
            if line.isEmpty {
                if !current.isEmpty, endsWithSentenceMark(current) {
                    paragraphs.append(current)
                    current = ""
                }
                continue
            }
            if current.isEmpty {
                current = line
            } else if needsLatinSpace(current, line) {
                current += " " + line
            } else {
                current += line
            }
        }
        if !current.isEmpty { paragraphs.append(current) }
        return paragraphs.joined(separator: "\n")
    }

    static func makeReportData(
        taskTitle: String,
        grade: String,
        genre: String,
        studentName: String,
        studentNo: String,
        statusLabel: String,
        model: String,
        dims: [RubricDimension],
        content: ResultContent?,
        annotations: [Annotation],
        essayText: String,
        essayFromOCR: Bool = false
    ) -> ReportData {
        let scoreMap = content?.scores ?? [:]
        let orderedKeys = dims.map(\.key).filter { scoreMap[$0] != nil }
        let extras = scoreMap.keys.filter { k in !orderedKeys.contains(k) }.sorted()
        let lines: [ReportData.ScoreLine] = (orderedKeys + extras).compactMap { key in
            guard let item = scoreMap[key] else { return nil }
            let name = dims.first(where: { $0.key == key })?.name ?? key
            return ReportData.ScoreLine(name: name, score: item.score, max: item.max, comment: item.comment)
        }
        let totalScore = ((scoreMap.values.reduce(0) { $0 + $1.score }) * 10).rounded() / 10
        let totalMax = ((scoreMap.values.reduce(0) { $0 + $1.max }) * 10).rounded() / 10
        return ReportData(
            taskTitle: taskTitle,
            grade: grade,
            genre: genre,
            studentName: studentName,
            studentNo: studentNo,
            statusLabel: statusLabel,
            model: model,
            scores: lines,
            totalScore: totalScore,
            totalMax: totalMax,
            summary: content?.summary ?? "",
            strengths: content?.strengths ?? [],
            improvements: content?.improvements ?? [],
            nextSteps: content?.nextSteps ?? "",
            annotations: annotations,
            essayText: essayText,
            essayFromOCR: essayFromOCR,
            hasResult: content != nil
        )
    }

    private final class Canvas {
        let ctx: UIGraphicsPDFRendererContext
        let pageSize: CGSize
        let margin: CGFloat
        let contentWidth: CGFloat
        let maxY: CGFloat
        var y: CGFloat = 0
        var pageStarted = false

        init(ctx: UIGraphicsPDFRendererContext, pageSize: CGSize, margin: CGFloat) {
            self.ctx = ctx
            self.pageSize = pageSize
            self.margin = margin
            self.contentWidth = pageSize.width - margin * 2
            self.maxY = pageSize.height - margin
        }

        func beginPage() {
            ctx.beginPage()
            y = margin
            pageStarted = true
        }

        func ensure(_ height: CGFloat) {
            if !pageStarted {
                beginPage()
                return
            }
            if y + height > maxY {
                beginPage()
            }
        }

        private func textHeight(_ attr: NSAttributedString) -> CGFloat {
            let bounding = attr.boundingRect(
                with: CGSize(width: contentWidth, height: .greatestFiniteMagnitude),
                options: [.usesLineFragmentOrigin, .usesFontLeading],
                context: nil
            )
            return ceil(bounding.height)
        }

        private func drawChunk(_ attr: NSAttributedString, height: CGFloat) {
            attr.draw(
                with: CGRect(x: margin, y: y, width: contentWidth, height: height),
                options: [.usesLineFragmentOrigin, .usesFontLeading],
                context: nil
            )
        }

        private func safePrefixLength(_ text: NSString, _ count: Int) -> Int {
            var idx = min(max(count, 0), text.length)
            while idx > 0 && idx < text.length {
                let range = text.rangeOfComposedCharacterSequence(at: idx)
                if range.location < idx {
                    idx = range.location
                } else {
                    break
                }
            }
            return idx
        }

        func drawAttributed(_ attr: NSAttributedString, spacingAfter: CGFloat) {
            guard attr.length > 0 else { return }
            let fullH = textHeight(attr)
            let pageContentHeight = maxY - margin
            if fullH <= pageContentHeight {
                ensure(fullH + spacingAfter)
                drawChunk(attr, height: fullH)
                y += fullH + spacingAfter
                return
            }
            if !pageStarted {
                beginPage()
            } else if maxY - y < 30 {
                beginPage()
            }
            var remaining = attr
            while remaining.length > 0 {
                if !pageStarted { beginPage() }
                let available = maxY - y
                if available < 14 {
                    beginPage()
                    continue
                }
                let ns = remaining.string as NSString
                var low = 1
                var high = remaining.length
                var best = 0
                while low <= high {
                    let mid = (low + high) / 2
                    let safe = safePrefixLength(ns, mid)
                    if safe <= 0 {
                        low = mid + 1
                        continue
                    }
                    let chunk = remaining.attributedSubstring(from: NSRange(location: 0, length: safe))
                    if textHeight(chunk) <= available + 0.5 {
                        best = safe
                        low = mid + 1
                    } else {
                        high = mid - 1
                    }
                }
                if best == 0 {
                    if y > margin + 0.5 {
                        beginPage()
                        continue
                    }
                    best = 1
                }
                let chunk = remaining.attributedSubstring(from: NSRange(location: 0, length: best))
                let height = min(textHeight(chunk), available)
                drawChunk(chunk, height: height)
                y += height
                remaining = remaining.attributedSubstring(
                    from: NSRange(location: best, length: remaining.length - best)
                )
                if remaining.length > 0 { beginPage() }
            }
            y += spacingAfter
        }

        func drawText(
            _ text: String,
            font: UIFont,
            color: UIColor = LocalPDF.ink,
            spacingAfter: CGFloat = 4,
            paragraph: NSParagraphStyle? = nil
        ) {
            guard !text.isEmpty else { return }
            var attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color]
            if let paragraph { attrs[.paragraphStyle] = paragraph }
            drawAttributed(NSAttributedString(string: text, attributes: attrs), spacingAfter: spacingAfter)
        }

        func drawLabeled(_ label: String, _ value: String, spacingAfter: CGFloat = 3) {
            let attr = NSMutableAttributedString(
                string: label,
                attributes: [.font: UIFont.systemFont(ofSize: 11, weight: .semibold), .foregroundColor: LocalPDF.subInk]
            )
            attr.append(NSAttributedString(
                string: value,
                attributes: [.font: UIFont.systemFont(ofSize: 11), .foregroundColor: LocalPDF.ink]
            ))
            drawAttributed(attr, spacingAfter: spacingAfter)
        }

        func heading(_ text: String) {
            y += 6
            drawText(text, font: .systemFont(ofSize: 14, weight: .bold), color: LocalPDF.accent, spacingAfter: 6)
        }
    }

    static func render(_ data: ReportData) -> Data {
        renderReports([data])
    }

    static func renderReports(_ reports: [ReportData]) -> Data {
        let pageSize = CGSize(width: 595.2, height: 841.8)
        let format = UIGraphicsPDFRendererFormat()
        format.documentInfo = [
            kCGPDFContextTitle as String: "杏坛点睛 · 作文批改报告",
            kCGPDFContextCreator as String: "杏坛点睛",
        ]
        let renderer = UIGraphicsPDFRenderer(bounds: CGRect(origin: .zero, size: pageSize), format: format)

        return renderer.pdfData { ctx in
            let canvas = Canvas(ctx: ctx, pageSize: pageSize, margin: 40)
            if reports.isEmpty {
                canvas.beginPage()
                return
            }
            for (idx, data) in reports.enumerated() {
                if idx > 0 { canvas.beginPage() }
                drawReport(data, on: canvas)
            }
        }
    }

    private static func drawReport(_ data: ReportData, on canvas: Canvas) {
            let body = UIFont.systemFont(ofSize: 11)
            let small = UIFont.systemFont(ofSize: 10)

            // Header
            let centered = NSMutableParagraphStyle()
            centered.alignment = .center
            canvas.drawText("杏坛点睛 · 作文批改报告", font: .systemFont(ofSize: 20, weight: .bold), spacingAfter: 8, paragraph: centered)
            canvas.drawText("题目：\(data.taskTitle)    年级：\(data.grade)    体裁：\(data.genre)", font: small, color: LocalPDF.subInk, spacingAfter: 3, paragraph: centered)
            let noPart = data.studentNo.isEmpty ? "" : "（\(data.studentNo)）"
            canvas.drawText("学生：\(data.studentName.isEmpty ? "未填写" : data.studentName)\(noPart)    状态：\(data.statusLabel)", font: small, color: LocalPDF.subInk, spacingAfter: 3, paragraph: centered)
            let modelText = data.model.isEmpty ? "—" : data.model
            canvas.drawText("批改模型：\(modelText)    生成时间：\(timestampNow())", font: small, color: LocalPDF.subInk, spacingAfter: 8, paragraph: centered)

            // 一、评分
            canvas.heading("一、评分")
            if !data.hasResult {
                canvas.drawText("（尚未批改）", font: body, color: LocalPDF.subInk, spacingAfter: 6)
            } else {
                for line in data.scores {
                    canvas.drawLabeled("\(line.name)：  ", "\(fmt(line.score)) / \(fmt(line.max))", spacingAfter: 1)
                    if !line.comment.isEmpty {
                        canvas.drawText(line.comment, font: small, color: LocalPDF.subInk, spacingAfter: 5)
                    }
                }
                canvas.drawText("总分：\(fmt(data.totalScore)) / \(fmt(data.totalMax))", font: .systemFont(ofSize: 12, weight: .bold), spacingAfter: 4)
            }

            // 二、总评
            canvas.heading("二、总评")
            if !data.hasResult {
                canvas.drawText("（尚未批改）", font: body, color: LocalPDF.subInk, spacingAfter: 6)
            } else {
                canvas.drawText(data.summary.isEmpty ? "（暂无总评）" : data.summary, font: body, spacingAfter: 6)
            }

            // 三、亮点与改进
            canvas.heading("三、亮点与改进")
            if !data.hasResult {
                canvas.drawText("（尚未批改）", font: body, color: LocalPDF.subInk, spacingAfter: 6)
            } else {
                if !data.strengths.isEmpty {
                    canvas.drawText("亮点", font: .systemFont(ofSize: 11, weight: .semibold), color: LocalPDF.subInk, spacingAfter: 2)
                    for s in data.strengths {
                        canvas.drawText("• \(s)", font: body, spacingAfter: 2)
                    }
                    canvas.y += 3
                }
                if !data.improvements.isEmpty {
                    canvas.drawText("改进方向", font: .systemFont(ofSize: 11, weight: .semibold), color: LocalPDF.subInk, spacingAfter: 2)
                    for s in data.improvements {
                        canvas.drawText("• \(s)", font: body, spacingAfter: 2)
                    }
                    canvas.y += 3
                }
                if !data.nextSteps.isEmpty {
                    canvas.drawLabeled("下一步练习建议：", data.nextSteps, spacingAfter: 6)
                }
            }

            // 四、逐句批注
            canvas.heading("四、逐句批注")
            if data.annotations.isEmpty {
                canvas.drawText(data.hasResult ? "（无批注）" : "（尚未批改）", font: body, color: LocalPDF.subInk, spacingAfter: 6)
            } else {
                for (idx, a) in data.annotations.enumerated() {
                    let statusSuffix: String
                    switch a.status {
                    case "rejected": statusSuffix = "（已忽略）"
                    case "edited": statusSuffix = "（已修改）"
                    case "accepted": statusSuffix = "（已采纳）"
                    default: statusSuffix = ""
                    }
                    canvas.y += 4
                    canvas.drawText(
                        "\(idx + 1). [\(a.type) · \(severityLabel(a.severity))]\(statusSuffix)",
                        font: .systemFont(ofSize: 11, weight: .bold),
                        color: severityColor(a.severity),
                        spacingAfter: 2
                    )
                    if !a.quote.isEmpty { canvas.drawLabeled("原文：", a.quote, spacingAfter: 2) }
                    if !a.problem.isEmpty { canvas.drawLabeled("问题：", a.problem, spacingAfter: 2) }
                    if !a.suggestion.isEmpty { canvas.drawLabeled("建议：", a.suggestion, spacingAfter: 2) }
                    if !a.revised.isEmpty { canvas.drawLabeled("修改示例：", a.revised, spacingAfter: 4) }
                }
            }

            // 五、作文原文
            canvas.heading("五、作文原文")
            canvas.drawText(normalizedEssay(data.essayText, fromOCR: data.essayFromOCR), font: body, spacingAfter: 6)
    }

    private static func timestampNow() -> String {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd HH:mm"
        return f.string(from: Date())
    }
}
