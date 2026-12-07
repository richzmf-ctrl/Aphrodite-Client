import Foundation

enum CloneMode: String, Codable, CaseIterable, Identifiable {
    case original, halfway, full
    var id: String { rawValue }
    var title: String {
        switch self {
        case .original: return "Original"
        case .halfway: return "Halfway 1:1"
        case .full: return "Full Clone"
        }
    }
    var summary: String {
        switch self {
        case .original: return "Your authentic appearance and natural (or personal) voice. No character replacement."
        case .halfway: return "The morph's complete look — face, hair, wardrobe, body — driven by your movements, with a customised version of your own voice."
        case .full: return "The morph's look and its assigned synthetic voice preset, with hair, body and clothing physics."
        }
    }
    var replacesAppearance: Bool { self != .original }
}

enum Presentation: String, Codable, CaseIterable, Identifiable {
    case masculine, feminine, neutral
    var id: String { rawValue }
    var title: String { rawValue.capitalized }
}

/// Records why a morph's appearance may be used. Aphrodite only supports
/// original fictional characters, the user themself, or characters/people
/// that have given documented permission.
enum AuthorizationKind: String, Codable, CaseIterable, Identifiable {
    case originalFictional, selfPortrait, authorizedPerson, licensedCharacter
    var id: String { rawValue }
    var title: String {
        switch self {
        case .originalFictional: return "Original fictional character"
        case .selfPortrait: return "Myself"
        case .authorizedPerson: return "Person who gave me permission"
        case .licensedCharacter: return "Licensed character"
        }
    }
}

struct AuthorizationRecord: Codable, Hashable {
    var kind: AuthorizationKind = .originalFictional
    var note: String = ""
    var confirmedAt: Date? = nil
}

struct FaceSettings: Codable, Hashable {
    var skinTone = RGBAColor(0.87, 0.68, 0.58)
    var skinSmoothness: Double = 0.3   // low = visible pores; high smoothing reads as an AI filter
    var subsurfaceWarmth: Double = 0.35
    var faceOpacity: Double = 1.0          // 1.0 = full replacement (no blending with the user's face)
    var faceWidth: Double = 1.0
    var jawWidth: Double = 1.0
    var chinLength: Double = 0.0
    var noseScale: Double = 1.0
    var lipTint = RGBAColor(0.78, 0.42, 0.45)
    var useReferenceTexture: Bool = true
    var textureScale: Double = 1.0
    var textureOffsetX: Double = 0.0
    var textureOffsetY: Double = 0.0
    var morphEyes: Bool = false
    var eyeColor = RGBAColor(0.32, 0.22, 0.14)
}

enum HairLength: String, Codable, CaseIterable, Identifiable {
    case short, medium, long, veryLong
    var id: String { rawValue }
    var title: String { self == .veryLong ? "Very long" : rawValue.capitalized }
    var meters: Float {
        switch self { case .short: return 0.09; case .medium: return 0.2; case .long: return 0.36; case .veryLong: return 0.52 }
    }
}

enum HairTexture: String, Codable, CaseIterable, Identifiable {
    case straight, wavy, curly
    var id: String { rawValue }
    var title: String { rawValue.capitalized }
}

enum HairStyle: String, Codable, CaseIterable, Identifiable {
    case loose, ponytail, sidePart, overShoulder, tuckedBehindEar
    var id: String { rawValue }
    var title: String {
        switch self {
        case .loose: return "Loose"
        case .ponytail: return "Ponytail"
        case .sidePart: return "Side part"
        case .overShoulder: return "Over shoulder"
        case .tuckedBehindEar: return "Tucked behind ear"
        }
    }
}

struct HairSettings: Codable, Hashable {
    var length: HairLength = .medium
    var texture: HairTexture = .straight
    var style: HairStyle = .loose
    var color = RGBAColor(0.24, 0.15, 0.10)
    var highlightColor = RGBAColor(0.62, 0.44, 0.30)
    var highlightAmount: Double = 0.2
    var density: Double = 0.7
    var hairlineHeight: Double = 0.5
    var strandWidth: Double = 0.5
    var gravity: Double = 1.0
    var stiffness: Double = 0.35
    var damping: Double = 0.08
    var bounce: Double = 0.4
    var wind: Double = 0.0
    var handInteraction: Bool = true
    var shoulderCollision: Bool = true
    var physicsEnabled: Bool = true
}

