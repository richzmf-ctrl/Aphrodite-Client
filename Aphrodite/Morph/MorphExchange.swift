import Foundation

/// Versioned, cross-platform Morph Profile exchange format shared with the
/// APHRODITE CLIENT Windows edition. A package is a single JSON document so it
/// can be moved through Files, AirDrop, USB or any user-approved local transfer.
///
/// {
///   "format": "aphrodite.morph", "formatVersion": 1,
///   "appVersion": "0.1.6", "platform": "iOS", "exportedAt": "...",
///   "profiles": [ { "profile": {...MorphProfile...},
///                   "assets": [ { "name": "ref-1.jpg", "role": "reference",
///                                 "sha256": "...", "data": "<base64>" } ] } ]
/// }
struct MorphPackage: Codable {
    static let formatID = "aphrodite.morph"
    static let currentVersion = 1

    struct Asset: Codable {
        var name: String
        var role: String
        var sha256: String
        var data: Data
    }
    struct Entry: Codable {
        var profile: MorphProfile
        var assets: [Asset]
    }

    var format: String = MorphPackage.formatID
    var formatVersion: Int = MorphPackage.currentVersion
    var appVersion: String = "0.1.6"
    var platform: String = "iOS"
    var exportedAt: Date = Date()
    var profiles: [Entry]

    enum ImportError: LocalizedError {
        case unrecognized, newerVersion(Int), integrity(String)
        var errorDescription: String? {
            switch self {
            case .unrecognized: return "This file is not an Aphrodite morph package or profile."
            case .newerVersion(let v): return "This package uses format version \(v), which is newer than this app supports (\(MorphPackage.currentVersion))."
            case .integrity(let n): return "Asset \(n) failed its SHA-256 integrity check. Import cancelled."
            }
        }
    }

    /// Accepts: a full package, a single bare profile (Windows "character.json"),
    /// or an array of bare profiles (Windows custom character collections).
    static func parse(_ data: Data) throws -> MorphPackage {
        let dec = Storage.decoder
        if let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            if let fmt = obj["format"] as? String, fmt == formatID {
                let v = obj["formatVersion"] as? Int ?? 1
                if v > currentVersion { throw ImportError.newerVersion(v) }
                let pkg = try dec.decode(MorphPackage.self, from: data)
                try pkg.verify()
                return pkg
            }
            if obj["collection"] != nil || obj["characters"] != nil {
                let key = obj["characters"] != nil ? "characters" : "collection"
                if let arr = obj[key], let sub = try? JSONSerialization.data(withJSONObject: arr),
                   let profiles = try? dec.decode([MorphProfile].self, from: sub) {
                    return MorphPackage(profiles: profiles.map { Entry(profile: $0, assets: []) })
                }
            }
            if obj["name"] != nil || obj["characterName"] != nil {
                let p = try dec.decode(MorphProfile.self, from: data)
                return MorphPackage(profiles: [Entry(profile: p, assets: [])])
            }
        }
        if let profiles = try? dec.decode([MorphProfile].self, from: data), !profiles.isEmpty {
            return MorphPackage(profiles: profiles.map { Entry(profile: $0, assets: []) })
        }
        throw ImportError.unrecognized
    }

    func verify() throws {
        for e in profiles {
            for a in e.assets where Storage.sha256(a.data) != a.sha256.lowercased() {
                throw ImportError.integrity(a.name)
            }
        }
    }

    func encoded() throws -> Data { try Storage.encoder.encode(self) }
}
