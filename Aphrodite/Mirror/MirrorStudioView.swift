import SwiftUI
import ARKit
import ReplayKit

struct ARMirrorContainer: UIViewRepresentable {
    let engine: MirrorEngine
    func makeUIView(context: Context) -> ARSCNView { engine.sceneView }
    func updateUIView(_ uiView: ARSCNView, context: Context) {}
}

/// APHRODITE'S MIRROR — the Morph Studio.
struct MirrorStudioView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject var library: MorphLibrary
    @EnvironmentObject var settings: AppSettings
    @EnvironmentObject var voice: VoiceEngine
    @EnvironmentObject var media: MediaLibrary
    @EnvironmentObject var monitor: DeviceMonitor
    @EnvironmentObject var benchmarks: BenchmarkStore

    @StateObject private var engine = MirrorEngine()
    @StateObject private var recorder = MirrorRecorder()
    @StateObject private var broadcast = BroadcastController()

    @State private var side: MirrorEngine.CameraSide = .front
    @State private var rehearsal = false
    @State private var showControls = true
    @State private var showSettings = false
    @State private var showHandDots = true
    @State private var flipHands = false
    @State private var voiceOn = false
    @State private var toast: String?
    @State private var comparing = false
    @State private var wind: Double = 0
    @State private var stoppedByUser = false
    @State private var pausedOutput = false

    private var effective: (mode: PerformanceMode, pause: Bool) {
        PerformanceGovernor.effectiveMode(requested: settings.performanceMode == .cinema ? .aaaLive : settings.performanceMode,
                                          thermal: PerformanceGovernor.thermal(monitor.thermalState),
                                          recentMemoryWarning: (monitor.lastMemoryWarning.map { Date().timeIntervalSince($0) < 60 } ?? false),
                                          lowPower: monitor.lowPowerMode, adaptive: settings.adaptiveQuality)
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            ARMirrorContainer(engine: engine).ignoresSafeArea()

            if library.cloneMode == .original && library.appearance.rendering.lightingEnhancement && engine.isRunning {
                RingLight().allowsHitTesting(false)
            }

            if showHandDots && !engine.outputHidden {
                ZStack {
                    ForEach(Array(engine.handOverlay.enumerated()), id: \.offset) { _, p in
                        Circle().fill(Theme.pink.opacity(0.8)).frame(width: 7, height: 7).position(p)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .ignoresSafeArea()
                .allowsHitTesting(false)
            }

            if engine.outputHidden && library.cloneMode.replacesAppearance || stoppedByUser || !engine.isRunning {
                NeutralPlaceholder(message: placeholderMessage)
            }

            VStack(spacing: 10) {
                topBar
                if rehearsal { StatusPill(text: "PRIVATE REHEARSAL — NOTHING IS SAVED", kind: .warn) }
                if let e = engine.errorMessage { Text(e).font(.footnote).padding(8).background(.black.opacity(0.6)).clipShape(RoundedRectangle(cornerRadius: 10)) }
                Spacer()
                if let toast { Text(toast).font(.footnote.weight(.semibold)).padding(10).background(.ultraThinMaterial).clipShape(Capsule()) }
                if showControls { bottomControls }
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 8)
        }
        .statusBarHidden()
        .onAppear(perform: startUp)
        .onDisappear {
            if recorder.isRecording { recorder.stop(voice: voice) { _ in } }
            engine.stop()
            if !voiceOn { voice.stop() }
        }
        .onChange(of: library.profiles) { _ in pushConfig() }
        .onChange(of: library.selectedAppearanceID) { _ in pushConfig() }
        .onChange(of: library.selectedVoiceID) { _ in pushConfig(); applyVoice() }
        .onChange(of: library.cloneMode) { _ in pushConfig(); applyVoice(); library.persist() }
        .onChange(of: settings.performanceMode) { _ in pushConfig() }
        .onChange(of: monitor.thermalState) { _ in
            pushConfig()
            if effective.pause { engine.stop(); showToast("Critical temperature — rendering paused to protect your iPhone") }
        }
        .onChange(of: flipHands) { _ in pushConfig() }
        .onChange(of: wind) { _ in pushConfig() }
        .onChange(of: settings.mirrorPhotoReal) { _ in pushConfig() }
        .onChange(of: settings.mirrorPhotoRealHair) { _ in pushConfig() }
        .onChange(of: settings.mirrorKeepRealEyes) { _ in pushConfig() }
        .sheet(isPresented: $showSettings) {
            MirrorSettingsSheet(showHandDots: $showHandDots, flipHands: $flipHands, wind: $wind)
                .presentationDetents([.medium, .large])
        }
    }

    private var placeholderMessage: String {
        if stoppedByUser { return "Emergency stop — camera off.\nTap the shutter to restart." }
        if !engine.isRunning { return engine.errorMessage == nil ? "Starting camera…" : "Camera unavailable" }
        if pausedOutput { return "Output paused" }
        return "Tracking lost — output paused. Look at the camera to resume."
    }

    // MARK: Top bar

    private var topBar: some View {
        HStack(spacing: 8) {
            Button { dismiss() } label: { Image(systemName: "xmark").font(.headline).frame(width: 36, height: 36) }
                .background(.ultraThinMaterial, in: Circle())
                .disabled(recorder.isRecording)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    MirrorIcon(size: 16)
                    Text("WAN X LIVE").font(.caption.weight(.heavy)).tracking(1.5).foregroundStyle(Theme.roseGold)
                }
                Text(String(format: "%.0f FPS  •  min %.0f", engine.stats.fps, engine.stats.minFPS)).font(.caption2.monospacedDigit())
                Text(engine.stats.trackingMessage).font(.caption2).foregroundStyle(engine.stats.faceTracked ? Theme.success : Theme.warning)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 2) {
                Label(monitor.thermalDescription, systemImage: "thermometer.medium")
                    .foregroundStyle(monitor.thermalState.rawValue >= 2 ? Theme.danger : .white)
                Label(monitor.batteryDescription, systemImage: "battery.75")
                Text("Mode: \(effective.mode.title)").foregroundStyle(Theme.roseGold)
            }
            .font(.caption2)
            Button {
                emergencyStop()
            } label: {
                Text("STOP").font(.caption.weight(.black)).padding(.horizontal, 10).frame(height: 36)
                    .background(Theme.danger, in: Capsule()).foregroundStyle(.white)
            }
            .accessibilityLabel("Emergency stop")
        }
        .padding(10)
        .background(.black.opacity(0.45), in: RoundedRectangle(cornerRadius: 18))
    }

    // MARK: Bottom controls

    private var bottomControls: some View {
        VStack(spacing: 10) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(library.profiles) { p in
                        Button { library.selectedAppearanceID = p.id; library.persist() } label: {
                            Text(p.name).font(.caption.weight(.semibold)).padding(.horizontal, 12).padding(.vertical, 7)
                                .background(Capsule().fill(p.id == library.selectedAppearanceID ? AnyShapeStyle(Theme.roseGradient) : AnyShapeStyle(Color.white.opacity(0.12))))
                                .foregroundStyle(p.id == library.selectedAppearanceID ? Theme.ink : .white)
                        }
                        .disabled(recorder.isRecording)
                    }
                }
            }
            Picker("Clone mode", selection: $library.cloneMode) {
                ForEach(CloneMode.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .disabled(recorder.isRecording)
            HStack {
                Picker("Render", selection: $settings.mirrorPhotoReal) {
                    Text("Photo face").tag(true)
                    Text("3D avatar").tag(false)
                }
                .pickerStyle(.segmented)
                if settings.mirrorPhotoReal {
                    Button { engine.recalibratePhotoFace() } label: { Image(systemName: "scope").frame(width: 32, height: 32) }
                        .background(.ultraThinMaterial, in: Circle())
                        .accessibilityLabel("Recalibrate photo face")
                }
            }
            .disabled(recorder.isRecording)
            if settings.mirrorPhotoReal && library.cloneMode.replacesAppearance && library.appearance.authorization.confirmedAt == nil {
                Text("Photo face needs this morph's authorization confirmed in the Morph Library.").font(.caption2).foregroundStyle(Theme.warning)
            }

            HStack {
                Menu {
                    ForEach(library.profiles) { p in
                        Button(p.name + (p.id == library.selectedVoiceID ? " ✓" : "")) { library.selectedVoiceID = p.id; library.persist() }
                    }
                } label: {
                    Label("Voice: \(library.cloneMode == .full ? library.appearance.name : library.voiceProfile.name)", systemImage: "waveform")
                        .font(.caption.weight(.semibold))
                }
                .disabled(library.cloneMode == .full)
                Spacer()
                Toggle(isOn: $voiceOn) { Text("Vox-X").font(.caption) }
                    .toggleStyle(.button).tint(Theme.roseGold)
                    .onChange(of: voiceOn) { on in toggleVoice(on) }
                Toggle(isOn: $rehearsal) { Text("Rehearsal").font(.caption) }
                    .toggleStyle(.button).tint(Theme.warning)
                    .disabled(recorder.isRecording)
            }

            HStack(spacing: 18) {
                circleButton("arrow.triangle.2.circlepath.camera", "Switch camera") {
                    side = side == .front ? .rear : .front
                    engine.start(side)
                }
                .disabled(recorder.isRecording)
                circleButton("slider.horizontal.3", "Settings") { showSettings = true }
                Button(action: capturePhoto) {
                    Circle().strokeBorder(Theme.roseGold, lineWidth: 4).frame(width: 66, height: 66)
                        .overlay(Circle().fill(.white).padding(9))
                }
                .accessibilityLabel("Capture photo")
                .disabled(rehearsal)
                Button(action: toggleRecording) {
                    ZStack {
                        Circle().strokeBorder(.white, lineWidth: 3).frame(width: 52, height: 52)
                        RoundedRectangle(cornerRadius: recorder.isRecording ? 4 : 20).fill(Theme.danger)
                            .frame(width: recorder.isRecording ? 20 : 38, height: recorder.isRecording ? 20 : 38)
                    }
                }
                .accessibilityLabel(recorder.isRecording ? "Stop recording" : "Record video")
                .disabled(rehearsal)
                compareButton
            }
            if recorder.isRecording {
                Text(String(format: "● REC %02d:%02d", Int(recorder.elapsed) / 60, Int(recorder.elapsed) % 60))
                    .font(.caption.monospacedDigit().weight(.bold)).foregroundStyle(Theme.danger)
            }
            HStack {
                Button(broadcast.isLive ? "End LIVE" : "Go LIVE") { broadcast.isLive ? broadcast.stop() : broadcast.start() }
                    .buttonStyle(RoseButtonStyle(prominent: !broadcast.isLive))
                    .disabled(rehearsal)
                Text(broadcast.status).font(.caption2).foregroundStyle(.secondary).lineLimit(2)
                Spacer()
                Text("Hands \(engine.stats.handCount) • \(engine.stats.gesture.rawValue)").font(.caption2)
            }
        }
        .padding(12)
        .background(.black.opacity(0.5), in: RoundedRectangle(cornerRadius: 22))
        .foregroundStyle(.white)
    }

    private var compareButton: some View {
        Image(systemName: comparing ? "person.fill" : "person.and.background.dotted")
            .font(.title3).frame(width: 48, height: 48)
            .background(.ultraThinMaterial, in: Circle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { _ in
                    guard !recorder.isRecording && !broadcast.isLive, !comparing else { return }
                    comparing = true; engine.setComparing(true)
                }
                .onEnded { _ in comparing = false; engine.setComparing(false) })
            .opacity(recorder.isRecording || broadcast.isLive ? 0.3 : 1)
            .accessibilityLabel("Hold to compare original and morph")
    }

    private func circleButton(_ icon: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.title3).frame(width: 48, height: 48).background(.ultraThinMaterial, in: Circle())
        }
        .accessibilityLabel(label)
    }

    // MARK: Actions

    private func startUp() {
        engine.onBenchmark = { sample in DispatchQueue.main.async { benchmarks.add(sample) } }
        pushConfig()
        engine.start(side)
    }

    private func pushConfig() {
        let p = library.appearance
        let budget = RenderBudget.forMode(effective.mode)
        let equipped = p.wardrobe.items.first { p.wardrobe.equipped.contains($0.id) && $0.category != .hat && $0.category != .accessory }
        let garmentTex = equipped?.textureFile.flatMap { UIImage(contentsOfFile: library.assetURL($0, in: p).path) }
        engine.apply(MirrorConfiguration(profile: p, faceTexture: library.faceTexture(for: p), cloneMode: library.cloneMode,
                                         budget: budget, garment: equipped, garmentTexture: garmentTex,
                                         paused: pausedOutput || effective.pause, flipHandX: flipHands, wind: Float(wind),
                                         photoReal: settings.mirrorPhotoReal,
                                         // A real reference photo is only used once its authorization is confirmed.
                                         referencePhoto: p.authorization.confirmedAt == nil ? nil
                                            : p.referenceImages.first.flatMap { library.referenceImage($0, of: p) },
                                         photoRealHair: settings.mirrorPhotoRealHair, keepRealEyes: settings.mirrorKeepRealEyes))
    }

    private func applyVoice() {
        voice.apply(library.effectiveVoice)
    }

    private func toggleVoice(_ on: Bool) {
        if on {
            VoiceEngine.requestPermission { ok in
                guard ok else { voiceOn = false; showToast("Microphone permission is required for Vox-X"); return }
                applyVoice()
                voice.start(lowLatency: true, overlap: RenderBudget.forMode(effective.mode).timePitchOverlap)
                voice.monitoring = true
                showToast("Vox-X on — use headphones to avoid feedback")
            }
        } else {
            voice.monitoring = false
            if !recorder.isRecording { voice.stop() }
        }
    }

    private func emergencyStop() {
        if recorder.isRecording { recorder.stop(voice: voice) { _ in } }
        broadcast.stop()
        engine.stop()
        voice.stop(); voiceOn = false
        stoppedByUser = true
        showToast("Emergency stop: camera, microphone and output halted")
    }

    private func capturePhoto() {
        if stoppedByUser || !engine.isRunning { stoppedByUser = false; engine.start(side); return }
        guard let img = engine.snapshot() else { showToast("Nothing to capture — output is paused"); return }
        let transformed = library.cloneMode.replacesAppearance
        let disclosure = transformed && settings.autoDisclosure ? "AI-modified with APHRODITE WAN X (\(library.appearance.name))" : nil
        let final = disclosure != nil ? DisclosureStamp.apply(to: img, text: "AI-modified • Aphrodite") : img
        if let item = media.add(image: final, title: "\(library.appearance.name) capture", profileID: library.appearance.id,
                                transformed: transformed, disclosure: disclosure) {
            showToast("Photo saved to Aphrodite library")
            if settings.saveCapturesToPhotos { MediaLibrary.saveToPhotos(media.url(for: item), isVideo: false) { showToast($0) } }
        }
    }

    private func toggleRecording() {
        if recorder.isRecording {
            recorder.stop(voice: voice) { result in
                if !voiceOn { voice.stop() }
                switch result {
                case .success(let url):
                    let transformed = library.cloneMode.replacesAppearance
                    if let item = media.add(fileAt: url, kind: .video, title: "\(library.appearance.name) video", profileID: library.appearance.id,
                                            transformed: transformed, disclosure: transformed ? "AI-modified with APHRODITE WAN X" : nil) {
                        showToast("Video saved to Aphrodite library")
                        if settings.saveCapturesToPhotos { MediaLibrary.saveToPhotos(media.url(for: item), isVideo: true) { showToast($0) } }
                    }
                case .failure(let e): showToast("Recording failed: \(e.localizedDescription)")
                }
            }
        } else {
            VoiceEngine.requestPermission { ok in
                if ok { applyVoice(); if !voice.isRunning { voice.start(overlap: RenderBudget.forMode(effective.mode).timePitchOverlap) } }
                recorder.start(voice: voice)
                if let e = recorder.lastError { showToast(e) }
            }
        }
    }

    private func showToast(_ s: String) {
        toast = s
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { if toast == s { toast = nil } }
    }
}

