import Foundation

enum TranscriptionModelChoice: String, CaseIterable, Identifiable {
    /// NVIDIA Parakeet TDT 0.6B v2 (English), run through FluidAudio on the Neural Engine.
    case parakeetV2 = "parakeet-tdt-0.6b-v2"

    var id: String { rawValue }

    /// Approximate size of the files downloaded for this model.
    var approximateDownloadSizeMB: Int {
        switch self {
        case .parakeetV2: return 465
        }
    }

    /// "42% · 195 / 465 MB" for a 0...1 download fraction. The fraction comes from
    /// real transferred bytes; the total is the approximate size of the model files.
    func downloadProgressText(fraction: Double) -> String {
        let clamped = min(max(fraction, 0), 1)
        let total = approximateDownloadSizeMB
        let done = Int((clamped * Double(total)).rounded())
        return "\(Int(clamped * 100))% · \(done) / \(total) MB"
    }

    static func recommendedForHardware() -> TranscriptionModelChoice {
        .parakeetV2
    }

    /// Maps any persisted value onto a current model. Values written by earlier
    /// versions of the app ("base.en", "small.en", "medium.en", "large-v3-turbo")
    /// and anything unrecognised migrate to Parakeet. Only `nil` (nothing stored)
    /// yields `nil`.
    static func resolvedStoredValue(_ rawValue: String?) -> TranscriptionModelChoice? {
        guard let rawValue else { return nil }
        return TranscriptionModelChoice(rawValue: rawValue) ?? .parakeetV2
    }

    var displayName: String {
        switch self {
        case .parakeetV2: return "Parakeet (English)"
        }
    }

    var detailSummary: String {
        switch self {
        case .parakeetV2:
            return "Fast · High accuracy · Runs on the Neural Engine"
        }
    }
}
