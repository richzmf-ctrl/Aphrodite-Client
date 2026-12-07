import SwiftUI
import SceneKit
import UniformTypeIdentifiers
import AVFoundation

/// Edits a profile in the library through key paths, with change history.
struct ProfileBinder {
    let library: MorphLibrary
    let id: UUID
    func callAsFunction<T>(_ kp: WritableKeyPath<MorphProfile, T>, _ label: String = "Edited") -> Binding<T> {
        Binding(get: { (library.profile(id) ?? library.appearance)[keyPath: kp] },
                set: { v in
                    guard var p = library.profile(id) else { return }
                    p[keyPath: kp] = v
                    library.update(p, change: label)
                })
    }
}

struct StudioProfilePicker: View {
    @EnvironmentObject var library: MorphLibrary
    var body: some View {
        Picker("Morph", selection: Binding(get: { library.selectedAppearanceID ?? UUID() }, set: { library.selectedAppearanceID = $0; library.persist() })) {
            ForEach(library.profiles) { Text($0.name).tag($0.id) }
        }
        .pickerStyle(.menu)
        .tint(Theme.roseGold)
    }
}

// MARK: Hair Studio

struct HairStudioView: View {
    @EnvironmentObject var library: MorphLibrary
    @EnvironmentObject var settings: AppSettings
    @StateObject private var preview = PreviewController()
    @State private var touchMode = false
    @State private var wind: Double = 0

    var body: some View {
        let bind = ProfileBinder(library: library, id: library.appearance.id)
        ScrollView {
            VStack(spacing: 14) {
                StudioProfilePicker()
                PreviewSceneView(controller: preview, touchMode: touchMode).frame(height: 340)
                HStack {
                    Button("Shake head") { preview.shake() }.buttonStyle(RoseButtonStyle(prominent: false))
                    Button("Nod") { preview.nod() }.buttonStyle(RoseButtonStyle(prominent: false))
                    Toggle(isOn: $touchMode) { Image(systemName: "hand.point.up.left.fill") }.toggleStyle(.button).tint(Theme.roseGold)
                    Button { preview.reset() } label: { Image(systemName: "arrow.counterclockwise") }
                }
                Text(touchMode ? "Drag through the hair to move the virtual hand collider." : "Drag to turn the head. Hair motion is simulated, not animated.")
                    .font(.caption).foregroundStyle(.secondary)
                VStack(alignment: .leading, spacing: 12) {
                    SectionTitle(text: "Style")
                    Picker("Length", selection: bind(\.hair.length, "Hair length")) { ForEach(HairLength.allCases) { Text($0.title).tag($0) } }.pickerStyle(.segmented)
                    Picker("Texture", selection: bind(\.hair.texture, "Hair texture")) { ForEach(HairTexture.allCases) { Text($0.title).tag($0) } }.pickerStyle(.segmented)
                    Picker("Style", selection: bind(\.hair.style, "Hair style")) { ForEach(HairStyle.allCases) { Text($0.title).tag($0) } }
                    ColorPicker("Colour", selection: bind(\.hair.color, "Hair colour").swiftUIColor, supportsOpacity: false)
                    ColorPicker("Highlights", selection: bind(\.hair.highlightColor, "Highlights").swiftUIColor, supportsOpacity: false)
                    LabeledSlider(title: "Highlight amount", value: bind(\.hair.highlightAmount))
                    LabeledSlider(title: "Density", value: bind(\.hair.density))
                    LabeledSlider(title: "Hairline height", value: bind(\.hair.hairlineHeight))
                    LabeledSlider(title: "Strand width", value: bind(\.hair.strandWidth))
                }
                .aphCard()
                VStack(alignment: .leading, spacing: 12) {
                    SectionTitle(text: "Physics")
                    Toggle("Physics enabled", isOn: bind(\.hair.physicsEnabled))
                    LabeledSlider(title: "Gravity", value: bind(\.hair.gravity), range: 0...2)
                    LabeledSlider(title: "Stiffness (style memory)", value: bind(\.hair.stiffness))
                    LabeledSlider(title: "Damping (inertia)", value: bind(\.hair.damping), range: 0...0.5)
                    LabeledSlider(title: "Bounce", value: bind(\.hair.bounce))
                    LabeledSlider(title: "Wind (profile)", value: bind(\.hair.wind))
                    LabeledSlider(title: "Preview gust", value: $wind, range: 0...4)
                    Toggle("Shoulder collisions", isOn: bind(\.hair.shoulderCollision))
                    Toggle("Hand collisions", isOn: bind(\.hair.handInteraction))
                }
                .aphCard()
                VStack(alignment: .leading, spacing: 8) {
                    SectionTitle(text: "Advanced interactions")
                    interaction("Hand collision / pushing hair", .implemented)
                    interaction("Pinch-to-grab a section (live Mirror)", .experimental)
                    interaction("Hair over shoulder / tucked behind ear (styles)", .implemented)
                    interaction("Ponytail", .implemented)
                    interaction("Running fingers through hair", .experimental)
                    interaction("Brushing, clips, hats", .planned)
                }
                .aphCard()
            }
            .padding()
        }
        .aphScreen("Hair Studio")
        .onAppear { preview.set(profile: library.appearance, budget: RenderBudget.forMode(settings.performanceMode)) }
        .onChange(of: library.appearance) { p in preview.set(profile: p, budget: RenderBudget.forMode(settings.performanceMode)) }
        .onChange(of: wind) { w in preview.wind = Float(w) }
    }