struct BodySettings: Codable, Hashable {
    var presentation: Presentation = .neutral
    var height: Double = 1.70
    var shoulderWidth: Double = 1.0
    var chest: Double = 1.0
    var waist: Double = 1.0
    var hips: Double = 1.0
    var armLength: Double = 1.0
    var legLength: Double = 1.0
    var bodyPhysics: Bool = true
    var skinTone = RGBAColor(0.87, 0.68, 0.58)
}

enum VoiceMode: String, Codable, CaseIterable, Identifiable {
    case natural, customizedMasculine, customizedFeminine, syntheticPreset, custom
    var id: String { rawValue }
    var title: String {
        switch self {
        case .natural: return "Original voice"
        case .customizedMasculine: return "Customised masculine"
        case .customizedFeminine: return "Customised feminine"
        case .syntheticPreset: return "Morph synthetic preset"
        case .custom: return "Custom DSP"
        }
    }
}

struct VoiceSettings: Codable, Hashable {
    var mode: VoiceMode = .natural
    var pitchCents: Double = 0          // -1200 … +1200
    var formant: Double = 0             // -1 (darker) … +1 (brighter)
    var resonance: Double = 0           // -1 (chest) … +1 (head)
    var warmth: Double = 0              // texture: low-mid body
    var breathiness: Double = 0         // texture: air band
    var grit: Double = 0                // texture: subtle saturation
    var noiseReduction: Bool = true
    var ttsVoiceIdentifier: String? = nil   // synthetic voice used for voice-overs
    var ttsPitch: Double = 1.0
    var ttsRate: Double = 0.5
    var authorizedModelID: String? = nil    // imported Core ML voice model (if any)

    static func preset(_ mode: VoiceMode) -> VoiceSettings {
        var v = VoiceSettings(); v.mode = mode
        switch mode {
        case .natural, .custom: break
        case .customizedMasculine:
            v.pitchCents = -350; v.formant = -0.45; v.resonance = -0.4; v.warmth = 0.35
        case .customizedFeminine:
            v.pitchCents = 420; v.formant = 0.5; v.resonance = 0.45; v.breathiness = 0.3
        case .syntheticPreset:
            v.pitchCents = 0; v.formant = 0.2
        }
        return v
    }
}

enum GarmentCategory: String, Codable, CaseIterable, Identifiable {
    case top, bottom, dress, outerwear, accessory, hat
    var id: String { rawValue }
    var title: String { rawValue.capitalized }
}

enum FabricPattern: String, Codable, CaseIterable, Identifiable {
    case solid, stripes, checks, dots, gradient, texture
    var id: String { rawValue }
    var title: String { rawValue.capitalized }
}

enum FabricMaterial: String, Codable, CaseIterable, Identifiable {
    case cotton, silk, satin, denim, leather, knit
    var id: String { rawValue }
    var title: String { rawValue.capitalized }
    var roughness: Double {
        switch self { case .cotton: return 0.85; case .silk: return 0.35; case .satin: return 0.25
        case .denim: return 0.9; case .leather: return 0.45; case .knit: return 0.95 }
    }
    var stiffness: Float {
        switch self { case .silk, .satin: return 0.15; case .cotton, .knit: return 0.35; case .denim: return 0.7; case .leather: return 0.8 }
    }
}

struct WardrobeItem: Codable, Hashable, Identifiable {
    var id = UUID()
    var name: String
    var category: GarmentCategory
    var color: RGBAColor
    var secondaryColor = RGBAColor(1, 1, 1)
    var pattern: FabricPattern = .solid
    var material: FabricMaterial = .cotton
    var physics: Bool = true
    var length: Double = 0.5            // garment drape length factor (0…1)
    var textureFile: String? = nil      // imported texture (stored in the profile folder)
    var modelFile: String? = nil        // imported USDZ asset
}

struct WardrobeSettings: Codable, Hashable {
    var items: [WardrobeItem] = []
    var equipped: [UUID] = []
}

