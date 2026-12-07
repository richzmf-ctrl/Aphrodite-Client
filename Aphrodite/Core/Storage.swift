import Foundation
import CryptoKit

/// Local, file-protected storage. Everything lives inside the app sandbox;
/// nothing is synchronised to any cloud by Aphrodite.
enum Storage {
    static let fm = FileManager.default

    static var root: URL {
        let url = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Aphrodite", isDirectory: true)
        ensure(url)
        return url
    }
    static var documents: URL { fm.urls(for: .documentDirectory, in: .userDomainMask)[0] }

    static func dir(_ name: String) -> URL {
        let url = root.appendingPathComponent(name, isDirectory: true)
        ensure(url)
        return url
    }
    static var morphs: URL { dir("Morphs") }
    static var media: URL { dir("Media") }
    static var models: URL { dir("Models") }
    static var voice: URL { dir("Voice") }
    static var connect: URL { dir("Connect") }
    static var jarvis: URL { dir("Jarvis") }
    static var browser: URL { dir("Browser") }
    static var downloads: URL {
        let url = documents.appendingPathComponent("Downloads", isDirectory: true)
        ensure(url)
        return url
    }
    static var exports: URL {
        let url = documents.appendingPathComponent("Exports", isDirectory: true)
        ensure(url)
        return url
    }
    static var temp: URL {
        let url = fm.temporaryDirectory.appendingPathComponent("Aphrodite", isDirectory: true)
        ensure(url)
        return url
    }

    static func ensure(_ url: URL) {
        if !fm.fileExists(atPath: url.path) {
            try? fm.createDirectory(at: url, withIntermediateDirectories: true,
                                    attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication])
            var u = url
            var values = URLResourceValues(); values.isExcludedFromBackup = false
            try? u.setResourceValues(values)
        }
    }

    static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        e.dateEncodingStrategy = .iso8601
        return e
    }()
    static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()

    /// Writes with iOS Data Protection. `.completeFileProtection` encrypts the file
    /// with a key that is unavailable while the device is locked.
    static func save<T: Encodable>(_ value: T, to url: URL, sensitive: Bool = true) throws {
        let data = try encoder.encode(value)
        try write(data, to: url, sensitive: sensitive)
    }

    static func write(_ data: Data, to url: URL, sensitive: Bool = true) throws {
        ensure(url.deletingLastPathComponent())
        try data.write(to: url, options: [.atomic, sensitive ? .completeFileProtection : .completeFileProtectionUntilFirstUserAuthentication])
    }

    static func load<T: Decodable>(_ type: T.Type, from url: URL) -> T? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? decoder.decode(T.self, from: data)
    }

    static func sizeOf(_ url: URL) -> Int64 {
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: url.path, isDirectory: &isDir) else { return 0 }
        if !isDir.boolValue {
            return Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        }
        var total: Int64 = 0
        if let e = fm.enumerator(at: url, includingPropertiesForKeys: [.fileSizeKey]) {
            for case let f as URL in e {
                total += Int64((try? f.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
            }
        }
        return total
    }

    /// Streaming SHA-256 of a file, or of every file inside a directory (sorted by path).
    static func sha256(of url: URL) throws -> String {
        var hasher = SHA256()
        var isDir: ObjCBool = false
        fm.fileExists(atPath: url.path, isDirectory: &isDir)
        var files: [URL] = []
        if isDir.boolValue {
            if let e = fm.enumerator(at: url, includingPropertiesForKeys: [.isRegularFileKey]) {
                for case let f as URL in e where (try? f.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true {
                    files.append(f)
                }
            }
            files.sort { $0.path < $1.path }
        } else {
            files = [url]
        }
        for f in files {
            let handle = try FileHandle(forReadingFrom: f)
            defer { try? handle.close() }
            while true {
                let chunk = handle.readData(ofLength: 1 << 20)
                if chunk.isEmpty { break }
                hasher.update(data: chunk)
            }
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    static func sha256(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    static func byteString(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    /// Permanently erases all Aphrodite data in the sandbox.
    static func eraseEverything() {
        for url in [root, documents, fm.temporaryDirectory] {
            if let items = try? fm.contentsOfDirectory(at: url, includingPropertiesForKeys: nil) {
                for item in items { try? fm.removeItem(at: item) }
            }
        }
    }
}

extension KeyedDecodingContainer {
    /// Tolerant decoding: returns `fallback` when a key is missing or malformed.
    /// Used so that profiles from the Windows edition with fewer fields still import.
    func value<T: Decodable>(_ key: Key, _ fallback: @autoclosure () -> T) -> T {
        (try? decodeIfPresent(T.self, forKey: key)) ?? fallback()
    }
}
