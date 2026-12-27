import Foundation
import Combine
import SwiftUI
import PhotosUI
import UIKit
import AVFoundation

/// Queue driver for making MANY clips on the iPhone, one after another.
///
/// - Sequential rendering (one clip at a time — memory/heat).
/// - Pause/resume between clips; cancelling stops the native sampler.
/// - Thermal + battery gate before every clip: serious/critical heat or
///   low battery (not charging) waits instead of cooking the phone.
/// - The whole project is saved to disk after every state change, so
///   closing/killing the app mid-video resumes from the next clip.
/// - Continuity: clip N starts from the last frame of clip N-1
///   (image-to-video), unless the user picked reference photos.
/// - Failed clips can be retried without losing finished ones.
@MainActor
final class GeneratorViewModel: ObservableObject {
    // Inputs
    @Published var idea: String = ""
    /// First proof target: ONE 4-second clip on-device, playable + shareable.
    @Published var durationSeconds: Double = 4
    @Published var useCustomDuration = false
    @Published var customMinutes: String = "2"
    @Published var pickedItems: [PhotosPickerItem] = []
    @Published private(set) var referenceImages: [UIImage] = []

    // Queue / output
    @Published private(set) var clips: [ClipJob] = []
    @Published private(set) var isGenerating = false
    @Published private(set) var isPaused = false
    @Published private(set) var finalVideoURL: URL?
    @Published var statusMessage: String?
    /// Sampling progress of the clip currently rendering.
    @Published private(set) var currentStep: Int = 0
    @Published private(set) var currentStepTotal: Int = 0
    @Published private(set) var waitingReason: String?

    let downloads = ModelDownloadManager.shared
    private let engine: VideoEngine = MirageEngineAdapter()
    private var generationTask: Task<Void, Never>?
    private var cancellables: Set<AnyCancellable> = []
    private var backgroundTaskID: UIBackgroundTaskIdentifier = .invalid

    init() {
        downloads.objectWillChange
            .sink { [weak self] _ in
                Task { @MainActor in self?.objectWillChange.send() }
            }
            .store(in: &cancellables)
        UIDevice.current.isBatteryMonitoringEnabled = true
        restoreSavedProject()

        NotificationCenter.default.publisher(for: UIApplication.didReceiveMemoryWarningNotification)
            .sink { [weak self] _ in
                // Free the multi-GB weights; next clip reloads them.
                Task { @MainActor in
                    if self?.isGenerating == false { self?.engine.unload() }
                }
            }
            .store(in: &cancellables)
    }

    var effectiveDurationSeconds: Double {
        if useCustomDuration, let minutes = Double(customMinutes), minutes > 0 {
            return min(minutes * 60, 4 * 3600)
        }
        return durationSeconds
    }

    var estimateText: String {
        GenerationPlanner.estimateText(forDurationSeconds: effectiveDurationSeconds)
    }

    var needsLongWarning: Bool { effectiveDurationSeconds > 600 }
    var doneCount: Int { clips.filter { $0.status == .done && $0.outputExists }.count }
    var failedCount: Int { clips.filter { $0.status == .failed }.count }
    var hasUnfinishedClips: Bool {
        clips.contains { $0.status != .done || !$0.outputExists }
    }
    var videosBytes: Int64 { Storage.directoryBytes(VideoAssembler.outputDirectory) }
    var freeBytes: Int64 { Storage.freeBytes() }

    // MARK: - Images

    func loadPickedImages() async {
        var images: [UIImage] = []
        for item in pickedItems {
            if let data = try? await item.loadTransferable(type: Data.self),
               let image = UIImage(data: data) {
                images.append(image)
            }
        }
        referenceImages = images
        persistReferenceImages()
        saveProject()
    }

    func removeImage(at index: Int) {
        guard referenceImages.indices.contains(index) else { return }
        referenceImages.remove(at: index)
        if pickedItems.indices.contains(index) { pickedItems.remove(at: index) }
        persistReferenceImages()
        saveProject()
    }

    private func persistReferenceImages() {
        let dir = ProjectStore.referenceImagesDirectory
        // Downscale: the engine only needs a start frame, not 48 MP.
        for (i, image) in referenceImages.enumerated() {
            let scaled = image.scaledToFit(maxDimension: 832)
            if let data = scaled.jpegData(compressionQuality: 0.85) {
                try? data.write(to: dir.appendingPathComponent("ref-\(i).jpg"), options: [.atomic])
            }
        }
    }

    private var referenceImageFileNames: [String] {
        referenceImages.indices.map { "ref-\($0).jpg" }
    }

    // MARK: - Generation

