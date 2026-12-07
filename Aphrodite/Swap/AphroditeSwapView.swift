import SwiftUI
import PhotosUI
import CoreImage

/// APHRODITE SWAP — take or pick a photo of yourself and replace your face with a morph.
struct AphroditeSwapView: View {
    @EnvironmentObject var library: MorphLibrary
    @EnvironmentObject var media: MediaLibrary
    @EnvironmentObject var appSettings: AppSettings

    @State private var morphID: UUID?
    @State private var refName: String?
    @State private var target: SwapTarget?
    @State private var targetPreview: UIImage?
    @State private var hasMattes = false
    @State private var photoIsMe = false
    @State private var settings = SwapSettings()
    @State private var result: SwapResult?
    @State private var compare: Double = 0
    @State private var busy = false
    @State private var message: String?
    @State private var showCamera = false
    @State private var pick: PhotosPickerItem?
    @State private var shareURL: URL?

    private static let engine = AphroditeSwapEngine()
    private static let previewContext = CIContext()

    private var candidates: [MorphProfile] { library.profiles.filter { !$0.referenceImages.isEmpty } }
    private var morph: MorphProfile? { library.profile(morphID) ?? candidates.first }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                header
                morphSection
                photoSection
                if target != nil { controls }
                if let r = result { resultSection(r) }
                notice
                Spacer(minLength: 60)
            }
            .padding()
        }
        .aphScreen("Aphrodite Swap")
        .fullScreenCover(isPresented: $showCamera) {
            SwapCameraView { data in setTarget(data: data) }
        }
        .onChange(of: pick) { _, item in
            guard let item else { return }
            Task {
                if let data = try? await item.loadTransferable(type: Data.self) { setTarget(data: data) }
                else { message = "That photo could not be loaded." }
                pick = nil
            }
        }
        .onChange(of: settings) { _, _ in if result != nil { scheduleRerender() } }
    }

    // MARK: Sections

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("APHRODITE SWAP").font(Theme.title(24)).tracking(4).foregroundStyle(Theme.roseGradient)
            Text("Replace your face in a photo with one of your morphs. Inspired by Wan2.2-Animate, rebuilt as a fast on-device landmark swap: nothing leaves your iPhone.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private var morphSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionTitle(text: "1 · Morph")
            if candidates.isEmpty {
                Text("No morph has a reference face yet. Open the Morph Library, create or pick a morph and add a clear front-facing reference image.")
                    .font(.callout).foregroundStyle(.secondary)
                NavigationLink("Open Morph Library") { MorphLibraryView() }.buttonStyle(RoseButtonStyle())
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(candidates) { p in
                            Button { morphID = p.id; refName = nil; result = nil } label: {
                                VStack(spacing: 4) {
                                    thumb(library.faceTexture(for: p)).frame(width: 74, height: 74).clipShape(Circle())
                                        .overlay(Circle().stroke(p.id == morph?.id ? Theme.roseGold : .clear, lineWidth: 3))
                                    Text(p.name).font(.caption2).lineLimit(1).frame(width: 80)
                                }
                            }
                            .foregroundStyle(.white)
                        }
                    }
                }
                if let p = morph {
                    if p.referenceImages.count > 1 {
                        Picker("Reference", selection: Binding(get: { refName ?? p.referenceImages[0] }, set: { refName = $0; result = nil })) {
                            ForEach(Array(p.referenceImages.enumerated()), id: \.element) { i, n in Text("Reference \(i + 1)").tag(n) }
                        }
                        .pickerStyle(.segmented)
                    }
                    if p.authorization.confirmedAt == nil {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Confirm this morph is an original fictional character, you, or someone/something you have permission to portray.")
                                .font(.caption).foregroundStyle(Theme.warning)
                            Button("I confirm I have the right to use this appearance") {
                                var q = p; q.authorization.confirmedAt = Date(); library.update(q, change: "Authorization confirmed")
                            }
                            .font(.caption.weight(.semibold))
                        }
                    }
                }
            }
        }
        .aphCard()
    }

    private var photoSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionTitle(text: "2 · Your photo")
            HStack(spacing: 10) {
                Button { showCamera = true } label: { Label("Take photo", systemImage: "camera.fill") }.buttonStyle(RoseButtonStyle())
                PhotosPicker(selection: $pick, matching: .images) { Label("Library", systemImage: "photo") }.buttonStyle(RoseButtonStyle())
            }
            if let img = targetPreview {
                Image(uiImage: img).resizable().scaledToFit().frame(maxHeight: 220).clipShape(RoundedRectangle(cornerRadius: 12))
                Text(hasMattes ? "Hair and skin mattes found: hair recolour and skin harmonise are available."
                               : "No hair/skin mattes in this photo. Use “Take photo” (or an iPhone Portrait photo) for hair recolour and skin harmonise.")
                    .font(.caption2).foregroundStyle(.secondary)
            }
            Toggle("This photo is of me, or of someone who agreed to this", isOn: $photoIsMe).font(.callout)
        }
        .aphCard()
    }

    private var controls: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionTitle(text: "3 · Blend")
            LabeledSlider(title: "Swap strength", value: $settings.strength)
            LabeledSlider(title: "Skin colour match", value: $settings.colorMatch)
            LabeledSlider(title: "Lighting match", value: $settings.lighting)
            LabeledSlider(title: "Edge feather", value: $settings.feather)
            LabeledSlider(title: "Detail", value: $settings.detail)
            LabeledSlider(title: "Film grain", value: $settings.grain)
            LabeledSlider(title: "Real skin texture", value: $settings.skinTexture)
            Text("Keeps your photo's real pores and camera noise on the new face, so it doesn't look airbrushed.")
                .font(.caption2).foregroundStyle(.secondary)
            SectionTitle(text: "Photo look")
            Picker("Look", selection: $settings.look) {
                ForEach(SwapLook.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            Text(settings.look.summary).font(.caption2).foregroundStyle(.secondary)
            if settings.look == .cinematic { LabeledSlider(title: "Background blur", value: $settings.backgroundBlur) }
            SectionTitle(text: "Hair & body")
            Toggle("Morph's hair", isOn: $settings.morphHair)
            Text("Lifts the hair from the morph's reference photo, fits it to your head and removes your own hair around it.")
                .font(.caption2).foregroundStyle(.secondary)
            if !settings.morphHair {
                Toggle("Recolour my hair to the morph's colour", isOn: $settings.hairRecolor).disabled(!hasMattes)
                if settings.hairRecolor && hasMattes { LabeledSlider(title: "Hair colour amount", value: $settings.hairAmount) }
            }
            Toggle("Morph's body shape", isOn: $settings.bodyReshape)
            if settings.bodyReshape {
                LabeledSlider(title: "Body shape amount", value: $settings.bodyAmount)
                Text("Reshapes shoulders, chest, waist, hips and leg length toward the morph's Body Studio settings. Needs your shoulders visible; full-body photos also get hips and legs.")
                    .font(.caption2).foregroundStyle(.secondary)
            }
            Toggle("Harmonise neck & arm skin", isOn: $settings.skinHarmonize).disabled(!hasMattes)
            Picker("Format", selection: $settings.aspect) {
                ForEach(AspectPreset.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            Text("4:5 suits Instagram feed posts, 9:16 suits TikTok, Reels and Stories.").font(.caption2).foregroundStyle(.secondary)
            Toggle("Visible “AI-modified” badge", isOn: Binding(get: { settings.disclosure != nil },
                                                               set: { settings.disclosure = $0 ? "AI-modified • Aphrodite Swap" : nil }))
            if settings.disclosure == nil {
                Text("The AI-modified note stays in the file's metadata. Instagram and TikTok require you to label realistic AI-altered posts with their AI label when you upload.")
                    .font(.caption2).foregroundStyle(Theme.warning)
            }
            Button {
                render()
            } label: {
                HStack {
                    if busy { ProgressView().tint(.white) }
                    Text(busy ? "Swapping…" : "Swap face")
                }.frame(maxWidth: .infinity)
            }
            .buttonStyle(RoseButtonStyle())
            .disabled(!canSwap || busy)
            if let m = message { Text(m).font(.caption).foregroundStyle(Theme.warning) }
        }
        .aphCard()
    }

    private func resultSection(_ r: SwapResult) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionTitle(text: "Result")
            ZStack {
                Image(uiImage: r.image).resizable().scaledToFit()
                Image(uiImage: r.before).resizable().scaledToFit()
                    .mask(alignment: .leading) {
                        GeometryReader { g in Rectangle().frame(width: g.size.width * compare) }
                    }
            }
            .clipShape(RoundedRectangle(cornerRadius: 12))
            HStack { Text("After").font(.caption2); Slider(value: $compare, in: 0...1).tint(Theme.roseGold); Text("Before").font(.caption2) }
            Text("Rendered on-device in \(r.milliseconds) ms · \(Int(r.image.size.width))×\(Int(r.image.size.height))")
                .font(.caption2).foregroundStyle(.secondary)
            ForEach(r.warnings, id: \.self) { w in Label(w, systemImage: "exclamationmark.triangle").font(.caption2).foregroundStyle(Theme.warning) }
            HStack(spacing: 10) {
                Button("Save") { save(r, toPhotos: false) }.buttonStyle(RoseButtonStyle())
                Button("Save to Photos") { save(r, toPhotos: true) }.buttonStyle(RoseButtonStyle())
                if let url = shareURL {
                    ShareLink(item: url) { Label("Share", systemImage: "square.and.arrow.up") }.buttonStyle(RoseButtonStyle())
                }
            }
            Button("Retake photo") { result = nil; showCamera = true }.font(.caption)
        }
        .aphCard()
    }

    private var notice: some View {
        VStack(alignment: .leading, spacing: 6) {
            SectionTitle(text: "Use it honestly")
            Text("Great for Instagram and TikTok as a clearly labelled character or virtual-creator look. Don't use swapped photos on dating apps or anywhere people will believe it's your real face, and never swap faces of real people without their permission.")
                .font(.caption).foregroundStyle(.secondary)
            Text("Best results: front-facing photos, similar head angle and lighting to the morph reference, mouth closed, hair off the face. For hair, use a morph reference that shows the whole hairstyle against a plain background; for body, stand facing the camera with arms slightly away from your sides.")
                .font(.caption2).foregroundStyle(.secondary)
        }
        .aphCard()
    }

    // MARK: Actions

    private var canSwap: Bool {
        guard let p = morph, target != nil else { return false }
        return p.authorization.confirmedAt != nil && photoIsMe
    }

    private func thumb(_ img: UIImage?) -> some View {
        Group {
            if let img { Image(uiImage: img).resizable().scaledToFill() }
            else { Image(systemName: "person.crop.circle").resizable().scaledToFit().foregroundStyle(Theme.roseGold) }
        }
    }

    private func setTarget(data: Data) {
        guard let t = SwapTarget.load(data: data) else { message = "That photo could not be read."; return }
        target = t
        hasMattes = t.hairMatte != nil || t.skinMatte != nil
        result = nil; shareURL = nil; message = nil
        let e = t.image.extent
        let sc = min(1, 1200 / max(e.width, e.height))
        let small = t.image.transformed(by: CGAffineTransform(scaleX: sc, y: sc))
        if let cg = Self.previewContext.createCGImage(small, from: small.extent) { targetPreview = UIImage(cgImage: cg) }
    }

    @State private var rerenderTask: Task<Void, Never>?
    private func scheduleRerender() {
        rerenderTask?.cancel()
        rerenderTask = Task {
            try? await Task.sleep(nanoseconds: 450_000_000)
            if !Task.isCancelled { render() }
        }
    }

    private func render() {
        guard canSwap, !busy, let t = target, let p = morph else { return }
        let name = refName ?? p.referenceImages.first
        guard let n = name, let ref = library.referenceImage(n, of: p) else { message = "The morph's reference image is missing."; return }
        busy = true; message = nil
        var s = settings
        s.hairColor = p.hair.color
        s.body = p.body
        let dim: CGFloat = appSettings.performanceMode == .cinema ? 3072 : 2048
        let morphName = p.name
        Task.detached(priority: .userInitiated) {
            let outcome = Result { try Self.engine.swap(target: t, morph: ref, settings: s, maxDimension: dim) }
            var url: URL?
            if case .success(let r) = outcome, let data = AphroditeSwapEngine.exportData(r.image, morphName: morphName) {
                let u = FileManager.default.temporaryDirectory.appendingPathComponent("Aphrodite-Swap-\(morphName.filter { $0.isLetter || $0.isNumber }).jpg")
                if (try? data.write(to: u, options: .completeFileProtection)) != nil { url = u }
            }
            await MainActor.run {
                busy = false
                switch outcome {
                case .success(let r): result = r; shareURL = url
                case .failure(let e): message = e.localizedDescription
                }
            }
        }
    }

    private func save(_ r: SwapResult, toPhotos: Bool) {
        guard let p = morph, let data = AphroditeSwapEngine.exportData(r.image, morphName: p.name) else { return }
        guard let item = media.add(imageData: data, title: "Swap • \(p.name)", profileID: p.id, transformed: true,
                                   disclosure: settings.disclosure ?? "AI-modified (metadata)") else { message = media.lastMessage; return }
        if toPhotos {
            MediaLibrary.saveToPhotos(media.url(for: item), isVideo: false) { msg in message = msg }
        } else {
            message = "Saved to your Aphrodite library."
        }
    }
}
