import UIKit
import Vision

/// Draws the teacher's active annotations onto a photo of the handwritten essay and returns a single composite image.
enum EssayCompositeRenderer {
    private struct RecognizedLine {
        let text: String
        let normalized: String
        let rect: CGRect
    }

    static func render(image: UIImage, annotations: [Annotation]) -> UIImage {
        let active = annotations.filter { a in
            guard a.status != "rejected" else { return false }
            return !a.quote.isEmpty || !a.revised.isEmpty || !a.suggestion.isEmpty || !a.problem.isEmpty
        }
        guard !active.isEmpty, let cg = normalizedCGImage(from: image) else { return image }
        let width = CGFloat(cg.width)
        let height = CGFloat(cg.height)
        let lines = recognizeLines(in: cg, width: width, height: height)

        var matchedByLine: [Int: [Int]] = [:]
        var panelItems: [(index: Int, text: String)] = []
        var calloutCandidates: [(index: Int, annotation: Annotation, lineIndex: Int)] = []
        for (idx, ann) in active.enumerated() {
            if let lineIndex = findLine(for: ann.quote, in: lines) {
                calloutCandidates.append((idx, ann, lineIndex))
                matchedByLine[lineIndex, default: []].append(idx)
            } else {
                panelItems.append((idx, panelText(for: ann)))
            }
        }

        let inset = max(8, width * 0.012)
        let calloutFont = UIFont.systemFont(ofSize: max(13, width * 0.016), weight: .medium)
        let badgeRadius = max(10, width * 0.015)
        let badgeFont = UIFont.systemFont(ofSize: max(11, width * 0.013), weight: .bold)

        // Place callouts next to their matched lines; any that do not fit fall back to the appended panel.
        var placedCallouts: [(rect: CGRect, annotation: Annotation, index: Int, color: UIColor)] = []
        var occupied: [CGRect] = []
        for candidate in calloutCandidates {
            let color = uiColor(for: candidate.annotation.severity)
            let text = calloutText(for: candidate.annotation)
            let maxTextWidth = min(width * 0.52, width - inset * 2 - badgeRadius)
            let textRect = (text as NSString).boundingRect(
                with: CGSize(width: maxTextWidth, height: .greatestFiniteMagnitude),
                options: [.usesLineFragmentOrigin, .usesFontLeading],
                attributes: [.font: calloutFont],
                context: nil
            )
            let boxW = ceil(textRect.width) + inset * 2
            let boxH = ceil(textRect.height) + inset * 1.4
            let lineRect = lines[candidate.lineIndex].rect
            let x = min(max(lineRect.minX, inset), max(inset, width - inset - boxW))
            let belowY = lineRect.maxY + 4
            let aboveY = lineRect.minY - 4 - boxH
            var candidatesY: [CGFloat] = []
            if belowY + boxH <= height - inset { candidatesY.append(belowY) }
            if aboveY >= inset { candidatesY.append(aboveY) }
            var yCursor = belowY
            while yCursor + boxH <= height - inset {
                candidatesY.append(yCursor)
                yCursor += boxH + 4
            }
            var chosen: CGRect?
            for y in candidatesY {
                let rect = CGRect(x: x, y: y, width: boxW, height: boxH)
                if !occupied.contains(where: { $0.intersects(rect.insetBy(dx: -2, dy: -2)) }) {
                    chosen = rect
                    break
                }
            }
            if let rect = chosen {
                occupied.append(rect)
                placedCallouts.append((rect, candidate.annotation, candidate.index, color))
            } else {
                panelItems.append((candidate.index, panelText(for: candidate.annotation)))
            }
        }
        panelItems.sort { $0.index < $1.index }

        // Appended panel below the photo for annotations that could not be pinned to a recognized text line.
        let panelPad = max(12, width * 0.018)
        let panelTitleFont = UIFont.systemFont(ofSize: max(14, width * 0.018), weight: .bold)
        let panelBodyFont = UIFont.systemFont(ofSize: max(13, width * 0.015), weight: .regular)
        var panelAttributed = NSMutableAttributedString()
        var panelHeight: CGFloat = 0
        if !panelItems.isEmpty {
            panelAttributed.append(NSAttributedString(
                string: "批注修改（\(panelItems.count) 条）\n",
                attributes: [.font: panelTitleFont, .foregroundColor: UIColor(white: 0.1, alpha: 1)]
            ))
            for (offset, item) in panelItems.enumerated() {
                let line = "\(item.index + 1). \(item.text)"
                let suffix = offset == panelItems.count - 1 ? "" : "\n"
                panelAttributed.append(NSAttributedString(
                    string: line + suffix,
                    attributes: [.font: panelBodyFont, .foregroundColor: UIColor(white: 0.15, alpha: 1)]
                ))
            }
            let textRect = panelAttributed.boundingRect(
                with: CGSize(width: width - panelPad * 2, height: .greatestFiniteMagnitude),
                options: [.usesLineFragmentOrigin, .usesFontLeading],
                context: nil
            )
            panelHeight = panelPad * 2 + ceil(textRect.height)
        }

        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        format.opaque = true
        let canvasSize = CGSize(width: width, height: height + panelHeight)
        let renderer = UIGraphicsImageRenderer(size: canvasSize, format: format)
        return renderer.image { _ in
            UIImage(cgImage: cg).draw(in: CGRect(x: 0, y: 0, width: width, height: height))

            for (lineIndex, indices) in matchedByLine {
                let lineRect = lines[lineIndex].rect
                let color = uiColor(for: active[indices[0]].severity)
                let highlight = UIBezierPath(
                    roundedRect: lineRect.insetBy(dx: -3, dy: -3),
                    cornerRadius: max(4, width * 0.004)
                )
                color.withAlphaComponent(0.14).setFill()
                highlight.fill()
                color.setStroke()
                highlight.lineWidth = max(2, width * 0.0025)
                highlight.stroke()

                let first = indices[0]
                let badgeCenter = CGPoint(
                    x: max(badgeRadius, lineRect.minX - badgeRadius * 0.2),
                    y: max(badgeRadius, lineRect.minY - badgeRadius * 0.6)
                )
                let badgeRect = CGRect(
                    x: badgeCenter.x - badgeRadius,
                    y: badgeCenter.y - badgeRadius,
                    width: badgeRadius * 2,
                    height: badgeRadius * 2
                )
                let badgePath = UIBezierPath(ovalIn: badgeRect)
                color.setFill()
                badgePath.fill()
                UIColor.white.setStroke()
                badgePath.lineWidth = max(1.5, width * 0.0018)
                badgePath.stroke()

                let number = "\(first + 1)"
                let numberAttrs: [NSAttributedString.Key: Any] = [
                    .font: badgeFont,
                    .foregroundColor: UIColor.white,
                ]
                let numberSize = (number as NSString).size(withAttributes: numberAttrs)
                (number as NSString).draw(
                    at: CGPoint(x: badgeCenter.x - numberSize.width / 2, y: badgeCenter.y - numberSize.height / 2),
                    withAttributes: numberAttrs
                )
            }

            for item in placedCallouts {
                let boxPath = UIBezierPath(roundedRect: item.rect, cornerRadius: max(6, width * 0.006))
                UIColor.white.withAlphaComponent(0.94).setFill()
                boxPath.fill()
                item.color.withAlphaComponent(0.85).setStroke()
                boxPath.lineWidth = max(1.5, width * 0.002)
                boxPath.stroke()
                let textAttrs: [NSAttributedString.Key: Any] = [
                    .font: calloutFont,
                    .foregroundColor: UIColor(white: 0.1, alpha: 1),
                ]
                let text = calloutText(for: item.annotation)
                text.draw(
                    with: item.rect.insetBy(dx: inset, dy: inset * 0.7),
                    options: [.usesLineFragmentOrigin, .usesFontLeading],
                    attributes: textAttrs,
                    context: nil
                )
            }

            if panelHeight > 0 {
                let panelRect = CGRect(x: 0, y: height, width: width, height: panelHeight)
                UIColor(white: 0.97, alpha: 1).setFill()
                UIBezierPath(rect: panelRect).fill()
                panelAttributed.draw(
                    with: panelRect.insetBy(dx: panelPad, dy: panelPad),
                    options: [.usesLineFragmentOrigin, .usesFontLeading],
                    context: nil
                )
            }
        }
    }

