import Foundation
import CoreGraphics

/// A single clip render request handed to the on-device engine.
struct ClipRenderRequest {
    var prompt: String
    /// Optional reference/start image (image-to-video). For clip N>0 of a
    /// long video the queue passes the last frame of clip N-1 here so the
    /// shots continue from each other instead of jumping.
    var referenceImage: CGImage?
    /// Wan requires frames = 4n+1 (13, 17, 21, 25, 29, 33, 65, ...).
    var frames: Int
    var width: Int = 480
    var height: Int = 832
    /// Turbo distill: 4 steps minimum, 8 recommended for quality.
    var steps: Int = 8
    /// Guidance is distilled into the Turbo weights. Never raise above 1.0.
    var cfgScale: Float = 1.0
    var flowShift: Float = 3.0
    var seed: Int64 = 42

    /// Wan2.2 TI2V native frame rate is 16 fps (verified against the
    /// bundle's sample_video.mp4: 13 frames, 16 fps, 0.8125 s).
    static let fps: Double = 16

    static func frames(forSeconds seconds: Double) -> Int {
        let raw = Int((seconds * fps).rounded())
        let n = max(3, (raw - 1) / 4)
        return 4 * n + 1
    }
}

enum VideoEngineError: LocalizedError {
    case modelNotDownloaded
    case engineNotIntegrated
    case renderFailed(String)
    case notEnoughStorage(neededBytes: Int64, freeBytes: Int64)
    case checksumMismatch(String)

    var errorDescription: String? {
        switch self {
        case .modelNotDownloaded:
            return "המודל עדיין לא הורד לאייפון"
        case .engineNotIntegrated:
            return "מנוע היצירה לא נמצא בגרסה זו — צריך לבנות מחדש עם Mirage"
        case .renderFailed(let message):
            return "היצירה נכשלה: \(message)"
        case .notEnoughStorage(let needed, let free):
            return "אין מספיק מקום באייפון: צריך \(Storage.format(needed)), פנוי \(Storage.format(free))"
        case .checksumMismatch(let name):
            return "הקובץ \(name) ירד פגום (בדיקת SHA-256 נכשלה). נסה להוריד שוב ב־Wi-Fi."
        }
    }
}

/// Per-step sampling progress: (step, totalSteps, secondsSinceLastStep).
typealias EngineProgress = @Sendable (_ step: Int, _ total: Int, _ elapsed: TimeInterval) -> Void

/// The on-device video engine. Implementations must run fully on the
/// iPhone (Metal GPU / Neural Engine) with no server calls.
protocol VideoEngine: AnyObject {
    var isReady: Bool { get }
    /// Renders one clip and returns the frames as CGImages.
    /// Cancellation: cancelling the surrounding Task signals the native
    /// sampler to stop (Mirage supports this for video).
    func renderClip(_ request: ClipRenderRequest, progress: EngineProgress?) async throws -> [CGImage]
    /// Releases the loaded model weights (memory pressure / idle).
    func unload()
}

extension VideoEngine {
    func renderClip(_ request: ClipRenderRequest) async throws -> [CGImage] {
        try await renderClip(request, progress: nil)
    }
}
