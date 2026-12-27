import Foundation
import AVFoundation
import CoreGraphics
import CoreVideo

/// Turns rendered frames into MP4 clips and joins clips into one movie
/// with AVFoundation. No server involved.
enum VideoAssembler {
    enum AssemblerError: LocalizedError {
        case writerFailed(String)
        case noClips
        var errorDescription: String? {
            switch self {
            case .writerFailed(let m): return "כתיבת הסרטון נכשלה: \(m)"
            case .noClips: return "אין קליפים מוכנים לחיבור"
            }
        }
    }

    static var outputDirectory: URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let dir = docs.appendingPathComponent("Videos", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    /// Encodes frames to an H.264 MP4 at the given frame rate.
    static func writeClip(frames: [CGImage], fps: Double, to url: URL) async throws {
        guard let first = frames.first else { throw AssemblerError.noClips }
        let width = first.width
        let height = first.height
        if FileManager.default.fileExists(atPath: url.path) {
            try FileManager.default.removeItem(at: url)
        }
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let settings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height,
        ]
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
        input.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: input,
            sourcePixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey as String: width,
                kCVPixelBufferHeightKey as String: height,
            ]
        )
        guard writer.canAdd(input) else { throw AssemblerError.writerFailed("input") }
        writer.add(input)
        guard writer.startWriting() else {
            throw AssemblerError.writerFailed(writer.error?.localizedDescription ?? "start")
        }
        writer.startSession(atSourceTime: .zero)

        for (i, frame) in frames.enumerated() {
            while !input.isReadyForMoreMediaData {
                try await Task.sleep(nanoseconds: 10_000_000)
            }
            guard let buffer = pixelBuffer(from: frame, width: width, height: height) else {
                throw AssemblerError.writerFailed("frame \(i)")
            }
            let time = CMTime(value: CMTimeValue(i), timescale: CMTimeScale(fps.rounded()))
            adaptor.append(buffer, withPresentationTime: time)
        }
        input.markAsFinished()
        await writer.finishWriting()
        if writer.status == .failed {
            throw AssemblerError.writerFailed(writer.error?.localizedDescription ?? "finish")
        }
    }

    /// Concatenates clip MP4s (same size/codec) into one movie file.
    static func concatenate(clips: [URL], to url: URL) async throws {
        guard !clips.isEmpty else { throw AssemblerError.noClips }
        let composition = AVMutableComposition()
        guard let track = composition.addMutableTrack(
            withMediaType: .video,
            preferredTrackID: kCMPersistentTrackID_Invalid
        ) else { throw AssemblerError.writerFailed("track") }

        var cursor = CMTime.zero
        for clip in clips {
            let asset = AVURLAsset(url: clip)
            let duration = try await asset.load(.duration)
            guard let source = try await asset.loadTracks(withMediaType: .video).first else {
                continue
            }
            try track.insertTimeRange(
                CMTimeRange(start: .zero, duration: duration),
                of: source,
                at: cursor
            )
            cursor = cursor + duration
        }

        if FileManager.default.fileExists(atPath: url.path) {
            try FileManager.default.removeItem(at: url)
        }
        guard let export = AVAssetExportSession(
            asset: composition,
            presetName: AVAssetExportPresetHighestQuality
        ) else { throw AssemblerError.writerFailed("export session") }
        export.outputURL = url
        export.outputFileType = .mp4
        await export.export()
        if export.status == .failed {
            throw AssemblerError.writerFailed(export.error?.localizedDescription ?? "export")
        }
    }

    private static func pixelBuffer(from image: CGImage, width: Int, height: Int) -> CVPixelBuffer? {
        var buffer: CVPixelBuffer?
        let attrs: [String: Any] = [
            kCVPixelBufferCGImageCompatibilityKey as String: true,
            kCVPixelBufferCGBitmapContextCompatibilityKey as String: true,
        ]
        let status = CVPixelBufferCreate(
            kCFAllocatorDefault, width, height,
            kCVPixelFormatType_32BGRA, attrs as CFDictionary, &buffer
        )
        guard status == kCVReturnSuccess, let buffer else { return nil }
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        guard let context = CGContext(
            data: CVPixelBufferGetBaseAddress(buffer),
            width: width, height: height,
            bitsPerComponent: 8,
            bytesPerRow: CVPixelBufferGetBytesPerRow(buffer),
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue
                | CGBitmapInfo.byteOrder32Little.rawValue
        ) else { return nil }
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return buffer
    }
}