    // MARK: - Helpers

    private static func normalizedCGImage(from image: UIImage) -> CGImage? {
        guard let raw = image.cgImage else { return nil }
        if image.imageOrientation == .up { return raw }
        let size = CGSize(width: raw.width, height: raw.height)
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        format.opaque = true
        let output = UIGraphicsImageRenderer(size: size, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }
        return output.cgImage
    }

    private static func recognizeLines(in cgImage: CGImage, width: CGFloat, height: CGFloat) -> [RecognizedLine] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        request.recognitionLanguages = ["zh-Hans", "zh-Hant", "en-US"]
        request.minimumTextHeight = 0.008
        let handler = VNImageRequestHandler(cgImage: cgImage, orientation: .up, options: [:])
        do {
            try handler.perform([request])
        } catch {
            return []
        }
        var lines: [RecognizedLine] = []
        for observation in request.results ?? [] {
            guard let candidate = observation.topCandidates(1).first else { continue }
            let box = observation.boundingBox
            let rect = CGRect(
                x: box.minX * width,
                y: (1 - box.maxY) * height,
                width: box.width * width,
                height: box.height * height
            )
            lines.append(RecognizedLine(text: candidate.string, normalized: normalized(candidate.string), rect: rect))
        }
        return lines
    }

    private static func normalized(_ text: String) -> String {
        String(text.filter { !$0.isWhitespace && !$0.isPunctuation && !$0.isSymbol }).lowercased()
    }

    private static func findLine(for quote: String, in lines: [RecognizedLine]) -> Int? {
        let target = normalized(quote)
        guard target.count >= 2 else { return nil }
        if let exact = lines.firstIndex(where: { $0.normalized.contains(target) }) {
            return exact
        }
        let probe = String(target.prefix(4))
        if probe.count >= 3, let partial = lines.firstIndex(where: { $0.normalized.contains(probe) }) {
            return partial
        }
        if let reverse = lines.firstIndex(where: { $0.normalized.count >= 2 && target.contains($0.normalized) }) {
            return reverse
        }
        return nil
    }

    private static func calloutText(for annotation: Annotation) -> String {
        if !annotation.revised.isEmpty { return "改：\(annotation.revised)" }
        if !annotation.suggestion.isEmpty { return annotation.suggestion }
        return annotation.problem
    }

    private static func panelText(for annotation: Annotation) -> String {
        let quote = annotation.quote.trimmingCharacters(in: .whitespacesAndNewlines)
        let detail: String
        if !annotation.revised.isEmpty {
            detail = "改为：\(annotation.revised)"
        } else if !annotation.suggestion.isEmpty {
            detail = annotation.suggestion
        } else {
            detail = annotation.problem
        }
        if quote.isEmpty { return detail }
        return "“\(quote)” → \(detail)"
    }

    private static func uiColor(for severity: String) -> UIColor {
        switch severity {
        case "error": return .systemRed
        case "warning": return .systemOrange
        default: return .systemBlue
        }
    }
}