    private func interaction(_ name: String, _ s: FeatureStatus) -> some View {
        HStack { Text(name).font(.callout); Spacer(); s.pill }
    }
}

// MARK: Body Studio

struct BodyStudioView: View {
    @EnvironmentObject var library: MorphLibrary
    @EnvironmentObject var settings: AppSettings
    @StateObject private var preview = PreviewController()
    @State private var dance = false

    var body: some View {
        let bind = ProfileBinder(library: library, id: library.appearance.id)
        ScrollView {
            VStack(spacing: 14) {
                StudioProfilePicker()
                PreviewSceneView(controller: preview).frame(height: 380)
                HStack {
                    Toggle("Dance loop", isOn: $dance).toggleStyle(.button).tint(Theme.roseGold)
                    Button("Shake") { preview.shake() }.buttonStyle(RoseButtonStyle(prominent: false))
                    Toggle("Garment", isOn: $preview.showGarment).toggleStyle(.button).tint(Theme.roseGold)
                }
                VStack(alignment: .leading, spacing: 12) {
                    SectionTitle(text: "Body profile")
                    Picker("Presentation", selection: bind(\.body.presentation, "Presentation")) { ForEach(Presentation.allCases) { Text($0.title).tag($0) } }.pickerStyle(.segmented)
                    LabeledSlider(title: "Height (m)", value: bind(\.body.height), range: 1.4...2.1)
                    LabeledSlider(title: "Shoulder width", value: bind(\.body.shoulderWidth), range: 0.7...1.4)
                    LabeledSlider(title: "Chest", value: bind(\.body.chest), range: 0.7...1.4)
                    LabeledSlider(title: "Waist", value: bind(\.body.waist), range: 0.7...1.4)
                    LabeledSlider(title: "Hips", value: bind(\.body.hips), range: 0.7...1.4)
                    LabeledSlider(title: "Arm length", value: bind(\.body.armLength), range: 0.8...1.2)
                    LabeledSlider(title: "Leg length", value: bind(\.body.legLength), range: 0.8...1.2)
                    ColorPicker("Skin tone", selection: bind(\.body.skinTone).swiftUIColor, supportsOpacity: false)
                    Toggle("Body physics", isOn: bind(\.body.bodyPhysics))
                }
                .aphCard()
                VStack(alignment: .leading, spacing: 12) {
                    SectionTitle(text: "Face geometry")
                    LabeledSlider(title: "Face width", value: bind(\.face.faceWidth), range: 0.85...1.15)
                    LabeledSlider(title: "Jaw width", value: bind(\.face.jawWidth), range: 0.8...1.25)
                    LabeledSlider(title: "Chin length", value: bind(\.face.chinLength), range: -1...1)
                    LabeledSlider(title: "Nose scale", value: bind(\.face.noseScale), range: 0.8...1.2)
                    ColorPicker("Skin", selection: bind(\.face.skinTone).swiftUIColor, supportsOpacity: false)
                    ColorPicker("Lips", selection: bind(\.face.lipTint).swiftUIColor, supportsOpacity: false)
                    LabeledSlider(title: "Skin smoothness", value: bind(\.face.skinSmoothness))
                    LabeledSlider(title: "Subsurface warmth", value: bind(\.face.subsurfaceWarmth))
                    Toggle("Morph eyes", isOn: bind(\.face.morphEyes))
                    ColorPicker("Eye colour", selection: bind(\.face.eyeColor).swiftUIColor, supportsOpacity: false)
                }
                .aphCard()
                VStack(alignment: .leading, spacing: 8) {
                    SectionTitle(text: "Tracking coverage")
                    row("Upper-body & arms (front, Vision)", .implemented)
                    row("Full body, sitting/standing (rear camera)", .experimental)
                    row("Walking & dancing capture", .experimental)
                }
                .aphCard()
            }
            .padding()
        }
        .aphScreen("Body Studio")
        .onAppear { preview.set(profile: library.appearance, budget: RenderBudget.forMode(settings.performanceMode)) }
        .onChange(of: library.appearance) { p in preview.set(profile: p, budget: RenderBudget.forMode(settings.performanceMode)) }
        .onChange(of: dance) { preview.dance = $0 }
    }