struct CreatorLink: Codable, Hashable, Identifiable {
    var id = UUID()
    var platform: String
    var handle: String
    var url: String
    var disclosedAsVirtual: Bool = true
}

struct RenderingPreferences: Codable, Hashable {
    var defaultCloneMode: CloneMode = .halfway
    var preferredMode: PerformanceMode = .balanced
    var lightingEnhancement: Bool = false
    var environmentLighting: Bool = true
}

struct HistoryEntry: Codable, Hashable {
    var date: Date
    var change: String
}

struct MorphProfile: Codable, Hashable, Identifiable {
    var id: UUID
    var morphID: String
    var name: String
    var isBuiltIn: Bool
    var isOriginal: Bool
    var authorization: AuthorizationRecord
    var referenceImages: [String]
    var face: FaceSettings
    var body: BodySettings
    var hair: HairSettings
    var voice: VoiceSettings
    var wardrobe: WardrobeSettings
    var creatorLinks: [CreatorLink]
    var photoIDs: [UUID]
    var videoIDs: [UUID]
    var rendering: RenderingPreferences
    var notes: String
    var createdAt: Date
    var modifiedAt: Date
    var history: [HistoryEntry]

    init(name: String, isBuiltIn: Bool = false, isOriginal: Bool = false) {
        id = UUID()
        morphID = MorphProfile.makeMorphID()
        self.name = name
        self.isBuiltIn = isBuiltIn
        self.isOriginal = isOriginal
        authorization = AuthorizationRecord(kind: isOriginal ? .selfPortrait : .originalFictional)
        referenceImages = []
        face = FaceSettings(); body = BodySettings(); hair = HairSettings(); voice = VoiceSettings()
        wardrobe = WardrobeSettings(); creatorLinks = []; photoIDs = []; videoIDs = []
        rendering = RenderingPreferences(); notes = ""
        createdAt = Date(); modifiedAt = createdAt
        history = [HistoryEntry(date: createdAt, change: "Created")]
    }

    static func makeMorphID() -> String {
        let chars = Array("ABCDEFGHJKLMNPQRSTUVWXYZ23456789")
        return "APH-" + String((0..<6).map { _ in chars.randomElement()! })
    }

