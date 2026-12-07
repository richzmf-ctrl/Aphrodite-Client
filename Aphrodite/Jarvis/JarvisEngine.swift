import Foundation
#if canImport(FoundationModels)
import FoundationModels
#endif

enum JarvisDepartment: String, CaseIterable, Identifiable, Codable {
    case morphDesign, hairPhysics, voiceEngineering, characterRendering, browser, socialCreator, videoEditing,
         dating, communications, performance, privacy, qualityAssurance
    var id: String { rawValue }
    var title: String {
        switch self {
        case .morphDesign: return "Morph Design"
        case .hairPhysics: return "Hair Physics"
        case .voiceEngineering: return "Voice Engineering"
        case .characterRendering: return "Character Rendering"
        case .browser: return "Browser Assistant"
        case .socialCreator: return "Social Creator"
        case .videoEditing: return "Video Editing"
        case .dating: return "Dating Assistant"
        case .communications: return "Communications"
        case .performance: return "Performance Optimization"
        case .privacy: return "Local Privacy"
        case .qualityAssurance: return "Quality Assurance"
        }
    }
    var symbol: String {
        switch self {
        case .morphDesign: return "theatermasks"
        case .hairPhysics: return "wind"
        case .voiceEngineering: return "waveform"
        case .characterRendering: return "cube.transparent"
        case .browser: return "safari"
        case .socialCreator: return "sparkles.tv"
        case .videoEditing: return "film"
        case .dating: return "heart"
        case .communications: return "message"
        case .performance: return "speedometer"
        case .privacy: return "lock.shield"
        case .qualityAssurance: return "checkmark.seal"
        }
    }
    var instructions: String {
        let base = """
        You are J.A.R.V.I.S., the on-device assistant inside APHRODITE CLIENT, an iPhone app for creative digital-character \
        rendering, voice customisation, a web browser, a creator studio and a virtual phone number inbox. You run entirely on \
        the user's iPhone. Be concise, warm and practical. Never claim to perform actions you cannot perform. \
        Do not help deceive people: virtual characters must be disclosed, fictional dating personas stay in private simulations, \
        and you never help bypass identity verification, website security or account limits.
        """
        let focus: String
        switch self {
        case .morphDesign: focus = "Department: Morph Design. Help design original fictional characters: face shape, skin, hair, wardrobe, body proportions and voice presets."
        case .hairPhysics: focus = "Department: Hair Physics. Explain and tune Hair-X settings: length, texture, density, gravity, stiffness, damping, bounce, wind, collisions."
        case .voiceEngineering: focus = "Department: Voice Engineering. Tune Vox-X DSP: pitch in cents, formant, resonance, warmth, breathiness, grit, noise reduction."
        case .characterRendering: focus = "Department: Character Rendering. Advise on WAN X Live and Cinema: tracking, lighting, reference photos, quality modes."
        case .browser: focus = "Department: Browser Assistant. Summarise or explain web pages the user shares with you, and help them navigate."
        case .socialCreator: focus = "Department: Social Creator. Plan Reels, TikToks and Shorts, write captions and hashtags, and always include AI-content disclosure for transformed media."
        case .videoEditing: focus = "Department: Video Editing. Advise on trimming, aspect ratios (9:16, 1:1, 16:9), subtitles, pacing and export."
        case .dating: focus = "Department: Dating Assistant. Help with an authentic dating profile, bios, photo choice, respectful messages, date planning and scam awareness. Encourage honesty; the user approves every message they send."
        case .communications: focus = "Department: Communications. Explain the virtual phone number feature, provider setup (e.g. Twilio), SMS inbox and costs. Never invent messages or codes."
        case .performance: focus = "Department: Performance Optimization. Advise on LITE/BALANCED/AAA+ LIVE/CINEMA modes, thermals, battery and memory."
        case .privacy: focus = "Department: Local Privacy. Explain what stays on device, permissions, encryption, Face ID lock, offline mode and data deletion."
        case .qualityAssurance: focus = "Department: Quality Assurance. Help troubleshoot problems step by step and suggest how to test features."
        }
        return base + "\n" + focus
    }
}

struct JarvisMessage: Codable, Identifiable, Hashable {
    enum Role: String, Codable { case user, assistant, system }
    var id = UUID()
    var role: Role
    var text: String
    var date = Date()
    var engine: String?
}

