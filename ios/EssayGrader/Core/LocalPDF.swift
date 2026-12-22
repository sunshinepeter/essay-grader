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

    static func render(_ data: ReportData) -> Data {
        let pageSize = CGSize(width: 595.2, height: 841.8)
        let margin: CGFloat = 40
        let contentWidth = pageSize.width - margin * 2

        let format = UIGraphicsPDFRendererFormat()
        format.documentInfo = [
            kCGPDFContextTitle as String: "杏坛点睛 · 作文批改报告",
            kCGPDFContextCreator as String: "杏坛点睛",
        ]
        let renderer = UIGraphicsPDFRenderer(bounds: CGRect(origin: .zero, size: pageSize), format: format)

        return renderer.pdfData { ctx in
            var y: CGFloat = margin
            let maxY = pageSize.height - margin
            var pageStarted = false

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

            func drawAttributed(_ attr: NSAttributedString, spacingAfter: CGFloat) {
                let width = contentWidth
                let bounding = attr.boundingRect(
                    with: CGSize(width: width, height: .greatestFiniteMagnitude),
                    options: [.usesLineFragmentOrigin, .usesFontLeading],
                    context: nil
                )
                let h = ceil(bounding.height)
                ensure(h + spacingAfter)
                attr.draw(
                    with: CGRect(x: margin, y: y, width: width, height: h),
                    options: [.usesLineFragmentOrigin, .usesFontLeading],
                    context: nil
                )
                y += h + spacingAfter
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

            let body = UIFont.systemFont(ofSize: 11)
            let small = UIFont.systemFont(ofSize: 10)

            // Header
            let centered = NSMutableParagraphStyle()
            centered.alignment = .center
            drawText("杏坛点睛 · 作文批改报告", font: .systemFont(ofSize: 20, weight: .bold), spacingAfter: 8, paragraph: centered)
            drawText("题目：\(data.taskTitle)    年级：\(data.grade)    体裁：\(data.genre)", font: small, color: LocalPDF.subInk, spacingAfter: 3, paragraph: centered)
            let noPart = data.studentNo.isEmpty ? "" : "（\(data.studentNo)）"
            drawText("学生：\(data.studentName.isEmpty ? "未填写" : data.studentName)\(noPart)    状态：\(data.statusLabel)", font: small, color: LocalPDF.subInk, spacingAfter: 3, paragraph: centered)
            drawText("批改模型：\(data.model)    生成时间：\(timestampNow())", font: small, color: LocalPDF.subInk, spacingAfter: 8, paragraph: centered)

            // 一、评分
            heading("一、评分")
            for line in data.scores {
                drawLabeled("\(line.name)：  ", "\(fmt(line.score)) / \(fmt(line.max))", spacingAfter: 1)
                if !line.comment.isEmpty {
                    drawText(line.comment, font: small, color: LocalPDF.subInk, spacingAfter: 5)
                }
            }
            drawText("总分：\(fmt(data.totalScore)) / \(fmt(data.totalMax))", font: .systemFont(ofSize: 12, weight: .bold), spacingAfter: 4)

            // 二、总评
            heading("二、总评")
            drawText(data.summary.isEmpty ? "（暂无总评）" : data.summary, font: body, spacingAfter: 6)

            // 三、亮点与改进
            heading("三、亮点与改进")
            if !data.strengths.isEmpty {
                drawText("亮点", font: .systemFont(ofSize: 11, weight: .semibold), color: LocalPDF.subInk, spacingAfter: 2)
                for s in data.strengths {
                    drawText("• \(s)", font: body, spacingAfter: 2)
                }
                y += 3
            }
            if !data.improvements.isEmpty {
                drawText("改进方向", font: .systemFont(ofSize: 11, weight: .semibold), color: LocalPDF.subInk, spacingAfter: 2)
                for s in data.improvements {
                    drawText("• \(s)", font: body, spacingAfter: 2)
                }
                y += 3
            }
            if !data.nextSteps.isEmpty {
                drawLabeled("下一步练习建议：", data.nextSteps, spacingAfter: 6)
            }

            // 四、逐句批注
            heading("四、逐句批注")
            if data.annotations.isEmpty {
                drawText("（无批注）", font: body, color: LocalPDF.subInk, spacingAfter: 6)
            } else {
                for (idx, a) in data.annotations.enumerated() {
                    let statusSuffix: String
                    switch a.status {
                    case "rejected": statusSuffix = "（已忽略）"
                    case "edited": statusSuffix = "（已修改）"
                    case "accepted": statusSuffix = "（已采纳）"
                    default: statusSuffix = ""
                    }
                    y += 4
                    drawText(
                        "\(idx + 1). [\(a.type) · \(severityLabel(a.severity))]\(statusSuffix)",
                        font: .systemFont(ofSize: 11, weight: .bold),
                        color: severityColor(a.severity),
                        spacingAfter: 2
                    )
                    if !a.quote.isEmpty { drawLabeled("原文：", a.quote, spacingAfter: 2) }
                    if !a.problem.isEmpty { drawLabeled("问题：", a.problem, spacingAfter: 2) }
                    if !a.suggestion.isEmpty { drawLabeled("建议：", a.suggestion, spacingAfter: 2) }
                    if !a.revised.isEmpty { drawLabeled("修改示例：", a.revised, spacingAfter: 4) }
                }
            }

            // 五、作文原文
            heading("五、作文原文")
            drawText(data.essayText, font: body, spacingAfter: 6)
        }
    }

    private static func timestampNow() -> String {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd HH:mm"
        return f.string(from: Date())
    }
}
