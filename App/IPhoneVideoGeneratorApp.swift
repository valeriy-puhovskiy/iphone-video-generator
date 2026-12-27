import SwiftUI
import UIKit

/// Receives background URLSession events for the 6 GB model download so
/// iOS can wake the app, finish moving/verifying the file, and take its
/// snapshot.
final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(
        _ application: UIApplication,
        handleEventsForBackgroundURLSession identifier: String,
        completionHandler: @escaping () -> Void
    ) {
        Task { @MainActor in
            ModelDownloadManager.shared.backgroundCompletionHandler = completionHandler
        }
    }
}

@main
struct IPhoneVideoGeneratorApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    init() {
        // Mirage / ggml-metal compatibility flags. Must be set before the
        // native engine initializes (per Mirage README, "Running on iPhone").
        setenv("GGML_METAL_TENSOR_DISABLE", "1", 1)
        setenv("GGML_METAL_FUSION_DISABLE", "1", 1)
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environment(\.layoutDirection, .rightToLeft)
        }
    }
}
