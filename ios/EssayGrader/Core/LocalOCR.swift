import Foundation
import UIKit
import Vision

enum LocalOCRError: LocalizedError {
    case invalidImage
    case failed(String)

    var errorDescription: String? {
        switch self {
        case .invalidImage: return "图片无法读取"
        case .failed(let message): return message
        }
    }
}

/// On-device Chinese text recognition via Apple Vision; runs offline and consumes no API tokens.
enum LocalOCR {
    static func recognize(_ image: UIImage) async throws -> String {
        guard let cgImage = image.cgImage else { throw LocalOCRError.invalidImage }
        let orientation = CGImagePropertyOrientation(image.imageOrientation)
        return try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let request = VNRecognizeTextRequest()
                request.recognitionLevel = .accurate
                request.usesLanguageCorrection = true
                request.recognitionLanguages = ["zh-Hans", "zh-Hant", "en-US"]
                request.minimumTextHeight = 0.008
                let handler = VNImageRequestHandler(cgImage: cgImage, orientation: orientation, options: [:])
                do {
                    try handler.perform([request])
                    let lines = orderedLines(from: request.results ?? [])
                    continuation.resume(returning: lines.joined(separator: "\n"))
                } catch {
                    continuation.resume(throwing: LocalOCRError.failed(error.localizedDescription))
                }
            }
        }
    }

    private struct TextPart {
        let box: CGRect
        let text: String
    }

    private static func orderedLines(from observations: [VNRecognizedTextObservation]) -> [String] {
        let parts: [TextPart] = observations.compactMap { obs in
            guard let text = obs.topCandidates(1).first?.string.trimmingCharacters(in: .whitespacesAndNewlines),
                  !text.isEmpty else { return nil }
            return TextPart(box: obs.boundingBox, text: text)
        }
        guard !parts.isEmpty else { return [] }

        // Vision bounding boxes use bottom-left origin, so larger midY means higher on the page.
        let sorted = parts.sorted { $0.box.midY > $1.box.midY }
        var rows: [[TextPart]] = []
        for part in sorted {
            if var last = rows.last,
               let reference = last.first,
               abs(part.box.midY - reference.box.midY) <= max(part.box.height, reference.box.height) * 0.5 {
                last.append(part)
                rows[rows.count - 1] = last
            } else {
                rows.append([part])
            }
        }
        return rows.map { row in
            let ordered = row.sorted { $0.box.minX < $1.box.minX }
            var line = ""
            for part in ordered {
                if let lastChar = line.last, let firstChar = part.text.first,
                   lastChar.isASCII, firstChar.isASCII,
                   (lastChar.isLetter || lastChar.isNumber), (firstChar.isLetter || firstChar.isNumber) {
                    line.append(" ")
                }
                line.append(part.text)
            }
            return line
        }
    }
}

private extension CGImagePropertyOrientation {
    init(_ orientation: UIImage.Orientation) {
        switch orientation {
        case .up: self = .up
        case .upMirrored: self = .upMirrored
        case .down: self = .down
        case .downMirrored: self = .downMirrored
        case .left: self = .left
        case .leftMirrored: self = .leftMirrored
        case .right: self = .right
        case .rightMirrored: self = .rightMirrored
        @unknown default: self = .up
        }
    }
}
