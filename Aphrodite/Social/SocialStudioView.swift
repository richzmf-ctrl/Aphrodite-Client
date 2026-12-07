import SwiftUI
import PhotosUI
import AVKit
import UniformTypeIdentifiers

struct MovieFile: Transferable {
    let url: URL
    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(contentType: .movie) { SentTransferredFile($0.url) } importing: { received in
            let dst = Storage.temp.appendingPathComponent("import-\(UUID().uuidString).\(received.file.pathExtension.isEmpty ? "mov" : received.file.pathExtension)")
            try FileManager.default.copyItem(at: received.file, to: dst)
            return MovieFile(url: dst)
        }
    }
}

struct SocialStudioView: View {
    @EnvironmentObject var media: MediaLibrary
    @EnvironmentObject var library: MorphLibrary
    @State private var picks: [PhotosPickerItem] = []
    @State private var filter: MediaItem.Kind? = nil
    @State private var selected: MediaItem?
    @State private var importing = false
    private let columns = [GridItem(.adaptive(minimum: 104), spacing: 8)]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    PhotosPicker(selection: $picks, maxSelectionCount: 10, matching: .any(of: [.images, .videos])) {
                        Label("Import photos & videos", systemImage: "plus.square.on.square")
                    }
                    .buttonStyle(RoseButtonStyle())
                    NavigationLink { AphroditeSwapView() } label: { Label("Swap", systemImage: "person.2.crop.square.stack") }
                        .buttonStyle(RoseButtonStyle())
                    if importing { ProgressView() }
                }
                Picker("Filter", selection: $filter) {
                    Text("All").tag(MediaItem.Kind?.none)
                    Text("Photos").tag(MediaItem.Kind?.some(.photo))
                    Text("Videos").tag(MediaItem.Kind?.some(.video))
                    Text("Audio").tag(MediaItem.Kind?.some(.audio))
                }
                .pickerStyle(.segmented)
                let items = media.items.filter { filter == nil || $0.kind == filter }
                if items.isEmpty {
                    Text("Your local creator library is empty. Capture in the Mirror or import from Photos.").font(.callout).foregroundStyle(.secondary)
                }
                LazyVGrid(columns: columns, spacing: 8) {
                    ForEach(items) { item in
                        Button { selected = item } label: { MediaThumb(item: item).frame(height: 140) }
                    }
                }
                VStack(alignment: .leading, spacing: 6) {
                    SectionTitle(text: "Publishing")
                    Text("Export to Apple Photos or use the iOS Share Sheet to post to Instagram (Photos, Reels, Stories), TikTok, YouTube Shorts and other apps through their supported share flows. iOS does not allow replacing the system camera or microphone inside other apps.")
                        .font(.caption).foregroundStyle(.secondary)
                    Text("Transformed content is stamped with a visible AI disclosure by default. Most platforms also require you to enable their own AI-generated content label when posting.")
                        .font(.caption).foregroundStyle(Theme.roseGold)
                }
                .aphCard()
            }
            .padding()
        }
        .aphScreen("Social Studio")
        .sheet(item: $selected) { item in
            NavigationStack {
                if item.kind == .video { VideoEditorView(item: item) }
                else if item.kind == .photo { PhotoEditorView(item: item) }
                else { AudioItemView(item: item) }
            }
        }
        .onChange(of: picks) { list in
            guard !list.isEmpty else { return }
            importing = true
            Task {
                for p in list {
                    if p.supportedContentTypes.contains(where: { $0.conforms(to: .movie) }) {
                        if let m = try? await p.loadTransferable(type: MovieFile.self) {
                            media.add(fileAt: m.url, kind: .video, title: "Imported video", profileID: nil, transformed: false, disclosure: nil)
                        }
                    } else if let d = try? await p.loadTransferable(type: Data.self), let img = UIImage(data: d) {
                        media.add(image: img.normalizedUp(), title: "Imported photo", profileID: nil, transformed: false, disclosure: nil)
                    }
                }
                picks = []
                importing = false
            }
        }
    }
}

/// Shared Cinema controls for photo & video editors.
struct CinemaControls: View {
    @EnvironmentObject var library: MorphLibrary
    @EnvironmentObject var models: ModelManager
    @EnvironmentObject var settings: AppSettings
    @Binding var s: CinemaSettings
    @State private var applyMorph = false

