import Foundation

/// One short clip in the queue. The engine renders 3–5 second clips;
/// longer videos are many clips rendered one after another and joined.
/// Codable so the queue survives the app being closed mid-generation:
/// finished clips stay finished, the interrupted clip goes back to
/// waiting, and generation resumes where it stopped.
struct ClipJob: Identifiable, Equatable, Codable {
    enum Status: String, Equatable, Codable {
        case waiting = "ממתין"
        case rendering = "יוצר"
        case paused = "מושהה"
        case done = "מוכן"
        case failed = "נכשל"
    }

    let id: UUID
    let index: Int
    let durationSeconds: Double
    let prompt: String
    /// Index into the user's picked reference images, if any.
    let referenceImageIndex: Int?
    var status: Status = .waiting
    /// File name inside Documents/Videos (not a full URL, so it stays
    /// valid across app reinstalls/container moves).
    var outputFileName: String?
    var errorMessage: String?
    var attempts: Int = 0

    init(index: Int, durationSeconds: Double, prompt: String, referenceImageIndex: Int?) {
        self.id = UUID()
        self.index = index
        self.durationSeconds = durationSeconds
        self.prompt = prompt
        self.referenceImageIndex = referenceImageIndex
    }

    var outputURL: URL? {
        outputFileName.map { VideoAssembler.outputDirectory.appendingPathComponent($0) }
    }

    var outputExists: Bool {
        guard let outputURL else { return false }
        return FileManager.default.fileExists(atPath: outputURL.path)
    }
}

/// Everything needed to resume a project after the app restarts.
struct SavedProject: Codable {
    var idea: String
    var durationSeconds: Double
    var clips: [ClipJob]
    var referenceImageFileNames: [String]
    var finalVideoFileName: String?
    var wasGenerating: Bool
    var savedAt: Date
}

enum ProjectStore {
    static var directory: URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let dir = docs.appendingPathComponent("Queue", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    static var stateURL: URL { directory.appendingPathComponent("project.json") }

    static var referenceImagesDirectory: URL {
        let dir = directory.appendingPathComponent("ReferenceImages", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    static func save(_ project: SavedProject) {
        guard let data = try? JSONEncoder().encode(project) else { return }
        // Atomic write: a kill mid-save must not corrupt the queue.
        try? data.write(to: stateURL, options: [.atomic])
    }

    static func load() -> SavedProject? {
        guard let data = try? Data(contentsOf: stateURL) else { return nil }
        return try? JSONDecoder().decode(SavedProject.self, from: data)
    }

    static func clear() {
        try? FileManager.default.removeItem(at: stateURL)
        try? FileManager.default.removeItem(at: referenceImagesDirectory)
    }
}

enum GenerationPlanner {
    /// Planning factor from MobileDiffuser's measured iPhone 15 Pro run:
    /// ~110 s to generate a 3.4 s clip  =>  ~32 s of generation per
    /// 1 s of video. Mirage/Turbo at 8 steps may be slower; this is a
    /// warning estimate, not a promise. Recalibrate after first device run.
    static let generationSecondsPerVideoSecond: Double = 32
    /// Extra factor for heat/battery pauses on long runs.
    static let pauseFactor: Double = 1.35
    static let clipSeconds: Double = 4

    static func clipCount(forDurationSeconds duration: Double) -> Int {
        max(1, Int(ceil(duration / clipSeconds)))
    }

    static func clips(durationSeconds: Double, idea: String, imageCount: Int) -> [ClipJob] {
        let count = clipCount(forDurationSeconds: durationSeconds)
        return (0..<count).map { i in
            let remaining = durationSeconds - Double(i) * clipSeconds
            return ClipJob(
                index: i,
                durationSeconds: min(clipSeconds, max(1, remaining)),
                prompt: idea,
                referenceImageIndex: imageCount > 0 ? i % imageCount : nil
            )
        }
    }

    /// Estimated wall-clock generation time, including pauses.
    static func estimatedGenerationSeconds(forDurationSeconds duration: Double) -> Double {
        duration * generationSecondsPerVideoSecond * pauseFactor
    }

    static func estimateText(forDurationSeconds duration: Double) -> String {
        let est = estimatedGenerationSeconds(forDurationSeconds: duration)
        let clips = clipCount(forDurationSeconds: duration)
        let time: String
        switch est {
        case ..<3600:
            time = "בערך \(max(1, Int((est / 60).rounded()))) דקות"
        case ..<(24 * 3600):
            time = String(format: "בערך %.1f שעות", est / 3600)
        default:
            time = String(format: "בערך %.1f ימים", est / 86400)
        }
        return "הסרטון יחולק ל־\(clips) קליפים. היצירה על האייפון תיקח \(time), עם הפסקות לקירור וטעינה. אפשר להשהות, לסגור את האפליקציה ולהמשיך מאותו מקום."
    }
}
