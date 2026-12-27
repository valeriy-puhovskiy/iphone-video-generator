import Foundation

/// Downloads the pinned ~6.0 GB model bundle into Documents/Models.
///
/// - Background URLSession: the download continues if the user leaves the
///   app; on relaunch we re-attach to the running task.
/// - Wi-Fi only by default (allowsCellularAccess = false).
/// - Resume data is kept per file, so a cancelled/failed 3 GB download
///   does not start from zero.
/// - Every file is SHA-256-verified against ModelManifest before it
///   counts as installed; a mismatch deletes the file and reports it.
/// - Storage preflight: refuses to start without room for the remaining
///   bytes plus 1 GB headroom.
@MainActor
final class ModelDownloadManager: NSObject, ObservableObject {
    /// Shared so the app delegate can hand background-download events to
    /// the same instance the UI observes.
    static let shared = ModelDownloadManager()
    @Published private(set) var isDownloading = false
    @Published private(set) var isVerifying = false
    @Published private(set) var currentFileName: String?
    /// Overall progress 0...1 across the whole bundle.
    @Published private(set) var progress: Double = 0
    @Published private(set) var errorMessage: String?
    @Published private(set) var allInstalled: Bool = ModelManifest.allInstalled

    private lazy var session: URLSession = {
        let config = URLSessionConfiguration.background(
            withIdentifier: "com.valeriy.iphonevideogenerator.model-download"
        )
        config.allowsCellularAccess = false // 6 GB: Wi-Fi only by default
        config.waitsForConnectivity = true
        config.isDiscretionary = false
        config.sessionSendsLaunchEvents = true
        return URLSession(configuration: config, delegate: self, delegateQueue: nil)
    }()

    private var currentTask: URLSessionDownloadTask?
    private var currentFile: ModelFile?
    private var bytesBeforeCurrentFile: Int64 = 0
    /// Called by the app delegate when background events finish.
    var backgroundCompletionHandler: (() -> Void)?

    override init() {
        super.init()
        // Re-attach to a download that survived an app restart.
        session.getAllTasks { [weak self] tasks in
            guard let self, let task = tasks.first as? URLSessionDownloadTask else { return }
            Task { @MainActor in
                self.currentTask = task
                self.isDownloading = true
                if let name = task.taskDescription {
                    self.currentFileName = name
                    self.currentFile = ModelManifest.files.first { $0.fileName == name }
                }
                self.recomputeBytesBeforeCurrent()
            }
        }
    }

    func downloadAll() {
        guard !isDownloading else { return }
        errorMessage = nil
        allInstalled = ModelManifest.allInstalled
        if allInstalled { progress = 1; return }

        let remaining = ModelManifest.files
            .filter { !ModelManifest.isInstalled($0) }
            .reduce(0) { $0 + $1.exactBytes }
        let free = Storage.freeBytes()
        guard free > remaining + 1_000_000_000 else {
            errorMessage = VideoEngineError.notEnoughStorage(
                neededBytes: remaining + 1_000_000_000, freeBytes: free
            ).errorDescription
            return
        }

        do {
            try FileManager.default.createDirectory(
                at: ModelManifest.modelsDirectory, withIntermediateDirectories: true
            )
        } catch {
            errorMessage = "לא הצלחתי ליצור תיקיית מודל: \(error.localizedDescription)"
            return
        }
        isDownloading = true
        startNextFile()
    }

    func cancel() {
        // Keep resume data so the next attempt continues where this stopped.
        currentTask?.cancel(byProducingResumeData: { [weak self] data in
            guard let self, let data, let file = self.currentFile else { return }
            try? data.write(to: self.resumeDataURL(for: file))
        })
        currentTask = nil
        isDownloading = false
        currentFileName = nil
    }

    func deleteModel() {
        cancel()
        ModelManifest.deleteAll()
        allInstalled = false
        progress = 0
    }

    // MARK: - Private

    private func resumeDataURL(for file: ModelFile) -> URL {
        ModelManifest.modelsDirectory.appendingPathComponent(file.fileName + ".resume")
    }

    private func recomputeBytesBeforeCurrent() {
        bytesBeforeCurrentFile = ModelManifest.files
            .filter { ModelManifest.isInstalled($0) }
            .reduce(0) { $0 + $1.exactBytes }
        progress = min(1, Double(bytesBeforeCurrentFile) / Double(ModelManifest.totalBytes))
    }

