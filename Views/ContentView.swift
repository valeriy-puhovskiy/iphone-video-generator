import SwiftUI
import PhotosUI
import AVKit

struct ContentView: View {
    @StateObject private var model = GeneratorViewModel()
    @State private var showPlayer = false
    @State private var showShare = false
    @State private var showLongWarning = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    ideaSection
                    imagesSection
                    durationSection
                    modelSection
                    createButton
                    if !model.clips.isEmpty { queueSection }
                    if model.finalVideoURL != nil { watchShareSection }
                    storageSection
                    if let message = model.statusMessage {
                        Text(message)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding()
            }
            .navigationTitle("גנרטור סרטים")
        }
        .sheet(isPresented: $showPlayer) {
            if let url = model.finalVideoURL {
                VideoPlayer(player: AVPlayer(url: url))
                    .ignoresSafeArea()
            }
        }
        .sheet(isPresented: $showShare) {
            if let url = model.finalVideoURL {
                ShareSheet(items: [url])
            }
        }
        .alert("סרטון ארוך", isPresented: $showLongWarning) {
            Button("התחל בכל זאת") { model.createVideo() }
            Button("ביטול", role: .cancel) {}
        } message: {
            Text(model.estimateText)
        }
        .onChange(of: model.pickedItems) { _ in
            Task { await model.loadPickedImages() }
        }
    }

    // MARK: - Sections

    private var ideaSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("על מה הסרטון?")
                .font(.headline)
            TextEditor(text: $model.idea)
                .frame(minHeight: 90)
                .overlay(
                    RoundedRectangle(cornerRadius: 12)
                        .stroke(Color.secondary.opacity(0.3))
                )
            Text("לדוגמה: רן, נער בלי כוח קסם, מציל את אחותו מזאב צללים באקדמיית הקסם, אנימציה קולנועית")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private var imagesSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            PhotosPicker(
                selection: $model.pickedItems,
                maxSelectionCount: 10,
                matching: .images
            ) {
                Label("הוסף תמונות", systemImage: "photo.on.rectangle.angled")
                    .font(.title3.bold())
                    .frame(maxWidth: .infinity)
                    .padding()
                    .background(Color.blue.opacity(0.15))
                    .clipShape(RoundedRectangle(cornerRadius: 14))
            }
            Text("התמונות יהיו הדמויות והרקע שהסרטון יתבסס עליהם")
                .font(.caption)
                .foregroundStyle(.secondary)
            if !model.referenceImages.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(Array(model.referenceImages.enumerated()), id: \.offset) { index, image in
                            ZStack(alignment: .topLeading) {
                                Image(uiImage: image)
                                    .resizable()
                                    .scaledToFill()
                                    .frame(width: 80, height: 80)
                                    .clipShape(RoundedRectangle(cornerRadius: 10))
                                Button {
                                    model.removeImage(at: index)
                                } label: {
                                    Image(systemName: "xmark.circle.fill")
                                        .foregroundStyle(.white, .red)
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    private var durationSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("כמה זמן הסרטון?")
                .font(.headline)
            HStack(spacing: 10) {
                ForEach([4.0, 15.0, 30.0, 60.0], id: \.self) { seconds in
                    Button(seconds == 4 ? "קליפ אחד (4 שניות)" : "\(Int(seconds)) שניות") {
                        model.useCustomDuration = false
                        model.durationSeconds = seconds
                    }
                    .buttonStyle(.bordered)
                    .tint(!model.useCustomDuration && model.durationSeconds == seconds ? .orange : .gray)
                }
                Button("זמן אחר") { model.useCustomDuration = true }
                    .buttonStyle(.bordered)
                    .tint(model.useCustomDuration ? .orange : .gray)
            }
            if model.useCustomDuration {
                HStack {
                    Text("דקות:")
                    TextField("2", text: $model.customMinutes)
                        .keyboardType(.decimalPad)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 90)
                    Text("(אפשר גם שעות, עד 4 שעות)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Label(model.estimateText, systemImage: "exclamationmark.triangle.fill")
                .font(.callout)
                .foregroundStyle(.orange)
        }
    }

    private var modelSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            if model.downloads.allInstalled {
                Label("המודל מותקן על האייפון", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
            } else {
                Text("לפני הסרטון הראשון צריך להוריד את המודל לאייפון (בערך 6GB, Wi-Fi בלבד). אחר כך הכול עובד על המכשיר, בלי שרת.")
                    .font(.callout)
                if model.downloads.isDownloading || model.downloads.isVerifying {
                    ProgressView(value: model.downloads.progress)
                    Text(model.downloads.isVerifying
                         ? "בודק שהמודל ירד שלם (SHA-256)…"
                         : "מוריד… \(Int(model.downloads.progress * 100))% — אפשר לצאת מהאפליקציה, ההורדה ממשיכה")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Button("בטל הורדה", role: .destructive) {
                        model.downloads.cancel()
                    }
                } else {
                    Button {
                        model.downloads.downloadAll()
                    } label: {
                        Label("הורד את המודל לאייפון", systemImage: "arrow.down.circle.fill")
                            .font(.title3.bold())
                            .frame(maxWidth: .infinity)
                            .padding()
                            .background(Color.green.opacity(0.2))
                            .clipShape(RoundedRectangle(cornerRadius: 14))
                    }
                }
                if let error = model.downloads.errorMessage {
                    Text(error).font(.caption).foregroundStyle(.red)
                }
            }
        }
    }

    private var createButton: some View {
        VStack(spacing: 10) {
            Button {
                if model.needsLongWarning {
                    showLongWarning = true
                } else {
                    model.createVideo()
                }
            } label: {
                Text("צור את הסרטון שלי")
                    .font(.title2.bold())
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
            }
            .buttonStyle(.borderedProminent)
            .tint(.orange)
            .disabled(model.isGenerating)

            if model.isGenerating {
                HStack(spacing: 12) {
                    if model.isPaused {
                        Button("המשך") { model.resume() }
                            .buttonStyle(.bordered)
                    } else {
                        Button("השהה") { model.pause() }
                            .buttonStyle(.bordered)
                    }
                    Button("בטל", role: .destructive) { model.cancelGeneration() }
                        .buttonStyle(.bordered)
                }
                if model.currentStepTotal > 0 {
                    Text("יוצר קליפ… צעד \(model.currentStep)/\(model.currentStepTotal)")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                if let reason = model.waitingReason {
                    Label(reason, systemImage: "thermometer.sun.fill")
                        .font(.callout)
                        .foregroundStyle(.orange)
                }
                Text("חבר למטען והשאר את האפליקציה פתוחה. אפשר גם לסגור ולחזור — התור נשמר וממשיך מאותו קליפ.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else if model.hasUnfinishedClips && !model.clips.isEmpty {
                Button {
                    model.resumeQueue()
                } label: {
                    Label("המשך יצירה (\(model.doneCount)/\(model.clips.count) מוכנים)",
                          systemImage: "play.fill")
                        .font(.title3.bold())
                        .frame(maxWidth: .infinity)
                        .padding()
                        .background(Color.orange.opacity(0.2))
                        .clipShape(RoundedRectangle(cornerRadius: 14))
                }
            }
        }
    }

    private var storageSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("מקום באייפון")
                .font(.headline)
            Text("סרטונים וקליפים: \(Storage.format(model.videosBytes)) · פנוי במכשיר: \(Storage.format(model.freeBytes))")
                .font(.caption)
                .foregroundStyle(.secondary)
            if model.videosBytes > 0 && !model.isGenerating {
                Button("מחק סרטונים וקליפים (המודל נשאר)", role: .destructive) {
                    model.deleteGeneratedVideos()
                }
                .font(.callout)
            }
        }
    }

    private var queueSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("הקליפים: \(model.doneCount)/\(model.clips.count) מוכנים")
                .font(.headline)
            ProgressView(
                value: Double(model.doneCount),
                total: Double(max(1, model.clips.count))
            )
            ForEach(model.clips.prefix(30)) { clip in
                HStack {
                    Text("קליפ \(clip.index + 1)")
                    Spacer()
                    Text(clip.status.rawValue)
                        .foregroundStyle(clip.status == .done ? .green : .secondary)
                }
                .font(.callout)
            }
            if model.clips.count > 30 {
                Text("ועוד \(model.clips.count - 30) קליפים בתור…")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var watchShareSection: some View {
        VStack(spacing: 12) {
            Button {
                showPlayer = true
            } label: {
                Label("צפה בסרטון", systemImage: "play.circle.fill")
                    .font(.title3.bold())
                    .frame(maxWidth: .infinity)
                    .padding()
                    .background(Color.blue.opacity(0.2))
                    .clipShape(RoundedRectangle(cornerRadius: 14))
            }
            Button {
                showShare = true
            } label: {
                Label("שתף בוואטסאפ", systemImage: "square.and.arrow.up")
                    .font(.title3.bold())
                    .frame(maxWidth: .infinity)
                    .padding()
                    .background(Color.green.opacity(0.2))
                    .clipShape(RoundedRectangle(cornerRadius: 14))
            }
            Text("בחלון השיתוף בחר וואטסאפ כדי לשלוח את קובץ הסרטון")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
}

/// Native share sheet. WhatsApp appears there when installed; iOS does not
/// allow apps to force-share a file directly into WhatsApp.
struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