    private func row(_ name: String, _ s: FeatureStatus) -> some View { HStack { Text(name).font(.callout); Spacer(); s.pill } }
}

// MARK: Wardrobe

struct WardrobeView: View {
    @EnvironmentObject var library: MorphLibrary
    @EnvironmentObject var settings: AppSettings
    @StateObject private var preview = PreviewController()
    @State private var editing: WardrobeItem?
    @State private var importTarget: WardrobeItem?
    @State private var showTextureImporter = false
    @State private var showModelImporter = false
    @State private var error: String?

    var body: some View {
        let p = library.appearance
        List {
            Section { StudioProfilePicker() }
            Section {
                PreviewSceneView(controller: preview).frame(height: 300).listRowInsets(EdgeInsets())
            }
            Section("Wardrobe — \(p.name)") {
                ForEach(p.wardrobe.items) { item in
                    HStack {
                        RoundedRectangle(cornerRadius: 6).fill(item.color.color).frame(width: 28, height: 28)
                        VStack(alignment: .leading) {
                            Text(item.name)
                            Text("\(item.category.title) • \(item.material.title) • \(item.pattern.title)\(item.physics ? " • physics" : "")").font(.caption2).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button { toggleEquip(item) } label: {
                            Image(systemName: p.wardrobe.equipped.contains(item.id) ? "checkmark.circle.fill" : "circle").foregroundStyle(Theme.roseGold)
                        }
                        .buttonStyle(.borderless)
                    }
                    .contentShape(Rectangle())
                    .onTapGesture { editing = item }
                    .swipeActions {
                        Button("Delete", role: .destructive) { remove(item) }
                        Button("Texture") { importTarget = item; showTextureImporter = true }
                        Button("USDZ") { importTarget = item; showModelImporter = true }
                    }
                }
                Button("Add garment") {
                    var q = library.appearance
                    let item = WardrobeItem(name: "New garment", category: .top, color: RGBAColor(0.8, 0.5, 0.55))
                    q.wardrobe.items.append(item)
                    library.update(q, change: "Added garment")
                    editing = item
                }
            }
            if let error { Section { Text(error).foregroundStyle(Theme.danger) } }
            Section {
                Text("Swipe a garment to import a fabric texture (PNG/JPEG) or a USDZ clothing asset. Imported assets stay inside the morph and travel with Windows/iOS profile exports.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .aphScreen("Wardrobe")
        .sheet(item: $editing) { item in GarmentEditor(item: item) }
        .fileImporter(isPresented: $showTextureImporter, allowedContentTypes: [.image]) { r in importAsset(r, model: false) }
        .fileImporter(isPresented: $showModelImporter, allowedContentTypes: [UTType(filenameExtension: "usdz") ?? .data]) { r in importAsset(r, model: true) }
        .onAppear { refreshPreview() }
        .onChange(of: library.appearance) { _ in refreshPreview() }
    }

    private func refreshPreview() {
        let p = library.appearance
        preview.set(profile: p, budget: RenderBudget.forMode(settings.performanceMode))
        if let file = p.wardrobe.items.first(where: { p.wardrobe.equipped.contains($0.id) && $0.modelFile != nil })?.modelFile,
           let scene = try? SCNScene(url: library.assetURL(file, in: p)) {
            let n = SCNNode(); scene.rootNode.childNodes.forEach { n.addChildNode($0) }
            preview.addAsset(n)
        } else { preview.addAsset(nil) }
    }

    private func toggleEquip(_ item: WardrobeItem) {
        var p = library.appearance
        if let i = p.wardrobe.equipped.firstIndex(of: item.id) { p.wardrobe.equipped.remove(at: i) }
        else {
            // One garment per category.
            let sameCat = p.wardrobe.items.filter { $0.category == item.category }.map(\.id)
            p.wardrobe.equipped.removeAll { sameCat.contains($0) }
            p.wardrobe.equipped.append(item.id)
        }
        library.update(p, change: "Equipped \(item.name)")
    }

    private func remove(_ item: WardrobeItem) {
        var p = library.appearance
        p.wardrobe.items.removeAll { $0.id == item.id }
        p.wardrobe.equipped.removeAll { $0 == item.id }
        library.update(p, change: "Removed garment")
    }

    private func importAsset(_ r: Result<URL, Error>, model: Bool) {
        guard case .success(let url) = r, let target = importTarget else { return }
        do {
            var p = library.appearance
            let name = try library.importWardrobeAsset(from: url, into: p)
            if let i = p.wardrobe.items.firstIndex(where: { $0.id == target.id }) {
                if model { p.wardrobe.items[i].modelFile = name } else { p.wardrobe.items[i].textureFile = name; p.wardrobe.items[i].pattern = .texture }
            }
            library.update(p, change: "Imported wardrobe asset")
        } catch { self.error = error.localizedDescription }
    }
}

private struct GarmentEditor: View {
    @EnvironmentObject var library: MorphLibrary
    @Environment(\.dismiss) var dismiss
    @State var item: WardrobeItem
    var body: some View {
        NavigationStack {
            Form {
                TextField("Name", text: $item.name)
                Picker("Category", selection: $item.category) { ForEach(GarmentCategory.allCases) { Text($0.title).tag($0) } }
                Picker("Material", selection: $item.material) { ForEach(FabricMaterial.allCases) { Text($0.title).tag($0) } }
                Picker("Pattern", selection: $item.pattern) { ForEach(FabricPattern.allCases) { Text($0.title).tag($0) } }
                ColorPicker("Colour", selection: Binding(get: { item.color.color }, set: { item.color = RGBAColor($0) }))
                ColorPicker("Secondary", selection: Binding(get: { item.secondaryColor.color }, set: { item.secondaryColor = RGBAColor($0) }))
                LabeledSlider(title: "Length", value: $item.length)
                Toggle("Cloth physics", isOn: $item.physics)
                Image(uiImage: FabricTexture.image(for: item, size: 120)).resizable().frame(width: 120, height: 120).clipShape(RoundedRectangle(cornerRadius: 12))
            }
            .navigationTitle("Garment")
            .toolbar {
                Button("Save") {
                    var p = library.appearance
                    if let i = p.wardrobe.items.firstIndex(where: { $0.id == item.id }) { p.wardrobe.items[i] = item }
                    library.update(p, change: "Edited garment \(item.name)")
                    dismiss()
                }
            }
        }
    }
}

// MARK: Voice Studio

struct VoiceStudioView: View {
    @EnvironmentObject var library: MorphLibrary
    @EnvironmentObject var voice: VoiceEngine
    @EnvironmentObject var media: MediaLibrary
    @StateObject private var synth = SpeechSynth()
    @State private var permission = true
    @State private var ttsText = "Hello, I'm a disclosed virtual creator made with Aphrodite."
    @State private var player: AVAudioPlayer?
    @State private var message: String?

    var body: some View {
        let id = library.selectedVoiceID ?? library.appearance.id
        let bind = ProfileBinder(library: library, id: id)
        let current = library.profile(id) ?? library.appearance
        ScrollView {
            VStack(spacing: 14) {
                Picker("Voice profile", selection: Binding(get: { id }, set: { library.selectedVoiceID = $0; library.persist() })) {
                    ForEach(library.profiles) { Text($0.name).tag($0.id) }
                }
                .pickerStyle(.menu).tint(Theme.roseGold)

                VStack(spacing: 10) {
                    HStack {
                        Circle().fill(voice.isRunning ? Theme.success : Color.gray).frame(width: 10, height: 10)
                        Text(voice.isRunning ? String(format: "Live • ~%.0f ms device latency", voice.latencyMS) : "Engine stopped").font(.caption)
                        Spacer()
                        if voice.isRecording { StatusPill(text: "REC", kind: .bad) }
                    }
                    GeometryReader { g in
                        RoundedRectangle(cornerRadius: 4).fill(Theme.roseGradient).frame(width: g.size.width * CGFloat(voice.level))
                    }
                    .frame(height: 8).background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 4))
                    HStack {
                        Button(voice.isRunning ? "Stop" : "Start Vox-X") {
                            if voice.isRunning { voice.stop() } else {
                                VoiceEngine.requestPermission { ok in
                                    permission = ok
                                    if ok { voice.apply(current.voice); voice.start() }
                                }
                            }
                        }
                        .buttonStyle(RoseButtonStyle())
                        Toggle("Monitor", isOn: $voice.monitoring).toggleStyle(.button).tint(Theme.roseGold)
                        Button(voice.isRecording ? "Stop rec" : "Record") { toggleRecord() }
                            .buttonStyle(RoseButtonStyle(prominent: false)).disabled(!voice.isRunning)
                    }
                    if !permission { Text("Microphone permission denied. Enable it in Settings › Aphrodite.").font(.caption).foregroundStyle(Theme.danger) }
                    if let e = voice.lastError { Text(e).font(.caption).foregroundStyle(Theme.danger) }
                    if let message { Text(message).font(.caption).foregroundStyle(Theme.success) }
                    Text("Use wired or Bluetooth headphones when monitoring to avoid feedback.").font(.caption2).foregroundStyle(.secondary)
                }
                .aphCard()

                VStack(alignment: .leading, spacing: 12) {
                    SectionTitle(text: "Voice design — \(current.name)")
                    Picker("Mode", selection: Binding(get: { current.voice.mode }, set: { m in
                        var v = VoiceSettings.preset(m); v.noiseReduction = current.voice.noiseReduction
                        v.ttsVoiceIdentifier = current.voice.ttsVoiceIdentifier
                        let b = bind(\.voice, "Voice preset"); b.wrappedValue = v
                    })) { ForEach(VoiceMode.allCases) { Text($0.title).tag($0) } }
                    LabeledSlider(title: "Pitch (cents)", value: bind(\.voice.pitchCents), range: -1200...1200, format: "%.0f")
                    LabeledSlider(title: "Formant (approx.)", value: bind(\.voice.formant), range: -1...1)
                    LabeledSlider(title: "Resonance", value: bind(\.voice.resonance), range: -1...1)
                    LabeledSlider(title: "Warmth", value: bind(\.voice.warmth), range: 0...1)
                    LabeledSlider(title: "Breathiness", value: bind(\.voice.breathiness), range: 0...1)
                    LabeledSlider(title: "Grit", value: bind(\.voice.grit), range: 0...1)
                    Toggle("Noise reduction (Apple voice processing)", isOn: bind(\.voice.noiseReduction))
                    Text("Changes apply live. Noise reduction changes take effect when the engine restarts.").font(.caption2).foregroundStyle(.secondary)
                }
                .aphCard()

                VStack(alignment: .leading, spacing: 10) {
                    SectionTitle(text: "Synthetic voice-over (on-device)")
                    Picker("Voice", selection: bind(\.voice.ttsVoiceIdentifier)) {
                        Text("System default").tag(String?.none)
                        ForEach(synth.voices, id: \.identifier) { v in
                            Text(v.name + (v.voiceTraits.contains(.isPersonalVoice) ? " (Personal Voice)" : "")).tag(String?.some(v.identifier))
                        }
                    }
                    LabeledSlider(title: "Pitch", value: bind(\.voice.ttsPitch), range: 0.5...2)
                    LabeledSlider(title: "Rate", value: bind(\.voice.ttsRate), range: 0.1...0.9)
                    TextField("Text", text: $ttsText, axis: .vertical).lineLimit(2...5)
                        .padding(8).background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 10))
                    HStack {
                        Button("Speak") { synth.speak(ttsText, voice: current.voice) }.buttonStyle(RoseButtonStyle())
                        Button("Save to library") { renderTTS(current) }.buttonStyle(RoseButtonStyle(prominent: false))
                    }
                    Button("Use my Personal Voice (\(synth.personalVoiceStatus))") { synth.requestPersonalVoice() }
                        .font(.caption)
                }
                .aphCard()

                VStack(alignment: .leading, spacing: 8) {
                    SectionTitle(text: "Engine status")
                    HStack { Text("Low-latency DSP conversion"); Spacer(); FeatureStatus.implemented.pill }
                    HStack { Text("Neural speech-to-speech (Core ML)"); Spacer(); FeatureStatus.planned.pill }
                    Text("Neural conversion needs an authorised, imported voice model and a streaming pipeline not included in 0.1.6. The DSP mode preserves timing, words, laughter and emotion because it never re-synthesises speech.")
                        .font(.caption2).foregroundStyle(.secondary)
                }
                .aphCard()

                recordings
            }
            .padding()
        }
        .aphScreen("Voice Studio")
        .onChange(of: current.voice) { v in voice.apply(v) }
    }