    private func startNextFile() {
        recomputeBytesBeforeCurrent()
        guard let file = ModelManifest.files.first(where: { !ModelManifest.isInstalled($0) }) else {
            isDownloading = false
            currentFileName = nil
            currentFile = nil
            allInstalled = ModelManifest.allInstalled
            if allInstalled { progress = 1 }
            return
        }
        currentFile = file
        currentFileName = file.fileName

        // A complete-but-unverified file (e.g. app killed after download):
        // verify it instead of downloading again.
        if ModelManifest.fileSize(at: ModelManifest.localURL(for: file)) == file.exactBytes {
            verifyAndContinue(file)
            return
        }

        let task: URLSessionDownloadTask
        if let resumeData = try? Data(contentsOf: resumeDataURL(for: file)) {
            task = session.downloadTask(withResumeData: resumeData)
        } else {
            task = session.downloadTask(with: file.downloadURL)
        }
        task.taskDescription = file.fileName
        currentTask = task
        task.resume()
    }

    private func verifyAndContinue(_ file: ModelFile) {
        isVerifying = true
        currentFileName = file.fileName
        Task.detached(priority: .utility) {
            let ok = (try? ModelManifest.verify(file)) ?? false
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.isVerifying = false
                if ok {
                    try? FileManager.default.removeItem(at: self.resumeDataURL(for: file))
                    self.startNextFile()
                } else {
                    try? FileManager.default.removeItem(at: ModelManifest.localURL(for: file))
                    try? FileManager.default.removeItem(at: ModelManifest.verifiedMarkerURL(for: file))
                    self.isDownloading = false
                    self.currentFileName = nil
                    self.errorMessage = VideoEngineError.checksumMismatch(file.fileName).errorDescription
                }
            }
        }
    }

    fileprivate func handleFinishedDownload(file: ModelFile, tempURL: URL) {
        let destination = ModelManifest.localURL(for: file)
        do {
            if FileManager.default.fileExists(atPath: destination.path) {
                try FileManager.default.removeItem(at: destination)
            }
            try FileManager.default.moveItem(at: tempURL, to: destination)
        } catch {
            isDownloading = false
            errorMessage = "שמירת המודל נכשלה: \(error.localizedDescription)"
            return
        }
        verifyAndContinue(file)
    }

    fileprivate func handleDownloadError(_ error: Error) {
        // -999 = cancelled by user; resume data already saved in cancel().
        if (error as NSError).code == NSURLErrorCancelled { return }
        isDownloading = false
        currentFileName = nil
        errorMessage = "ההורדה נכשלה: \(error.localizedDescription). בדוק Wi-Fi ומקום פנוי, ולחץ שוב — ההורדה תמשיך מאיפה שעצרה."
    }
}

extension ModelDownloadManager: URLSessionDownloadDelegate {
    nonisolated func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        Task { @MainActor in
            let total = Double(ModelManifest.totalBytes)
            let done = Double(bytesBeforeCurrentFile + totalBytesWritten)
            progress = min(1, done / total)
        }
    }

    nonisolated func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didFinishDownloadingTo location: URL
    ) {
        // The temp file is deleted when this callback returns; move it now.
        let stable = FileManager.default.temporaryDirectory
            .appendingPathComponent("model-\(UUID().uuidString).part")
        let name = downloadTask.taskDescription
        do {
            try FileManager.default.moveItem(at: location, to: stable)
            Task { @MainActor in
                guard let file = ModelManifest.files.first(where: { $0.fileName == name })
                        ?? self.currentFile else { return }
                self.handleFinishedDownload(file: file, tempURL: stable)
            }
        } catch {
            Task { @MainActor in self.handleDownloadError(error) }
        }
    }

    nonisolated func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        didCompleteWithError error: Error?
    ) {
        guard let error else { return }
        // Save resume data for network failures too (it rides in the
        // error's userInfo once the task has completed).
        if let name = task.taskDescription,
           let data = (error as NSError).userInfo[NSURLSessionDownloadTaskResumeData] as? Data,
           let file = ModelManifest.files.first(where: { $0.fileName == name }) {
            try? data.write(
                to: ModelManifest.modelsDirectory
                    .appendingPathComponent(file.fileName + ".resume")
            )
        }
        Task { @MainActor in self.handleDownloadError(error) }
    }

    nonisolated func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
        Task { @MainActor in
            backgroundCompletionHandler?()
            backgroundCompletionHandler = nil
        }
    }
}