/// J.A.R.V.I.S. MOBILE CORE — local intelligence only.
///
/// Backend: Apple's on-device Foundation Model (iOS 26+, Apple Intelligence devices such as
/// iPhone 16 Pro). There is **no** remote model call anywhere in this app. When the on-device
/// model is unavailable, J.A.R.V.I.S. says so honestly and falls back to a clearly-labelled
/// offline help index (not a language model).
@MainActor
final class JarvisEngine: ObservableObject {
    @Published private(set) var conversations: [JarvisDepartment: [JarvisMessage]] = [:]
    @Published var memory: [String] = []
    @Published private(set) var busy = false
    @Published private(set) var availability: (ready: Bool, detail: String) = (false, "Checking…")

    private let convURL = Storage.jarvis.appendingPathComponent("conversations.json")
    private let memURL = Storage.jarvis.appendingPathComponent("memory.json")
    private var sessions: [JarvisDepartment: AnyObject] = [:]

    init() {
        if let saved = Storage.load([String: [JarvisMessage]].self, from: convURL) {
            for (k, v) in saved { if let d = JarvisDepartment(rawValue: k) { conversations[d] = v } }
        }
        memory = Storage.load([String].self, from: memURL) ?? []
        refreshAvailability()
    }

    func refreshAvailability() {
        availability = JarvisEngine.checkAvailability()
    }

    nonisolated static func checkAvailability() -> (Bool, String) {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *) {
            switch SystemLanguageModel.default.availability {
            case .available:
                return (true, "Apple on-device foundation model — running locally on this iPhone.")
            case .unavailable(let reason):
                switch reason {
                case .deviceNotEligible: return (false, "This device is not eligible for Apple's on-device model.")
                case .appleIntelligenceNotEnabled: return (false, "Turn on Apple Intelligence in Settings › Apple Intelligence & Siri, then return here. The model runs on-device.")
                case .modelNotReady: return (false, "The on-device model is still downloading or preparing (managed by iOS). Try again later.")
                @unknown default: return (false, "On-device model unavailable: \(reason)")
                }
            }
        }
        return (false, "The local language model requires iOS 26 or later with Apple Intelligence. Update iOS to enable J.A.R.V.I.S. conversations.")
        #else
        return (false, "This build was compiled without the on-device language model SDK (FoundationModels).")
        #endif
    }

    func messages(_ d: JarvisDepartment) -> [JarvisMessage] { conversations[d] ?? [] }

    func clear(_ d: JarvisDepartment) {
        conversations[d] = []
        sessions[d] = nil
        save()
    }

    func remember(_ note: String) {
        let n = note.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !n.isEmpty else { return }
        memory.append(n)
        try? Storage.save(memory, to: memURL)
        sessions.removeAll()
    }

    func forget(at offsets: IndexSet) {
        memory.remove(atOffsets: offsets)
        try? Storage.save(memory, to: memURL)
        sessions.removeAll()
    }

    private func save() {
        var out: [String: [JarvisMessage]] = [:]
        for (k, v) in conversations { out[k.rawValue] = Array(v.suffix(200)) }
        try? Storage.save(out, to: convURL)
    }

    /// Single-shot helper used by other studios (dating, social captions). Not stored in a conversation.
    func generate(_ prompt: String, department: JarvisDepartment) async -> String {
        await respond(prompt, department: department, fresh: true).text
    }

    func send(_ text: String, department: JarvisDepartment, context: String? = nil) async {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        conversations[department, default: []].append(JarvisMessage(role: .user, text: trimmed))
        var prompt = trimmed
        if let context, !context.isEmpty { prompt = "Context from the current web page (provided by the user):\n\(context.prefix(4000))\n\nUser request: \(trimmed)" }
        busy = true
        let reply = await respond(prompt, department: department, fresh: false)
        busy = false
        conversations[department, default: []].append(reply)
        save()
    }

    private func memoryBlock() -> String {
        guard !memory.isEmpty else { return "" }
        let joined = memory.suffix(20).joined(separator: "\n- ")
        return "\nProject memory saved by the user (use when relevant):\n- " + String(joined.prefix(1500))
    }

    private func respond(_ prompt: String, department: JarvisDepartment, fresh: Bool) async -> JarvisMessage {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *), availability.ready {
            do {
                let instructions = department.instructions + memoryBlock()
                let session: LanguageModelSession
                if !fresh, let s = sessions[department] as? LanguageModelSession {
                    session = s
                } else {
                    session = LanguageModelSession(instructions: instructions)
                    if !fresh { sessions[department] = session }
                }
                do {
                    let r = try await session.respond(to: prompt)
                    return JarvisMessage(role: .assistant, text: r.content, engine: "On-device model")
                } catch {
                    // Context window full or transient issue: start a fresh session once.
                    let s2 = LanguageModelSession(instructions: instructions)
                    if !fresh { sessions[department] = s2 }
                    let r = try await s2.respond(to: prompt)
                    return JarvisMessage(role: .assistant, text: r.content, engine: "On-device model (new session)")
                }
            } catch {
                return JarvisMessage(role: .system, text: "The on-device model could not answer: \(error.localizedDescription)", engine: "Error")
            }
        }
        #endif
        return JarvisMessage(role: .assistant, text: OfflineHelp.answer(prompt, department: department, availability: availability.detail),
                             engine: "Offline help index (not an AI model)")
    }
}