    private var recordings: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionTitle(text: "Local voice recordings")
            let audio = media.items.filter { $0.kind == .audio }
            if audio.isEmpty { Text("No recordings yet").font(.caption).foregroundStyle(.secondary) }
            ForEach(audio) { item in
                HStack {
                    Button { play(media.url(for: item)) } label: { Image(systemName: "play.circle.fill").font(.title2) }
                    Text(item.title).font(.callout)
                    Spacer()
                    ShareLink(item: media.url(for: item)) { Image(systemName: "square.and.arrow.up") }
                    Button(role: .destructive) { media.delete(item) } label: { Image(systemName: "trash") }
                }
            }
        }
        .aphCard()
    }

    private func toggleRecord() {
        if voice.isRecording {
            if let url = voice.stopRecording() {
                media.add(fileAt: url, kind: .audio, title: "Voice \(Date().formatted(date: .abbreviated, time: .shortened))",
                          profileID: library.selectedVoiceID, transformed: voice.settings.mode != .natural,
                          disclosure: voice.settings.mode != .natural ? "Voice modified with Aphrodite Vox-X" : nil)
                message = "Saved locally"
            }
        } else {
            do { try voice.startRecording(to: Storage.temp.appendingPathComponent("voice-\(UUID().uuidString).caf")) }
            catch { message = error.localizedDescription }
        }
    }

    private func renderTTS(_ p: MorphProfile) {
        let url = Storage.temp.appendingPathComponent("tts-\(UUID().uuidString).caf")
        synth.render(ttsText, voice: p.voice, to: url) { r in
            switch r {
            case .success(let u):
                media.add(fileAt: u, kind: .audio, title: "\(p.name) voice-over", profileID: p.id, transformed: true, disclosure: "Synthetic voice")
                message = "Voice-over saved"
            case .failure(let e): message = e.localizedDescription
            }
        }
    }

    private func play(_ url: URL) {
        try? AVAudioSession.sharedInstance().setCategory(.playAndRecord, options: [.defaultToSpeaker])
        player = try? AVAudioPlayer(contentsOf: url)
        player?.play()
    }
}