struct NeutralPlaceholder: View {
    let message: String
    var body: some View {
        ZStack {
            AphroditeBackground()
            VStack(spacing: 14) {
                MirrorIcon(size: 72)
                Text(message).font(Theme.label(15)).multilineTextAlignment(.center).foregroundStyle(Theme.roseGoldLight).padding(.horizontal, 40)
            }
        }
        .transition(.opacity)
    }
}

/// Original-mode lighting enhancement: a soft on-screen ring light that physically lights the face.
struct RingLight: View {
    var body: some View {
        RoundedRectangle(cornerRadius: 50)
            .strokeBorder(LinearGradient(colors: [.white, Theme.pink.opacity(0.9), .white], startPoint: .top, endPoint: .bottom), lineWidth: 34)
            .blur(radius: 6)
            .ignoresSafeArea()
    }
}

struct MirrorSettingsSheet: View {
    @EnvironmentObject var library: MorphLibrary
    @EnvironmentObject var settings: AppSettings
    @Binding var showHandDots: Bool
    @Binding var flipHands: Bool
    @Binding var wind: Double

    var body: some View {
        NavigationStack {
            Form {
                Section("Rendering quality") {
                    Picker("Performance", selection: $settings.performanceMode) {
                        ForEach(PerformanceMode.allCases) { Text($0.title).tag($0) }
                    }
                    Toggle("Adaptive quality (thermal / memory)", isOn: $settings.adaptiveQuality)
                }
                Section {
                    Toggle("Photo face (photographic)", isOn: $settings.mirrorPhotoReal)
                    Toggle("Keep my real eyes (natural blinks and gaze)", isOn: $settings.mirrorKeepRealEyes)
                    Toggle("Add 3D simulated hair over photo face", isOn: $settings.mirrorPhotoRealHair)
                } header: { Text("Photo face") } footer: {
                    Text("Warps the morph's reference photo onto your tracked face. Look straight at the camera for a moment to calibrate; tap the target button to recalibrate. Best with a sharp, front-facing, evenly lit reference photo.")
                }
                Section("Hair-X") {
                    hairControls
                    LabeledSlider(title: "Simulated wind", value: $wind, range: 0...3)
                }
                Section("Touch-X") {
                    Toggle("Show hand tracking points", isOn: $showHandDots)
                    Toggle("Flip hand mapping (calibration)", isOn: $flipHands)
                    Text("Hands are tracked in 2D by Vision and placed at head depth. Occluded fingers and true hand depth cannot be observed reliably — interactions are experimental.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Section("Original mode") {
                    Toggle("Ring-light lighting enhancement", isOn: profileBinding(\.rendering.lightingEnhancement))
                }
                Section("Capture") {
                    Toggle("Also save captures to Apple Photos", isOn: $settings.saveCapturesToPhotos)
                    Toggle("Automatic AI disclosure on transformed media", isOn: $settings.autoDisclosure)
                }
            }
            .navigationTitle("Mirror Settings")
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    @ViewBuilder private var hairControls: some View {
        Picker("Length", selection: profileBinding(\.hair.length)) { ForEach(HairLength.allCases) { Text($0.title).tag($0) } }
        Picker("Texture", selection: profileBinding(\.hair.texture)) { ForEach(HairTexture.allCases) { Text($0.title).tag($0) } }
        Picker("Style", selection: profileBinding(\.hair.style)) { ForEach(HairStyle.allCases) { Text($0.title).tag($0) } }
        ColorPicker("Hair colour", selection: profileBinding(\.hair.color).swiftUIColor)
        Toggle("Hand interaction", isOn: profileBinding(\.hair.handInteraction))
    }

    private func profileBinding<T>(_ kp: WritableKeyPath<MorphProfile, T>) -> Binding<T> {
        Binding(get: { library.appearance[keyPath: kp] }, set: { v in
            var p = library.appearance
            p[keyPath: kp] = v
            library.update(p, change: "Mirror quick edit")
        })
    }
}

/// In-app ReplayKit broadcasting to installed broadcast services (experimental).
final class BroadcastController: NSObject, ObservableObject, RPBroadcastActivityViewControllerDelegate, RPBroadcastControllerDelegate {
    @Published private(set) var isLive = false
    @Published private(set) var status = "LIVE uses installed ReplayKit broadcast services"
    private var controller: RPBroadcastController?

    func start() {
        RPBroadcastActivityViewController.load { [weak self] vc, error in
            DispatchQueue.main.async {
                guard let self else { return }
                guard let vc else { self.status = error?.localizedDescription ?? "No broadcast services installed"; return }
                vc.delegate = self
                UIApplication.shared.topViewController?.present(vc, animated: true)
            }
        }
    }

    func stop() {
        guard let controller, controller.isBroadcasting else { return }
        controller.finishBroadcast { [weak self] _ in DispatchQueue.main.async { self?.isLive = false; self?.status = "Broadcast ended" } }
    }

    func broadcastActivityViewController(_ vc: RPBroadcastActivityViewController, didFinishWith broadcastController: RPBroadcastController?, error: Error?) {
        DispatchQueue.main.async {
            vc.dismiss(animated: true)
            guard let bc = broadcastController else { self.status = error?.localizedDescription ?? "Cancelled"; return }
            self.controller = bc
            bc.delegate = self
            bc.startBroadcast { err in
                DispatchQueue.main.async {
                    self.isLive = err == nil
                    self.status = err?.localizedDescription ?? "LIVE (disclosed virtual creator broadcast)"
                }
            }
        }
    }

    func broadcastController(_ broadcastController: RPBroadcastController, didFinishWithError error: Error?) {
        DispatchQueue.main.async { self.isLive = false; self.status = error?.localizedDescription ?? "Broadcast ended" }
    }
}

extension UIApplication {
    var topViewController: UIViewController? {
        let scene = connectedScenes.compactMap { $0 as? UIWindowScene }.first
        var vc = scene?.windows.first(where: { $0.isKeyWindow })?.rootViewController
        while let p = vc?.presentedViewController { vc = p }
        return vc
    }
}

enum DisclosureStamp {
    /// Burns a visible AI-content disclosure badge into an image.
    static func apply(to image: UIImage, text: String) -> UIImage {
        let f = UIGraphicsImageRendererFormat()
        f.scale = image.scale
        let r = UIGraphicsImageRenderer(size: image.size, format: f)
        return r.image { _ in
            image.draw(at: .zero)
            let fontSize = max(14, image.size.width * 0.028)
            let attrs: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: fontSize, weight: .semibold), .foregroundColor: UIColor.white]
            let s = NSAttributedString(string: text, attributes: attrs)
            let sz = s.size()
            let pad = fontSize * 0.5
            let rect = CGRect(x: image.size.width - sz.width - pad * 3, y: image.size.height - sz.height - pad * 3,
                              width: sz.width + pad * 2, height: sz.height + pad)
            UIColor(red: 0.3, green: 0.05, blue: 0.11, alpha: 0.75).setFill()
            UIBezierPath(roundedRect: rect, cornerRadius: rect.height / 2).fill()
            s.draw(at: CGPoint(x: rect.minX + pad, y: rect.minY + pad / 2))
        }
    }
}