    var body: some View {
        Section("Format") {
            Picker("Aspect", selection: $s.aspect) { ForEach(AspectPreset.allCases) { Text($0.rawValue).tag($0) } }.pickerStyle(.segmented)
        }
        Section("Grade") {
            LabeledSlider(title: "Exposure", value: $s.exposure, range: -1...1)
            LabeledSlider(title: "Warmth", value: $s.warmth, range: -1...1)
            LabeledSlider(title: "Vibrance", value: $s.vibrance, range: -1...1)
        }
        Section {
            Toggle("Apply morph skin tone (\(library.appearance.name))", isOn: $applyMorph)
                .onChange(of: applyMorph) { on in s.personTint = on ? library.appearance.face.skinTone : nil }
            LabeledSlider(title: "Tint strength", value: $s.tintStrength)
            LabeledSlider(title: "Skin smoothing", value: $s.skinSmoothing)
            Toggle("Preserve background", isOn: $s.preserveBackground)
            LabeledSlider(title: "Background blur", value: $s.backgroundBlur)
            Toggle("Use imported Cinema model", isOn: $s.useImportedModel)
                .disabled(models.models(.cinema).isEmpty)
            if models.models(.cinema).isEmpty {
                Text("No Cinema image-to-image Core ML model installed (Model Manager). Full character replacement such as Wan2.2-Animate-14B cannot run within iPhone memory; this pipeline performs on-device segmentation-aware transformation.")
                    .font(.caption2).foregroundStyle(.secondary)
            }
        } header: { Text("WAN X Cinema") }
        Section("Text & disclosure") {
            TextField("Caption", text: $s.caption, axis: .vertical)
            Toggle("AI disclosure badge", isOn: Binding(get: { s.disclosure != nil }, set: { s.disclosure = $0 ? "AI-modified • Aphrodite" : nil }))
        }
    }
}

struct PhotoEditorView: View {
    @EnvironmentObject var media: MediaLibrary
    @EnvironmentObject var models: ModelManager
    @EnvironmentObject var library: MorphLibrary
    @Environment(\.dismiss) var dismiss
    let item: MediaItem
    @State private var s = CinemaSettings()
    @State private var preview: UIImage?
    @State private var working = false
    @State private var message: String?
    @State private var exported: URL?

    var body: some View {
        Form {
            Section {
                if let img = preview ?? UIImage(contentsOfFile: media.url(for: item).path) {
                    Image(uiImage: img).resizable().scaledToFit().frame(maxHeight: 360).frame(maxWidth: .infinity)
                }
                if working { ProgressView("Rendering on-device…") }
                if item.transformed, let d = item.disclosure { Text(d).font(.caption2).foregroundStyle(Theme.roseGold) }
            }
            CinemaControls(s: $s)
            Section {
                Button("Preview") { render(save: false) }
                Button("Render & save copy") { render(save: true) }.disabled(working)
                ShareLink(item: exported ?? media.url(for: item)) { Label("Share…", systemImage: "square.and.arrow.up") }
                Button("Save to Apple Photos") { MediaLibrary.saveToPhotos(exported ?? media.url(for: item), isVideo: false) { message = $0 } }
                if let message { Text(message).font(.caption) }
                Button("Delete", role: .destructive) { media.delete(item); dismiss() }
            }
        }
        .navigationTitle(item.title)
        .toolbar { Button("Done") { dismiss() } }
        .onAppear { s.disclosure = item.transformed ? "AI-modified • Aphrodite" : nil }
    }

    private func render(save: Bool) {
        guard let src = UIImage(contentsOfFile: media.url(for: item).path) else { return }
        working = true
        let settings = s
        let model = models.models(.cinema).first.flatMap { try? models.load($0) }
        Task.detached(priority: .userInitiated) {
            let proc = CinemaProcessor(model: model)
            let input = save ? src : src.resized(maxDimension: 900)
            let out = proc.renderPhoto(input, settings)
            await MainActor.run {
                working = false
                preview = out
                guard save, let out else { return }
                let transformed = settings.personTint != nil || settings.useImportedModel || item.transformed
                if let new = media.add(image: out, title: item.title + " (edit)", profileID: library.appearance.id,
                                       transformed: transformed, disclosure: settings.disclosure) {
                    exported = media.url(for: new); message = "Saved to library"
                }
            }
        }
    }
}