    /// One big button: plan clips, render them one by one on-device,
    /// then assemble the final MP4.
    func createVideo() {
        guard !isGenerating else { return }
        let idea = idea.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !idea.isEmpty else {
            statusMessage = "כתוב קודם על מה הסרטון"
            return
        }
        guard downloads.allInstalled else {
            statusMessage = "קודם הורד את המודל לאייפון (פעם אחת, בערך 6GB)"
            return
        }
        guard Storage.freeBytes() > 500_000_000 else {
            statusMessage = "אין מספיק מקום פנוי באייפון. פנה מקום ונסה שוב."
            return
        }
        clips = GenerationPlanner.clips(
            durationSeconds: effectiveDurationSeconds,
            idea: idea,
            imageCount: referenceImages.count
        )
        finalVideoURL = nil
        startQueue()
    }

    /// Resume an unfinished queue (after pause, failure, or app restart).
    func resumeQueue() {
        guard !isGenerating, hasUnfinishedClips else { return }
        guard downloads.allInstalled else {
            statusMessage = "קודם הורד את המודל לאייפון"
            return
        }
        for i in clips.indices where clips[i].status == .failed || clips[i].status == .rendering {
            clips[i].status = .waiting
            clips[i].errorMessage = nil
        }
        startQueue()
    }

    func pause() {
        isPaused = true
        saveProject()
    }

    func resume() {
        isPaused = false
        saveProject()
    }

    func cancelGeneration() {
        generationTask?.cancel()
        generationTask = nil
        isGenerating = false
        isPaused = false
        waitingReason = nil
        UIApplication.shared.isIdleTimerDisabled = false
        endBackgroundTask()
        for i in clips.indices where clips[i].status == .rendering || clips[i].status == .paused {
            clips[i].status = .waiting
        }
        saveProject()
    }

    /// Delete finished videos/clips to reclaim storage (model is kept).
    func deleteGeneratedVideos() {
        guard !isGenerating else { return }
        try? FileManager.default.removeItem(at: VideoAssembler.outputDirectory)
        clips = []
        finalVideoURL = nil
        ProjectStore.clear()
        statusMessage = "הסרטונים נמחקו. המודל נשאר על האייפון."
    }

    private func startQueue() {
        isGenerating = true
        isPaused = false
        statusMessage = nil
        UIApplication.shared.isIdleTimerDisabled = true
        beginBackgroundTask()
        saveProject()
        generationTask = Task { [weak self] in
            await self?.runQueue()
        }
    }

    private func runQueue() async {
        defer {
            isGenerating = false
            waitingReason = nil
            currentStep = 0
            currentStepTotal = 0
            UIApplication.shared.isIdleTimerDisabled = false
            endBackgroundTask()
            saveProject()
        }

        for index in clips.indices {
            if Task.isCancelled { return }
            if clips[index].status == .done, clips[index].outputExists { continue }

            // Pause + thermal/battery gate between clips.
            while true {
                if Task.isCancelled { return }
                if isPaused {
                    clips[index].status = .paused
                    waitingReason = "מושהה — לחץ המשך כשתרצה"
                    saveProject()
                } else if let reason = deviceWaitReason() {
                    clips[index].status = .paused
                    waitingReason = reason
                    saveProject()
                } else {
                    break
                }
                try? await Task.sleep(nanoseconds: 2_000_000_000)
            }
            waitingReason = nil
            clips[index].status = .rendering
            clips[index].attempts += 1
            currentStep = 0
            currentStepTotal = 0
            saveProject()

            do {
                let clip = clips[index]
                let reference = await referenceImage(for: clip)
                let request = ClipRenderRequest(
                    prompt: clip.prompt,
                    referenceImage: reference,
                    frames: ClipRenderRequest.frames(forSeconds: clip.durationSeconds),
                    seed: Int64(42 + clip.index)
                )
                let frames = try await engine.renderClip(request) { [weak self] step, total, _ in
                    Task { @MainActor in
                        self?.currentStep = step
                        self?.currentStepTotal = total
                    }
                }
                if Task.isCancelled {
                    clips[index].status = .waiting
                    return
                }
                let fileName = "clip-\(clip.index)-\(clip.id.uuidString).mp4"
                let clipURL = VideoAssembler.outputDirectory.appendingPathComponent(fileName)
                try await VideoAssembler.writeClip(frames: frames, fps: ClipRenderRequest.fps, to: clipURL)
                clips[index].outputFileName = fileName
                clips[index].status = .done
                clips[index].errorMessage = nil
                saveProject()
            } catch is CancellationError {
                clips[index].status = .waiting
                saveProject()
                return
            } catch {
                clips[index].status = .failed
                clips[index].errorMessage = error.localizedDescription
                statusMessage = "קליפ \(index + 1) נכשל: \(error.localizedDescription) — אפשר ללחוץ ״המשך יצירה״ כדי לנסות שוב, הקליפים המוכנים נשמרים."
                saveProject()
                return
            }
        }

        await assembleFinal()
    }