    enum CodingKeys: String, CodingKey {
        case id, morphID, name, isBuiltIn, isOriginal, authorization, referenceImages, face, body, hair, voice,
             wardrobe, creatorLinks, photoIDs, videoIDs, rendering, notes, createdAt, modifiedAt, history
        // Windows edition aliases
        case characterName, morphId
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.value(.id, UUID())
        morphID = c.value(.morphID, c.value(.morphId, MorphProfile.makeMorphID()))
        name = c.value(.name, c.value(.characterName, "Imported Morph"))
        isBuiltIn = c.value(.isBuiltIn, false)
        isOriginal = c.value(.isOriginal, false)
        authorization = c.value(.authorization, AuthorizationRecord())
        referenceImages = c.value(.referenceImages, [])
        face = c.value(.face, FaceSettings())
        body = c.value(.body, BodySettings())
        hair = c.value(.hair, HairSettings())
        voice = c.value(.voice, VoiceSettings())
        wardrobe = c.value(.wardrobe, WardrobeSettings())
        creatorLinks = c.value(.creatorLinks, [])
        photoIDs = c.value(.photoIDs, [])
        videoIDs = c.value(.videoIDs, [])
        rendering = c.value(.rendering, RenderingPreferences())
        notes = c.value(.notes, "")
        createdAt = c.value(.createdAt, Date())
        modifiedAt = c.value(.modifiedAt, Date())
        history = c.value(.history, [])
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id); try c.encode(morphID, forKey: .morphID); try c.encode(name, forKey: .name)
        try c.encode(isBuiltIn, forKey: .isBuiltIn); try c.encode(isOriginal, forKey: .isOriginal)
        try c.encode(authorization, forKey: .authorization); try c.encode(referenceImages, forKey: .referenceImages)
        try c.encode(face, forKey: .face); try c.encode(body, forKey: .body); try c.encode(hair, forKey: .hair)
        try c.encode(voice, forKey: .voice); try c.encode(wardrobe, forKey: .wardrobe)
        try c.encode(creatorLinks, forKey: .creatorLinks); try c.encode(photoIDs, forKey: .photoIDs)
        try c.encode(videoIDs, forKey: .videoIDs); try c.encode(rendering, forKey: .rendering)
        try c.encode(notes, forKey: .notes); try c.encode(createdAt, forKey: .createdAt)
        try c.encode(modifiedAt, forKey: .modifiedAt); try c.encode(history, forKey: .history)
    }

    mutating func touch(_ change: String) {
        modifiedAt = Date()
        history.append(HistoryEntry(date: modifiedAt, change: change))
        if history.count > 200 { history.removeFirst(history.count - 200) }
    }

    // MARK: Built-in profiles

    static func makeOriginal() -> MorphProfile {
        var p = MorphProfile(name: "Original", isBuiltIn: true, isOriginal: true)
        p.morphID = "APH-ORIGIN"
        p.rendering.defaultCloneMode = .original
        p.notes = "Your authentic appearance and natural voice."
        return p
    }

    static func makeApollo() -> MorphProfile {
        var p = MorphProfile(name: "Apollo", isBuiltIn: true)
        p.morphID = "APH-APOLLO"
        p.notes = "Customizable masculine morph. Original fictional character."
        p.face.skinTone = RGBAColor(0.80, 0.60, 0.48)
        p.face.jawWidth = 1.12; p.face.faceWidth = 1.04; p.face.chinLength = 0.15
        p.face.lipTint = RGBAColor(0.66, 0.44, 0.42)
        p.hair = HairSettings(length: .short, texture: .wavy, style: .sidePart,
                              color: RGBAColor(0.42, 0.30, 0.16), highlightColor: RGBAColor(0.78, 0.62, 0.38),
                              highlightAmount: 0.3, density: 0.8, hairlineHeight: 0.45)
        p.body = BodySettings(presentation: .masculine, height: 1.85, shoulderWidth: 1.18, chest: 1.1, waist: 0.95, hips: 0.92)
        p.voice = VoiceSettings.preset(.customizedMasculine)
        p.wardrobe.items = [
            WardrobeItem(name: "Ivory chiton", category: .top, color: RGBAColor(0.95, 0.92, 0.86), secondaryColor: RGBAColor(0.83, 0.66, 0.36), pattern: .stripes, material: .cotton),
            WardrobeItem(name: "Midnight jacket", category: .outerwear, color: RGBAColor(0.10, 0.10, 0.16), material: .leather, physics: false)
        ]
        p.wardrobe.equipped = [p.wardrobe.items[0].id]
        return p
    }

    static func makeVenus() -> MorphProfile {
        var p = MorphProfile(name: "Venus", isBuiltIn: true)
        p.morphID = "APH-VENUS"
        p.notes = "Customizable feminine morph. Original fictional character."
        p.face.skinTone = RGBAColor(0.94, 0.78, 0.70)
        p.face.jawWidth = 0.9; p.face.faceWidth = 0.96; p.face.chinLength = -0.1; p.face.noseScale = 0.92
        p.face.lipTint = RGBAColor(0.82, 0.36, 0.42)
        p.hair = HairSettings(length: .long, texture: .wavy, style: .loose,
                              color: RGBAColor(0.55, 0.30, 0.18), highlightColor: RGBAColor(0.93, 0.70, 0.55),
                              highlightAmount: 0.35, density: 0.85, hairlineHeight: 0.55)
        p.body = BodySettings(presentation: .feminine, height: 1.68, shoulderWidth: 0.9, chest: 1.05, waist: 0.85, hips: 1.1)
        p.voice = VoiceSettings.preset(.customizedFeminine)
        p.wardrobe.items = [
            WardrobeItem(name: "Rose silk dress", category: .dress, color: RGBAColor(0.85, 0.52, 0.55), material: .silk, length: 0.8),
            WardrobeItem(name: "Burgundy satin top", category: .top, color: RGBAColor(0.42, 0.06, 0.14), material: .satin)
        ]
        p.wardrobe.equipped = [p.wardrobe.items[0].id]
        return p
    }
}
