import AVFoundation
import Accelerate

/// VOX-X MOBILE: fully local voice customisation using AVAudioEngine DSP.
///
/// Chain: mic → (Apple voice processing: noise suppression / echo cancellation)
///        → TimePitch (pitch) → EQ (formant/resonance/texture) → saturation → record bus → speaker/headphones
///
/// Formant shifting is *approximated* with EQ (true neural formant/timbre conversion
/// needs an imported Core ML model, which is not bundled). Nothing is ever uploaded.
final class VoiceEngine: ObservableObject {
    @Published private(set) var isRunning = false
    @Published private(set) var isRecording = false
    @Published private(set) var level: Float = 0
    @Published var monitoring = false { didSet { applyMonitoring() } }
    @Published private(set) var lastError: String?
    @Published private(set) var settings = VoiceSettings()
    @Published private(set) var latencyMS: Double = 0

    private let engine = AVAudioEngine()
    private let pitch = AVAudioUnitTimePitch()
    private let eq = AVAudioUnitEQ(numberOfBands: 6)
    private let saturation = AVAudioUnitDistortion()
    private let recordBus = AVAudioMixerNode()
    private var file: AVAudioFile?
    private let fileLock = NSLock()
    private(set) var recordingStartHostTime: UInt64 = 0
    private var configured = false
    private var connectedFormat: AVAudioFormat?

    init() {
        [pitch, eq, saturation, recordBus].forEach { engine.attach($0) }
        saturation.loadFactoryPreset(.multiDecimated1)
        saturation.wetDryMix = 0
    }

    static func requestPermission(_ done: @escaping (Bool) -> Void) {
        if #available(iOS 17.0, *) {
            AVAudioApplication.requestRecordPermission { ok in DispatchQueue.main.async { done(ok) } }
        } else {
            AVAudioSession.sharedInstance().requestRecordPermission { ok in DispatchQueue.main.async { done(ok) } }
        }
    }

    func start(lowLatency: Bool = true, overlap: Float = 8) {
        guard !isRunning else { return }
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playAndRecord, mode: .videoRecording, options: [.defaultToSpeaker, .allowBluetoothA2DP, .mixWithOthers])
            try session.setPreferredIOBufferDuration(lowLatency ? 0.005 : 0.02)
            try session.setActive(true)

            let input = engine.inputNode
            if settings.noiseReduction {
                try? input.setVoiceProcessingEnabled(true)
            } else {
                try? input.setVoiceProcessingEnabled(false)
            }
            let format = input.outputFormat(forBus: 0)
            guard format.sampleRate > 0, format.channelCount > 0 else {
                throw NSError(domain: "Vox-X", code: 1, userInfo: [NSLocalizedDescriptionKey: "No microphone input is available."])
            }
            if configured, connectedFormat != format {
                // Voice processing changes the input format: rebuild the graph.
                [input, pitch, eq, saturation, recordBus].forEach { engine.disconnectNodeOutput($0) }
                configured = false
            }
            if !configured {
                connectedFormat = format
                engine.connect(input, to: pitch, format: format)
                engine.connect(pitch, to: eq, format: format)
                engine.connect(eq, to: saturation, format: format)
                engine.connect(saturation, to: recordBus, format: format)
                engine.connect(recordBus, to: engine.mainMixerNode, format: format)
                configured = true
            }
            pitch.overlap = overlap
            apply(settings)
            applyMonitoring()
            recordBus.removeTap(onBus: 0)
            recordBus.installTap(onBus: 0, bufferSize: 1024, format: recordBus.outputFormat(forBus: 0)) { [weak self] buf, when in
                self?.handle(buf, when)
            }
            engine.prepare()
            try engine.start()
            latencyMS = (session.inputLatency + session.outputLatency + session.ioBufferDuration) * 1000
            isRunning = true
            lastError = nil
        } catch {
            lastError = error.localizedDescription
            isRunning = false
        }
    }

    func stop() {
        _ = stopRecording()
        recordBus.removeTap(onBus: 0)
        engine.stop()
        isRunning = false
        level = 0
    }

    private func applyMonitoring() {
        engine.mainMixerNode.outputVolume = monitoring ? 1 : 0
    }

    /// Maps the profile's voice settings onto the DSP chain. Pure parameter mapping is in `VoiceDSP`.
    func apply(_ s: VoiceSettings) {
        settings = s
        let p = VoiceDSP.parameters(for: s)
        pitch.pitch = p.pitchCents
        pitch.rate = 1
        for (i, b) in eq.bands.enumerated() {
            guard i < p.bands.count else { b.gain = 0; b.bypass = true; continue }
            let band = p.bands[i]
            b.filterType = band.type
            b.frequency = band.frequency
            b.gain = band.gain
            b.bandwidth = band.bandwidth
            b.bypass = band.gain == 0
        }
        eq.globalGain = p.outputGain
        saturation.wetDryMix = p.saturationMix
    }

    private func handle(_ buffer: AVAudioPCMBuffer, _ when: AVAudioTime) {
        if let ch = buffer.floatChannelData?[0] {
            var rms: Float = 0
            vDSP_rmsqv(ch, 1, &rms, vDSP_Length(buffer.frameLength))
            let db = 20 * log10(max(rms, 1e-6))
            let lvl = max(0, min(1, (db + 60) / 60))
            DispatchQueue.main.async { self.level = lvl }
        }
        fileLock.lock()
        if let file {
            if recordingStartHostTime == 0 { recordingStartHostTime = when.hostTime }
            try? file.write(from: buffer)
        }
        fileLock.unlock()
    }

    /// Records the *processed* voice to a local file (CAF/PCM).
    func startRecording(to url: URL) throws {
        if !isRunning { start() }
        guard isRunning else { throw NSError(domain: "Vox-X", code: 2, userInfo: [NSLocalizedDescriptionKey: lastError ?? "Audio engine not running"]) }
        let f = try AVAudioFile(forWriting: url, settings: recordBus.outputFormat(forBus: 0).settings)
        fileLock.lock(); file = f; recordingStartHostTime = 0; fileLock.unlock()
        isRecording = true
    }

    @discardableResult
    func stopRecording() -> URL? {
        fileLock.lock()
        let url = file?.url
        file = nil
        fileLock.unlock()
        isRecording = false
        return url
    }
}