/// Deterministic offline help used when no local language model is installed.
/// Clearly labelled; it never pretends to be an LLM.
enum OfflineHelp {
    static let topics: [(keys: [String], answer: String)] = [
        (["hair", "strand", "ponytail", "curl", "wind"], "Hair-X: open Hair Studio to set length, texture, style, density, gravity, stiffness, damping and bounce. Higher stiffness keeps the style; lower damping gives more swing. In the Mirror, enable Hand interaction and pinch near the hair to grab a section (experimental)."),
        (["voice", "pitch", "formant", "vox", "feminine", "masculine"], "Vox-X: open Voice Studio. Masculine preset ≈ −350 cents with darker formant; feminine ≈ +420 cents with brighter formant and presence. Use headphones while monitoring. Noise reduction uses Apple's voice processing."),
        (["track", "face", "camera", "mirror", "morph"], "WAN X Live needs the front TrueDepth camera and good, even lighting. If tracking is lost, the output pauses on a neutral placeholder by design. Add a frontal reference photo to a morph to use it as the face texture."),
        (["slow", "hot", "fps", "battery", "thermal", "lag"], "Performance: switch to LITE or BALANCED in the Performance Center, keep Adaptive quality on, avoid charging while rendering, and close other apps. FPS shown in the Mirror is measured live."),
        (["sms", "number", "twilio", "phone", "code", "verification"], "Aphrodite Connect: connect a Twilio account with an API Key (SID + secret) and your Account SID. Numbers you own appear with their SMS inbox. Messages refresh while the app is open; background push requires your own server + APNs."),
        (["model", "install", "download", "core ml", "mlmodel"], "Model Manager: import .mlmodel/.mlpackage/.mlmodelc from Files or download from a URL you trust. Models are compiled on-device, verified with SHA-256 and never sent anywhere."),
        (["privacy", "offline", "face id", "delete", "encrypt"], "Privacy: everything is stored in the app sandbox with iOS Data Protection; credentials are in the Keychain. Enable Face ID lock and Strict Offline Mode in Settings. Settings › Erase All Data permanently deletes everything."),
        (["dating", "tinder", "bio", "profile", "date"], "Dating Assistant: use the Bio Writer, Message Ideas, Photo Ranker and Scam Check tools. Keep your profile authentic; fictional morphs stay inside private practice simulations.")
    ]

    static func answer(_ prompt: String, department: JarvisDepartment, availability: String) -> String {
        let p = prompt.lowercased()
        let hits = topics.filter { t in t.keys.contains { p.contains($0) } }.map { $0.answer }
        var out = "⚠︎ Local language model not available: \(availability)\n\n"
        if hits.isEmpty {
            out += "Offline help for \(department.title): I can't hold a free conversation without the on-device model, but here are the main guides — ask about hair, voice, tracking, performance, SMS, models, privacy or dating."
        } else {
            out += hits.prefix(2).joined(separator: "\n\n")
        }
        return out
    }
}
