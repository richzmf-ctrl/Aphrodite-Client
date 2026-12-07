import Foundation
import UIKit
import Vision

/// Persistent local Morph Library. Unlimited slots, bounded only by storage.
/// Profiles are stored as JSON, assets in a per-profile folder, all with
/// iOS Data Protection (`completeFileProtection`).
final class MorphLibrary: ObservableObject {
    @Published private(set) var profiles: [MorphProfile] = []
    @Published var selectedAppearanceID: UUID?
    @Published var selectedVoiceID: UUID?
    @Published var cloneMode: CloneMode = .halfway
    @Published var lastError: String?

    private var indexURL: URL { Storage.morphs.appendingPathComponent("library.json") }

    init() { load() }

    func load() {
        if let saved = Storage.load([MorphProfile].self, from: indexURL), !saved.isEmpty {
            profiles = saved
        } else {
            profiles = [MorphProfile.makeOriginal(), MorphProfile.makeApollo(), MorphProfile.makeVenus()]
            persist()
        }
        let d = UserDefaults.standard
        selectedAppearanceID = d.string(forKey: "morph.appearance").flatMap(UUID.init) ?? profiles.dropFirst().first?.id
        selectedVoiceID = d.string(forKey: "morph.voice").flatMap(UUID.init) ?? selectedAppearanceID
        cloneMode = CloneMode(rawValue: d.string(forKey: "morph.cloneMode") ?? "") ?? .halfway
    }

    func persist() {
        do { try Storage.save(profiles, to: indexURL) } catch { lastError = error.localizedDescription }
        let d = UserDefaults.standard
        d.set(selectedAppearanceID?.uuidString, forKey: "morph.appearance")
        d.set(selectedVoiceID?.uuidString, forKey: "morph.voice")
        d.set(cloneMode.rawValue, forKey: "morph.cloneMode")
    }

    func profile(_ id: UUID?) -> MorphProfile? { profiles.first { $0.id == id } }
    var appearance: MorphProfile { profile(selectedAppearanceID) ?? profiles.first ?? MorphProfile.makeOriginal() }
    var voiceProfile: MorphProfile { profile(selectedVoiceID) ?? appearance }

    /// The voice settings that actually apply, given the clone mode rules.
    var effectiveVoice: VoiceSettings {
        switch cloneMode {
        case .original:
            return profile(profiles.first(where: { $0.isOriginal })?.id)?.voice ?? VoiceSettings()
        case .halfway:
            // Customised version of the user's own voice (masculine/feminine presentation from the voice profile).
            var v = voiceProfile.voice
            if v.mode == .syntheticPreset { v.mode = .custom }
            return v
        case .full:
            var v = appearance.voice
            if v.mode == .natural { v = VoiceSettings.preset(.syntheticPreset) }
            return v
        }
    }

    func folder(for p: MorphProfile) -> URL { Storage.morphs.appendingPathComponent(p.id.uuidString, isDirectory: true) }
    func assetURL(_ name: String, in p: MorphProfile) -> URL { folder(for: p).appendingPathComponent(name) }

    // MARK: CRUD

    @discardableResult
    func create(name: String) -> MorphProfile {
        var p = MorphProfile(name: name)
        p.voice = .preset(.custom)
        profiles.append(p)
        persist()
        return p
    }

    func update(_ p: MorphProfile, change: String = "Edited") {
        guard let i = profiles.firstIndex(where: { $0.id == p.id }) else { return }
        var copy = p
        copy.touch(change)
        profiles[i] = copy
        persist()
    }

    @discardableResult
    func duplicate(_ p: MorphProfile) -> MorphProfile {
        var c = p
        c.id = UUID(); c.morphID = MorphProfile.makeMorphID()
        c.name = p.name + " Copy"; c.isBuiltIn = false; c.isOriginal = false
        c.createdAt = Date(); c.modifiedAt = c.createdAt
        c.history = [HistoryEntry(date: c.createdAt, change: "Duplicated from \(p.morphID)")]
        c.wardrobe.items = p.wardrobe.items
        let src = folder(for: p), dst = folder(for: c)
        if FileManager.default.fileExists(atPath: src.path) { try? FileManager.default.copyItem(at: src, to: dst) }
        profiles.append(c)
        persist()
        return c
    }

    func delete(_ p: MorphProfile) {
        guard !p.isOriginal else { lastError = "The Original profile cannot be deleted."; return }
        try? FileManager.default.removeItem(at: folder(for: p))
        profiles.removeAll { $0.id == p.id }
        if selectedAppearanceID == p.id { selectedAppearanceID = profiles.first?.id }
        if selectedVoiceID == p.id { selectedVoiceID = selectedAppearanceID }
        persist()
    }

    // MARK: Reference images

    /// Stores a reference image. The face is located on-device with Vision and
    /// cropped to the region used by the WAN X face texture.
    func addReferenceImage(_ image: UIImage, to p: MorphProfile) {
        var copy = p
        let name = "ref-\(UUID().uuidString.prefix(8)).jpg"
        let normalized = image.normalizedUp()
        guard let data = normalized.jpegData(compressionQuality: 0.92) else { return }
        do {
            try Storage.write(data, to: assetURL(name, in: p))
            if let crop = MorphLibrary.faceCrop(normalized), let cd = crop.jpegData(compressionQuality: 0.92) {
                try Storage.write(cd, to: assetURL("face-" + name, in: p))
            }
            copy.referenceImages.append(name)
            update(copy, change: "Added reference image")
        } catch { lastError = error.localizedDescription }
    }

