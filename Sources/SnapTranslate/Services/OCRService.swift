import Vision
import CoreGraphics

enum OCRError: LocalizedError {
    case noTextFound
    case recognitionFailed(String)

    var errorDescription: String? {
        switch self {
        case .noTextFound:
            return "未在选区中识别到文字"
        case .recognitionFailed(let msg):
            return "文字识别失败：\(msg)"
        }
    }
}

struct OCRLine {
    let text: String
    /// Vision normalized bounding box (origin bottom-left, 0...1)
    let box: CGRect
}

final class OCRService {
    static let shared = OCRService()

    private init() {}

    /// Warms up Vision OCR models in the background so the first capture responds in ~100ms.
    func warmUp() {
        DispatchQueue.global(qos: .utility).async {
            let space = CGColorSpaceCreateDeviceRGB()
            guard let ctx = CGContext(
                data: nil, width: 32, height: 32, bitsPerComponent: 8, bytesPerRow: 128,
                space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ), let img = ctx.makeImage() else { return }
            let req = VNRecognizeTextRequest()
            req.recognitionLevel = .accurate
            req.usesLanguageCorrection = true
            req.automaticallyDetectsLanguage = true
            req.recognitionLanguages = ["zh-Hans", "zh-Hant", "en-US", "ja-JP", "ko-KR"]
            try? VNImageRequestHandler(cgImage: img, options: [:]).perform([req])
        }
    }

    func recognizeLines(from image: CGImage) async throws -> [OCRLine] {
        try await withCheckedThrowingContinuation { continuation in
            let request = VNRecognizeTextRequest { req, error in
                if let error {
                    continuation.resume(throwing: OCRError.recognitionFailed(error.localizedDescription))
                    return
                }
                let observations = (req.results as? [VNRecognizedTextObservation]) ?? []
                var lines: [OCRLine] = []
                for obs in observations {
                    guard let cand = obs.topCandidates(1).first else { continue }
                    let t = cand.string.trimmingCharacters(in: .whitespacesAndNewlines)
                    if t.isEmpty { continue }
                    lines.append(OCRLine(text: t, box: obs.boundingBox))
                }
                if lines.isEmpty {
                    continuation.resume(throwing: OCRError.noTextFound)
                    return
                }
                lines.sort { a, b in
                    if abs(a.box.midY - b.box.midY) > 0.008 { return a.box.midY > b.box.midY }
                    return a.box.minX < b.box.minX
                }
                continuation.resume(returning: lines)
            }
            request.recognitionLevel = .accurate
            request.usesLanguageCorrection = true
            request.automaticallyDetectsLanguage = true
            request.recognitionLanguages = ["zh-Hans", "zh-Hant", "en-US", "ja-JP", "ko-KR"]

            let handler = VNImageRequestHandler(cgImage: image, options: [:])
            do {
                try handler.perform([request])
            } catch {
                continuation.resume(throwing: OCRError.recognitionFailed(error.localizedDescription))
            }
        }
    }

    func recognizeText(from image: CGImage) async throws -> String {
        try await withCheckedThrowingContinuation { continuation in
            let request = VNRecognizeTextRequest { req, error in
                if let error {
                    continuation.resume(throwing: OCRError.recognitionFailed(error.localizedDescription))
                    return
                }

                guard let observations = req.results as? [VNRecognizedTextObservation], !observations.isEmpty else {
                    continuation.resume(throwing: OCRError.noTextFound)
                    return
                }

                let lines = observations.compactMap { obs in
                    obs.topCandidates(1).first?.string
                }

                let joined = lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
                if joined.isEmpty {
                    continuation.resume(throwing: OCRError.noTextFound)
                } else {
                    continuation.resume(returning: joined)
                }
            }

            request.recognitionLevel = .accurate
            request.usesLanguageCorrection = true
            request.automaticallyDetectsLanguage = true
            request.recognitionLanguages = ["zh-Hans", "zh-Hant", "en-US", "ja-JP", "ko-KR"]

            let handler = VNImageRequestHandler(cgImage: image, options: [:])
            do {
                try handler.perform([request])
            } catch {
                continuation.resume(throwing: OCRError.recognitionFailed(error.localizedDescription))
            }
        }
    }
}
