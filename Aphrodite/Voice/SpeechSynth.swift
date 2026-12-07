import AVFoundation

/// Synthetic morph voices for voice-overs (on-device AVSpeechSynthesizer),
/// including Apple Personal Voice when the user authorises it.
final class SpeechSynth: NSObject, ObservableObject {
    @Published private(set) var voices: [AVSpeechSynthesisVoice] = []
    @Published private(set) var personalVoiceStatus = "Not requested"
    @Published private(set) var isSpeaking = false
    private let synth = AVSpeechSynthesizer()
    private var writeSynth: AVSpeechSynthesizer?

    override init() {
        super.init()
        refresh()
    }

    func refresh() {
        voices = AVSpeechSynthesisVoice.speechVoices()
            .filter { $0.language.hasPrefix("en") || $0.voiceTraits.contains(.isPersonalVoice) }
            .sorted { $0.name < $1.name }
    }

    func requestPersonalVoice() {
        AVSpeechSynthesizer.requestPersonalVoiceAuthorization { status in
            DispatchQueue.main.async {
                switch status {
                case .authorized: self.personalVoiceStatus = "Authorised"
                case .denied: self.personalVoiceStatus = "Denied"
                case .unsupported: self.personalVoiceStatus = "Unsupported on this device"
                case .notDetermined: self.personalVoiceStatus = "Not determined"
                @unknown default: self.personalVoiceStatus = "Unknown"
                }
                self.refresh()
            }
        }
    }

    private func utterance(_ text: String, _ v: VoiceSettings) -> AVSpeechUtterance {
        let u = AVSpeechUtterance(string: text)
        if let id = v.ttsVoiceIdentifier, let voice = AVSpeechSynthesisVoice(identifier: id) { u.voice = voice }
        u.pitchMultiplier = Float(max(0.5, min(2, v.ttsPitch)))
        u.rate = Float(max(Double(AVSpeechUtteranceMinimumSpeechRate), min(Double(AVSpeechUtteranceMaximumSpeechRate), v.ttsRate)))
        return u
    }

    func speak(_ text: String, voice: VoiceSettings) {
        synth.stopSpeaking(at: .immediate)
        synth.speak(utterance(text, voice))
    }

    func stop() { synth.stopSpeaking(at: .immediate) }

    /// Renders a voice-over to a local audio file.
    func render(_ text: String, voice: VoiceSettings, to url: URL, completion: @escaping (Result<URL, Error>) -> Void) {
        let s = AVSpeechSynthesizer()
        writeSynth = s
        var file: AVAudioFile?
        var finished = false
        s.write(utterance(text, voice)) { buffer in
            guard let pcm = buffer as? AVAudioPCMBuffer else { return }
            if pcm.frameLength == 0 {
                if !finished {
                    finished = true
                    DispatchQueue.main.async { completion(file != nil ? .success(url) : .failure(NSError(domain: "Vox-X", code: 3, userInfo: [NSLocalizedDescriptionKey: "No audio produced"]))) }
                }
                return
            }
            do {
                if file == nil { file = try AVAudioFile(forWriting: url, settings: pcm.format.settings, commonFormat: pcm.format.commonFormat, interleaved: pcm.format.isInterleaved) }
                try file?.write(from: pcm)
            } catch {
                if !finished { finished = true; DispatchQueue.main.async { completion(.failure(error)) } }
            }
        }
    }
}