/// Pure voice parameter mapping (unit-tested).
enum VoiceDSP {
    struct Band {
        var type: AVAudioUnitEQFilterType
        var frequency: Float
        var gain: Float
        var bandwidth: Float
    }
    struct Parameters {
        var pitchCents: Float
        var bands: [Band]
        var outputGain: Float
        var saturationMix: Float
    }

    static func parameters(for s: VoiceSettings) -> Parameters {
        if s.mode == .natural {
            return Parameters(pitchCents: 0, bands: [], outputGain: 0, saturationMix: 0)
        }
        let pitch = Float(max(-1200, min(1200, s.pitchCents)))
        let f = Float(max(-1, min(1, s.formant)))
        let r = Float(max(-1, min(1, s.resonance)))
        let bands: [Band] = [
            // Formant approximation: shift spectral energy between the F1 and F2/F3 regions.
            Band(type: .parametric, frequency: 450, gain: -f * 4.5, bandwidth: 1.2),
            Band(type: .parametric, frequency: 2800, gain: f * 5, bandwidth: 1.0),
            // Resonance: chest (low shelf) vs head (high-mid).
            Band(type: .lowShelf, frequency: 180, gain: -r * 4, bandwidth: 1),
            Band(type: .parametric, frequency: 1500, gain: r * 2.5, bandwidth: 1.4),
            // Texture.
            Band(type: .parametric, frequency: 300, gain: Float(s.warmth) * 4, bandwidth: 1.5),
            Band(type: .highShelf, frequency: 7500, gain: Float(s.breathiness) * 6, bandwidth: 1)
        ]
        return Parameters(pitchCents: pitch, bands: bands, outputGain: -1.5, saturationMix: Float(s.grit) * 18)
    }
}
