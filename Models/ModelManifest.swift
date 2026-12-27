import Foundation
import CryptoKit

/// The model bundle downloaded in-app on first run.
/// Source: jc-builds/Wan2.2-TI2V-5B-Turbo-iOS on Hugging Face, pinned to
/// revision 356b4e84976270f41796baa42326c968bdd4ceb7 (verified 2026-12-27
/// via the HF API + X-Linked-ETag headers). Total: 6,002,529,392 bytes.
/// License: Apache-2.0 bundle; see docs/ENGINE_DECISION.md for the
/// distillation-license caveat before commercial release.
struct ModelFile: Identifiable, Equatable {
    let id: String          // file name
    let role: String
    let exactBytes: Int64
    let sha256: String
    let downloadURL: URL

    var fileName: String { id }
}

enum ModelManifest {
    /// Pinned Hugging Face revision — never float on `main`, so the
    /// SHA-256 hashes below always match what is downloaded.
    static let revision = "356b4e84976270f41796baa42326c968bdd4ceb7"
    static let base =
        "https://huggingface.co/jc-builds/Wan2.2-TI2V-5B-Turbo-iOS/resolve/\(revision)/"

    static let files: [ModelFile] = [
        ModelFile(
            id: "Wan2_2-TI2V-5B-Turbo-Q4_K_S.gguf",
            role: "מודל הווידאו (DiT)",
            exactBytes: 3_121_191_648,
            sha256: "fa881481cd7baa116adfdbceb3c6179165d6e26194199f0e22bc36e95fe4510d",
            downloadURL: URL(string: base + "Wan2_2-TI2V-5B-Turbo-Q4_K_S.gguf")!
        ),
        ModelFile(
            id: "umt5-xxl-encoder-Q3_K_S.gguf",
            role: "מקודד הטקסט",
            exactBytes: 2_858_489_696,
            sha256: "f64f8d6dc4d8a24276df69d0ccea789aae686f7417950a41e6568c30cb478a5c",
            downloadURL: URL(string: base + "umt5-xxl-encoder-Q3_K_S.gguf")!
        ),
        ModelFile(
            id: "taew2_2.safetensors",
            role: "מפענח התמונה",
            exactBytes: 22_848_048,
            sha256: "b84609b2a133d48434bd9636bfcb44bf05168dc436e2d3cecf26256faa1f5325",
            downloadURL: URL(string: base + "taew2_2.safetensors")!
        ),
    ]

    static var totalBytes: Int64 { files.reduce(0) { $0 + $1.exactBytes } }

    static var modelsDirectory: URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return docs.appendingPathComponent("Models", isDirectory: true)
    }

    static func localURL(for file: ModelFile) -> URL {
        modelsDirectory.appendingPathComponent(file.fileName)
    }

    static func fileSize(at url: URL) -> Int64? {
        (try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? Int64
    }

    /// Installed = present with the exact pinned size and a `.verified`
    /// marker written after a successful SHA-256 check, so we do not
    /// re-hash 6 GB on every launch.
    static func isInstalled(_ file: ModelFile) -> Bool {
        fileSize(at: localURL(for: file)) == file.exactBytes
            && FileManager.default.fileExists(atPath: verifiedMarkerURL(for: file).path)
    }

    static func verifiedMarkerURL(for file: ModelFile) -> URL {
        modelsDirectory.appendingPathComponent(file.fileName + ".verified")
    }

    static var allInstalled: Bool { files.allSatisfy(isInstalled) }

    /// Streaming SHA-256 of a file (constant memory, safe for 3 GB files).
    static func sha256(of url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        while true {
            let chunk = try handle.read(upToCount: 8 * 1024 * 1024) ?? Data()
            if chunk.isEmpty { break }
            hasher.update(data: chunk)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    @discardableResult
    static func verify(_ file: ModelFile) throws -> Bool {
        let url = localURL(for: file)
        guard fileSize(at: url) == file.exactBytes else { return false }
        let digest = try sha256(of: url)
        let ok = digest == file.sha256
        if ok {
            try? Data(digest.utf8).write(to: verifiedMarkerURL(for: file))
        }
        return ok
    }

    static func deleteAll() {
        try? FileManager.default.removeItem(at: modelsDirectory)
    }

    static var installedBytes: Int64 {
        files.reduce(0) { $0 + (fileSize(at: localURL(for: $1)) ?? 0) }
    }
}

/// Free-disk-space helpers shared by download + generation preflight.
enum Storage {
    static func freeBytes() -> Int64 {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let values = try? docs.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        return values?.volumeAvailableCapacityForImportantUsage ?? 0
    }

    static func directoryBytes(_ url: URL) -> Int64 {
        guard let enumerator = FileManager.default.enumerator(
            at: url, includingPropertiesForKeys: [.fileSizeKey]
        ) else { return 0 }
        var total: Int64 = 0
        for case let file as URL in enumerator {
            total += Int64((try? file.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0)
        }
        return total
    }

    static func format(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
}