struct VideoEditorView: View {
    @EnvironmentObject var media: MediaLibrary
    @EnvironmentObject var models: ModelManager
    @EnvironmentObject var library: MorphLibrary
    @EnvironmentObject var settings: AppSettings
    @Environment(\.dismiss) var dismiss
    let item: MediaItem
    @State private var s = CinemaSettings()
    @State private var duration: Double = 0
    @State private var start: Double = 0
    @State private var end: Double = 0
    @State private var subs: [CinemaProcessor.Subtitle] = []
    @State private var progress: Float?
    @State private var message: String?
    @State private var exported: URL?
    @State private var player: AVPlayer?

    var body: some View {
        Form {
            Section {
                if let player { VideoPlayer(player: player).frame(height: 300) }
                if duration > 0 {
                    LabeledSlider(title: "Trim start (s)", value: $start, range: 0...max(0.1, duration), format: "%.1f")
                    LabeledSlider(title: "Trim end (s)", value: $end, range: 0...max(0.1, duration), format: "%.1f")
                }
            }
            CinemaControls(s: $s)
            Section("Subtitles") {
                ForEach($subs) { $sub in
                    VStack {
                        TextField("Text", text: $sub.text)
                        HStack {
                            TextField("Start", value: $sub.start, format: .number).keyboardType(.decimalPad)
                            TextField("End", value: $sub.end, format: .number).keyboardType(.decimalPad)
                        }
                        .font(.caption)
                    }
                }
                .onDelete { subs.remove(atOffsets: $0) }
                Button("Add subtitle at \(String(format: "%.1f", currentTime()))s") {
                    let t = currentTime(); subs.append(.init(start: t, end: t + 2.5, text: "Subtitle"))
                }
            }
            Section("Export") {
                if let progress { ProgressView(value: progress) { Text("Rendering on-device \(Int(progress * 100))%") }.tint(Theme.roseGold) }
                Button("Render & save (\(settings.performanceMode.title))") { export() }.disabled(progress != nil || end <= start)
                if let exported {
                    ShareLink(item: exported) { Label("Share…", systemImage: "square.and.arrow.up") }
                    Button("Save to Apple Photos") { MediaLibrary.saveToPhotos(exported, isVideo: true) { message = $0 } }
                }
                if let message { Text(message).font(.caption) }
                Button("Delete original", role: .destructive) { media.delete(item); dismiss() }
            }
        }
        .navigationTitle(item.title)
        .toolbar { Button("Done") { player?.pause(); dismiss() } }
        .task {
            let url = media.url(for: item)
            player = AVPlayer(url: url)
            duration = (try? await AVURLAsset(url: url).load(.duration).seconds) ?? 0
            end = duration
            s.disclosure = item.transformed ? "AI-modified • Aphrodite" : nil
        }
    }

    private func currentTime() -> Double { player?.currentTime().seconds ?? 0 }

    private func export() {
        progress = 0
        let model = models.models(.cinema).first.flatMap { try? models.load($0) }
        let settingsCopy = s, url = media.url(for: item), trim = start...max(start + 0.1, end), subtitles = subs
        let maxDim = RenderBudget.forMode(settings.performanceMode).cinemaVideoMaxDimension
        Task {
            do {
                let proc = CinemaProcessor(model: model)
                let out = try await proc.exportVideo(url, settingsCopy, trim: trim, subtitles: subtitles, maxDimension: maxDim) { p in
                    Task { @MainActor in progress = p }
                }
                let transformed = settingsCopy.personTint != nil || settingsCopy.useImportedModel || item.transformed
                if let new = media.add(fileAt: out, kind: .video, title: item.title + " (edit)", profileID: library.appearance.id,
                                       transformed: transformed, disclosure: settingsCopy.disclosure) {
                    exported = media.url(for: new)
                }
                message = "Saved to library"
            } catch { message = "Export failed: \(error.localizedDescription)" }
            progress = nil
        }
    }
}

struct AudioItemView: View {
    @EnvironmentObject var media: MediaLibrary
    @Environment(\.dismiss) var dismiss
    let item: MediaItem
    @State private var player: AVAudioPlayer?
    var body: some View {
        Form {
            Text(item.title)
            if let d = item.disclosure { Text(d).font(.caption).foregroundStyle(Theme.roseGold) }
            Button("Play") { player = try? AVAudioPlayer(contentsOf: media.url(for: item)); player?.play() }
            ShareLink(item: media.url(for: item)) { Label("Share…", systemImage: "square.and.arrow.up") }
            Button("Delete", role: .destructive) { media.delete(item); dismiss() }
        }
        .navigationTitle("Audio")
        .toolbar { Button("Done") { dismiss() } }
    }
}
