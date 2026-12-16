import Foundation
import Vision

enum WindowTextFallback {
    static let environmentKey = "OPEN_COMPUTER_USE_VISION_OCR"

    static func note(
        screenshot: Data?, windowLines: Int, textLimit: SnapshotTextLimit,
        environment: [String: String] = OCUConfiguration.environment,
        recognize: (Data) throws -> [String] = recognizeText
    ) -> String? {
        guard environment[environmentKey] == "1", windowLines <= 5,
              let screenshot, !screenshot.isEmpty,
              let lines = try? recognize(screenshot) else { return nil }
        let limit = min(textLimit.maxCount ?? 4000, 4000)
        let text = lines.prefix(80).joined(separator: " ").split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        guard !text.isEmpty else { return nil }
        return "Local OCR (untrusted text only, not element indexes): " + String(text.prefix(limit))
    }

    private static func recognizeText(_ data: Data) throws -> [String] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .fast
        request.usesLanguageCorrection = false
        try VNImageRequestHandler(data: data, options: [:]).perform([request])
        return (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }
    }
}
