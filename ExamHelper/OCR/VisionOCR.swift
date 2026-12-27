import Foundation
import UIKit
import Vision

/// 本地 OCR：使用系统 Vision 框架识别中文/英文（离线、免费，不依赖外网）
enum VisionOCR {

    static func recognize(image: UIImage) async throws -> String {
        let cg = image.cgImage
        return try await Task.detached(priority: .userInitiated) { () -> String in
            guard let cgImage = cg else { return "" }
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.recognitionLanguages = ["zh-Hans", "en-US"]
            request.usesLanguageCorrection = true
            let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
            try handler.perform([request])
            let observations = request.results ?? []
            return assemble(observations)
        }.value
    }

    /// 按阅读顺序（从上到下，同一行从左到右）拼装文本
    private static func assemble(_ obs: [VNRecognizedTextObservation]) -> String {
        var items: [(String, CGRect)] = []
        for o in obs {
            if let c = o.topCandidates(1).first {
                let t = c.string.trimmingCharacters(in: .whitespacesAndNewlines)
                if !t.isEmpty { items.append((t, o.boundingBox)) }
            }
        }
        if items.isEmpty { return "" }
        items.sort { a, b in
            if abs(a.1.midY - b.1.midY) < 0.012 { return a.1.minX < b.1.minX }
            return a.1.midY > b.1.midY
        }
        var lines: [String] = []
        var cur: [(String, CGRect)] = []
        var curY: CGFloat = -1
        for item in items {
            if cur.isEmpty {
                cur = [item]
                curY = item.1.midY
            } else if abs(item.1.midY - curY) <= 0.02 {
                cur.append(item)
            } else {
                lines.append(cur.sorted { $0.1.minX < $1.1.minX }.map { $0.0 }.joined(separator: " "))
                cur = [item]
                curY = item.1.midY
            }
        }
        if !cur.isEmpty {
            lines.append(cur.sorted { $0.1.minX < $1.1.minX }.map { $0.0 }.joined(separator: " "))
        }
        return lines.joined(separator: "\n")
    }
}