    private func assembleFinal() async {
        let urls = clips.compactMap { $0.outputExists ? $0.outputURL : nil }
        guard urls.count == clips.count, !urls.isEmpty else { return }
        let finalName = "video-\(Int(Date().timeIntervalSince1970)).mp4"
        let finalURL = VideoAssembler.outputDirectory.appendingPathComponent(finalName)
        do {
            if urls.count == 1 {
                try FileManager.default.copyItem(at: urls[0], to: finalURL)
            } else {
                try await VideoAssembler.concatenate(clips: urls, to: finalURL)
            }
            finalVideoURL = finalURL
            statusMessage = "הסרטון מוכן! 🎬"
            saveProject()
        } catch {
            statusMessage = "חיבור הקליפים נכשל: \(error.localizedDescription)"
        }
    }

    /// Reference image priority: user's picked photo for this clip, else
    /// the last frame of the previous clip (continuity), else none.
    private func referenceImage(for clip: ClipJob) async -> CGImage? {
        if let imageIndex = clip.referenceImageIndex,
           referenceImages.indices.contains(imageIndex) {
            return referenceImages[imageIndex].cgImage
        }
        guard clip.index > 0,
              let previous = clips.first(where: { $0.index == clip.index - 1 }),
              let url = previous.outputURL, previous.outputExists
        else { return nil }
        return await Self.lastFrame(of: url)
    }

    private static func lastFrame(of url: URL) async -> CGImage? {
        let asset = AVURLAsset(url: url)
        guard let duration = try? await asset.load(.duration) else { return nil }
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        let time = CMTimeSubtract(duration, CMTime(value: 1, timescale: 16))
        return try? await generator.image(at: time < .zero ? .zero : time).image
    }

    /// Non-nil when the phone needs a break before the next clip.
    private func deviceWaitReason() -> String? {
        switch ProcessInfo.processInfo.thermalState {
        case .serious:
            return "האייפון חם — מחכה שיתקרר קצת לפני הקליפ הבא"
        case .critical:
            return "האייפון חם מאוד — עצרתי כדי להגן עליו. תן לו להתקרר."
        default:
            break
        }
        let battery = UIDevice.current.batteryLevel
        let charging = UIDevice.current.batteryState == .charging
            || UIDevice.current.batteryState == .full
        if battery >= 0, battery < 0.20, !charging {
            return "הסוללה נמוכה (\(Int(battery * 100))%) — חבר למטען כדי להמשיך"
        }
        if Storage.freeBytes() < 300_000_000 {
            return "נגמר המקום באייפון — פנה מקום כדי להמשיך"
        }
        return nil
    }

    // MARK: - Persistence

    private func saveProject() {
        guard !clips.isEmpty else { return }
        ProjectStore.save(SavedProject(
            idea: idea,
            durationSeconds: effectiveDurationSeconds,
            clips: clips,
            referenceImageFileNames: referenceImageFileNames,
            finalVideoFileName: finalVideoURL?.lastPathComponent,
            wasGenerating: isGenerating,
            savedAt: Date()
        ))
    }

    private func restoreSavedProject() {
        guard let saved = ProjectStore.load() else { return }
        idea = saved.idea
        durationSeconds = saved.durationSeconds
        clips = saved.clips.map { clip in
            var clip = clip
            // A clip that was mid-render when the app died starts over;
            // finished clips with files on disk stay finished.
            if clip.status == .rendering || clip.status == .paused {
                clip.status = .waiting
            }
            if clip.status == .done, !clip.outputExists {
                clip.status = .waiting
                clip.outputFileName = nil
            }
            return clip
        }
        referenceImages = saved.referenceImageFileNames.compactMap { name in
            let url = ProjectStore.referenceImagesDirectory.appendingPathComponent(name)
            return UIImage(contentsOfFile: url.path)
        }
        if let name = saved.finalVideoFileName {
            let url = VideoAssembler.outputDirectory.appendingPathComponent(name)
            if FileManager.default.fileExists(atPath: url.path) {
                finalVideoURL = url
            }
        }
        if hasUnfinishedClips, !clips.isEmpty {
            statusMessage = "נמצא סרטון שלא הסתיים: \(doneCount)/\(clips.count) קליפים מוכנים. לחץ ״המשך יצירה״."
        }
    }

    // MARK: - Background assertion (finish current clip if app backgrounds)

    private func beginBackgroundTask() {
        endBackgroundTask()
        backgroundTaskID = UIApplication.shared.beginBackgroundTask(
            withName: "clip-generation"
        ) { [weak self] in
            Task { @MainActor in self?.endBackgroundTask() }
        }
    }

    private func endBackgroundTask() {
        if backgroundTaskID != .invalid {
            UIApplication.shared.endBackgroundTask(backgroundTaskID)
            backgroundTaskID = .invalid
        }
    }
}

extension UIImage {
    func scaledToFit(maxDimension: CGFloat) -> UIImage {
        let maxSide = max(size.width, size.height)
        guard maxSide > maxDimension else { return self }
        let scale = maxDimension / maxSide
        let newSize = CGSize(width: size.width * scale, height: size.height * scale)
        let renderer = UIGraphicsImageRenderer(size: newSize)
        return renderer.image { _ in draw(in: CGRect(origin: .zero, size: newSize)) }
    }
}