    func removeReferenceImage(_ name: String, from p: MorphProfile) {
        var copy = p
        copy.referenceImages.removeAll { $0 == name }
        try? FileManager.default.removeItem(at: assetURL(name, in: p))
        try? FileManager.default.removeItem(at: assetURL("face-" + name, in: p))
        update(copy, change: "Removed reference image")
    }

    func referenceImage(_ name: String, of p: MorphProfile) -> UIImage? {
        UIImage(contentsOfFile: assetURL(name, in: p).path)
    }

    /// The face-cropped texture for the first reference image, if one exists.
    func faceTexture(for p: MorphProfile) -> UIImage? {
        guard let first = p.referenceImages.first else { return nil }
        return UIImage(contentsOfFile: assetURL("face-" + first, in: p).path) ?? referenceImage(first, of: p)
    }

    static func faceCrop(_ image: UIImage) -> UIImage? {
        guard let cg = image.cgImage else { return nil }
        let req = VNDetectFaceRectanglesRequest()
        try? VNImageRequestHandler(cgImage: cg, options: [:]).perform([req])
        guard let face = req.results?.max(by: { $0.boundingBox.width < $1.boundingBox.width }) else { return nil }
        let W = CGFloat(cg.width), H = CGFloat(cg.height)
        let bb = face.boundingBox
        // Vision uses a lower-left origin. Expand to include forehead and chin.
        var rect = CGRect(x: bb.minX * W, y: (1 - bb.maxY) * H, width: bb.width * W, height: bb.height * H)
        rect = rect.insetBy(dx: -rect.width * 0.18, dy: -rect.height * 0.22).offsetBy(dx: 0, dy: -rect.height * 0.06)
        rect = rect.intersection(CGRect(x: 0, y: 0, width: W, height: H))
        guard let c = cg.cropping(to: rect.integral) else { return nil }
        return UIImage(cgImage: c)
    }

    // MARK: Wardrobe assets

    func importWardrobeAsset(from url: URL, into p: MorphProfile) throws -> String {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        let name = "asset-\(UUID().uuidString.prefix(6))-" + url.lastPathComponent
        let data = try Data(contentsOf: url)
        try Storage.write(data, to: assetURL(name, in: p))
        return name
    }

    // MARK: Import / Export / Backup

    func exportPackage(_ list: [MorphProfile]) throws -> URL {
        var entries: [MorphPackage.Entry] = []
        for p in list {
            var assets: [MorphPackage.Asset] = []
            let folder = folder(for: p)
            if let files = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) {
                for f in files {
                    guard let d = try? Data(contentsOf: f) else { continue }
                    let role = f.lastPathComponent.hasPrefix("ref-") ? "reference"
                        : f.lastPathComponent.hasPrefix("face-") ? "faceTexture" : "asset"
                    assets.append(.init(name: f.lastPathComponent, role: role, sha256: Storage.sha256(d), data: d))
                }
            }
            entries.append(.init(profile: p, assets: assets))
        }
        let pkg = MorphPackage(profiles: entries)
        let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
        let base = list.count == 1 ? list[0].name.replacingOccurrences(of: "/", with: "-") : "Aphrodite-Backup-\(stamp)"
        let url = Storage.exports.appendingPathComponent(base + ".aphmorph")
        try Storage.write(try pkg.encoded(), to: url, sensitive: false)
        return url
    }

    func backup() throws -> URL { try exportPackage(profiles) }

    /// Imports a package. Imported profiles always get fresh local IDs so they
    /// never overwrite existing ones; built-in flags are cleared.
    @discardableResult
    func importPackage(at url: URL) throws -> Int {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        let pkg = try MorphPackage.parse(try Data(contentsOf: url))
        return try importPackage(pkg)
    }

    @discardableResult
    func importPackage(_ pkg: MorphPackage) throws -> Int {
        var count = 0
        for e in pkg.profiles {
            var p = e.profile
            let sourceID = p.morphID
            p.id = UUID()
            p.isBuiltIn = false
            if p.isOriginal && profiles.contains(where: { $0.isOriginal }) { p.isOriginal = false }
            if profiles.contains(where: { $0.morphID == p.morphID }) { p.morphID = MorphProfile.makeMorphID() }
            for a in e.assets {
                let safe = (a.name as NSString).lastPathComponent
                try Storage.write(a.data, to: assetURL(safe, in: p))
            }
            p.history.append(HistoryEntry(date: Date(), change: "Imported from \(pkg.platform) (\(sourceID)) format v\(pkg.formatVersion)"))
            profiles.append(p)
            count += 1
        }
        persist()
        return count
    }
}

extension UIImage {
    func normalizedUp() -> UIImage {
        if imageOrientation == .up { return self }
        let r = UIGraphicsImageRenderer(size: size)
        return r.image { _ in draw(in: CGRect(origin: .zero, size: size)) }
    }

    func resized(maxDimension: CGFloat) -> UIImage {
        let scale = min(1, maxDimension / max(size.width, size.height))
        if scale >= 1 { return self }
        let s = CGSize(width: size.width * scale, height: size.height * scale)
        let fmt = UIGraphicsImageRendererFormat(); fmt.scale = 1
        return UIGraphicsImageRenderer(size: s, format: fmt).image { _ in draw(in: CGRect(origin: .zero, size: s)) }
    }
}
