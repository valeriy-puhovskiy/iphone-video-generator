import Foundation
import CoreGraphics

#if canImport(Mirage)
import Mirage
#endif

/// Adapter for the Mirage engine (haplollc/Mirage, MIT) running the
/// jc-builds Wan2.2 TI2V 5B Turbo GGUF bundle on the iPhone GPU via
/// stable-diffusion.cpp + ggml-metal.
///
/// Pinned Mirage revision: f7cb1175929afce13bedd19e02a6660bc9d4535e
/// (2026-12-14; only Scripts/fetch-xcframework.sh differs from the
/// sdcpp-0.4.3 tag commit). Native XCFramework: release sdcpp-0.4.3,
/// sha256 086859b6203c46ed63cb43bdcb71d7772b214a6454557ebeab0d3a47964ad1b2.
/// The Swift API below was read from that revision's
/// Sources/Mirage/Mirage.swift: `Engine` is an actor,
/// `Engine(models:decodeOnMetal:)`, `generateVideo(VideoGenerationRequest)`
/// returns `GeneratedVideo { width, height, frames: [CGImage] }`,
/// `Mirage.setProgressCallback` is process-wide, and Task cancellation
/// signals the native sampler.
///
/// One Engine instance is kept loaded across clips (weights are multi-GB;
/// reloading per clip would waste minutes and memory churn). Renders are
/// serialized with a lock because the progress callback is global.
final class MirageEngineAdapter: VideoEngine {
    var isReady: Bool {
        #if canImport(Mirage)
        return ModelManifest.allInstalled
        #else
        return false
        #endif
    }

    #if canImport(Mirage)
    private let lock = NSLock()
    private var engine: Engine?
    private var loadingTask: Task<Engine, Error>?
    #endif

    func unload() {
        #if canImport(Mirage)
        lock.lock()
        engine = nil
        loadingTask = nil
        lock.unlock()
        #endif
    }

    func renderClip(_ request: ClipRenderRequest, progress: EngineProgress?) async throws -> [CGImage] {
        guard ModelManifest.allInstalled else {
            throw VideoEngineError.modelNotDownloaded
        }
        #if canImport(Mirage)
        let engine = try await loadEngine()
        if let progress {
            Mirage.setProgressCallback { step, total, elapsed in
                progress(step, total, elapsed)
            }
        }
        defer { Mirage.setProgressCallback(nil) }

        let videoRequest = VideoGenerationRequest(
            prompt: request.prompt,
            negativePrompt: nil, // cfg 1.0: negative branch is skipped
            width: request.width,
            height: request.height,
            frames: request.frames,
            steps: request.steps,
            cfgScale: request.cfgScale,
            flowShift: request.flowShift,
            seed: request.seed,
            initImage: request.referenceImage,
            vaeTiling: true,
            vaeTileSize: 0
        )
        do {
            let video = try await engine.generateVideo(videoRequest)
            guard !video.frames.isEmpty else {
                throw VideoEngineError.renderFailed("המנוע החזיר אפס פריימים")
            }
            return video.frames
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as VideoEngineError {
            throw error
        } catch {
            throw VideoEngineError.renderFailed(String(describing: error))
        }
        #else
        throw VideoEngineError.engineNotIntegrated
        #endif
    }

    #if canImport(Mirage)
    /// Loads the engine once, off the main thread. Concurrent callers share
    /// the same loading task. On failure the cached task is cleared so the
    /// next clip can retry (e.g. after freeing memory).
    private func loadEngine() async throws -> Engine {
        lock.lock()
        if let engine {
            lock.unlock()
            return engine
        }
        if let loadingTask {
            lock.unlock()
            return try await loadingTask.value
        }
        let task = Task.detached(priority: .userInitiated) { () throws -> Engine in
            let dir = ModelManifest.modelsDirectory
            let models = ModelFiles(
                diffusionModel: dir.appendingPathComponent("Wan2_2-TI2V-5B-Turbo-Q4_K_S.gguf"),
                t5Encoder: dir.appendingPathComponent("umt5-xxl-encoder-Q3_K_S.gguf"),
                taeDecoder: dir.appendingPathComponent("taew2_2.safetensors")
            )
            // decodeOnMetal stays false: the tiny decoder is cheap on CPU
            // and Metal decode risks exceeding the working-set budget.
            return try Engine(models: models, decodeOnMetal: false)
        }
        loadingTask = task
        lock.unlock()

        do {
            let loaded = try await task.value
            lock.lock()
            engine = loaded
            loadingTask = nil
            lock.unlock()
            return loaded
        } catch {
            lock.lock()
            loadingTask = nil
            lock.unlock()
            throw VideoEngineError.renderFailed(
                "טעינת המודל נכשלה: \(String(describing: error)). סגור אפליקציות אחרות ונסה שוב."
            )
        }
    }
    #endif
}
