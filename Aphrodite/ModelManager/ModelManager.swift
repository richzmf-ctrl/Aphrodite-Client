import Foundation
import CoreML

enum ModelCategory: String, Codable, CaseIterable, Identifiable {
    case language, segmentation, depth, cinema, voice, tracking, other
    var id: String { rawValue }
    var title: String {
        switch self {
        case .language: return "Language (J.A.R.V.I.S.)"
        case .segmentation: return "Segmentation"
        case .depth: return "Depth estimation"
        case .cinema: return "Cinema image-to-image"
        case .voice: return "Voice conversion"
        case .tracking: return "Tracking"
        case .other: return "Other"
        }
    }
}

enum ComputePreference: String, Codable, CaseIterable, Identifiable {
    case all, cpuAndNeuralEngine, cpuAndGPU, cpuOnly
    var id: String { rawValue }
    var title: String {
        switch self {
        case .all: return "All (CPU+GPU+ANE)"
        case .cpuAndNeuralEngine: return "CPU + Neural Engine"
        case .cpuAndGPU: return "CPU + GPU"
        case .cpuOnly: return "CPU only"
        }
    }
    var units: MLComputeUnits {
        switch self {
        case .all: return .all
        case .cpuAndNeuralEngine: return .cpuAndNeuralEngine
        case .cpuAndGPU: return .cpuAndGPU
        case .cpuOnly: return .cpuOnly
        }
    }
}

struct InstalledModel: Codable, Identifiable, Hashable {
    var id = UUID()
    var name: String
    var category: ModelCategory
    var version: String
    var license: String
    var source: String
    var compiledPath: String          // relative to Storage.models
    var sizeBytes: Int64
    var sha256: String
    var expectedSHA256: String?
    var installedAt = Date()
    var compute: ComputePreference = .all
    var inputs: [String] = []
    var outputs: [String] = []
    var loadVerified = false

    var integrity: String {
        guard let e = expectedSHA256, !e.isEmpty else { return "SHA-256 recorded (no published hash supplied)" }
        return e.lowercased() == sha256 ? "Verified ✓ matches published SHA-256" : "MISMATCH ✗ — do not use"
    }
}

struct CatalogEntry: Identifiable {
    let id = UUID()
    let name: String
    let category: ModelCategory
    let url: String
    let approxSize: String
    let license: String
    let note: String

    /// Single-file Core ML models published by Apple on its Core ML models page.
    /// Hashes are not published there, so integrity is recorded on download.
    static let all: [CatalogEntry] = [
        CatalogEntry(name: "DeepLabV3", category: .segmentation,
                     url: "https://ml-assets.apple.com/coreml/models/Image/ImageSegmentation/DeepLabV3/DeepLabV3.mlmodel",
                     approxSize: "~8 MB", license: "See Apple's Core ML models page (MIT per original authors)",
                     note: "Semantic segmentation (person/background) for Cinema background preservation."),
        CatalogEntry(name: "FCRN Depth", category: .depth,
                     url: "https://ml-assets.apple.com/coreml/models/Image/DepthEstimation/FCRN/FCRNFP16.mlmodel",
                     approxSize: "~127 MB", license: "See Apple's Core ML models page (BSD per original authors)",
                     note: "Monocular depth for Touch-X depth experiments.")
    ]
}

/// Unified model installation and management. Models are downloaded after install,
/// compiled on-device, integrity-hashed and never sent anywhere.
@MainActor
final class ModelManager: NSObject, ObservableObject, URLSessionDownloadDelegate {
    @Published private(set) var models: [InstalledModel] = []
    @Published private(set) var downloadProgress: Double?
    @Published private(set) var downloadName: String?
    @Published var status: String?
    @Published private(set) var busy = false

    private let indexURL = Storage.models.appendingPathComponent("models.json")
    private var task: URLSessionDownloadTask?
    private var pendingMeta: (name: String, category: ModelCategory, license: String, expected: String?)?
    private var continuation: CheckedContinuation<URL, Error>?
    private lazy var session = URLSession(configuration: .default, delegate: self, delegateQueue: nil)
    var offline = false

    override init() {
        super.init()
        models = Storage.load([InstalledModel].self, from: indexURL) ?? []
    }

    func url(for m: InstalledModel) -> URL { Storage.models.appendingPathComponent(m.compiledPath) }
    func models(_ c: ModelCategory) -> [InstalledModel] { models.filter { $0.category == c && $0.loadVerified } }

    private func persist() { try? Storage.save(models, to: indexURL, sensitive: false) }

    // MARK: Install

    func importFromFiles(_ url: URL, category: ModelCategory, license: String, expectedSHA: String?) async {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        let tmp = Storage.temp.appendingPathComponent(UUID().uuidString + "-" + url.lastPathComponent)
        do {
            try FileManager.default.copyItem(at: url, to: tmp)
            await install(from: tmp, name: url.deletingPathExtension().lastPathComponent, category: category,
                          license: license, source: "Imported from Files", expectedSHA: expectedSHA)
        } catch { status = "Import failed: \(error.localizedDescription)" }
    }

    func download(_ urlString: String, name: String, category: ModelCategory, license: String, expectedSHA: String?) async {
        guard !offline else { status = "Strict offline mode is on — downloads are disabled. Import from Files instead."; return }
        guard let url = URL(string: urlString), url.scheme == "https" else { status = "Only HTTPS URLs are allowed."; return }
        downloadName = name; downloadProgress = 0; busy = true
        do {
            let file: URL = try await withCheckedThrowingContinuation { c in
                continuation = c
                task = session.downloadTask(with: url)
                task?.resume()
            }
            downloadProgress = nil
            let ext = url.pathExtension.isEmpty ? "mlmodel" : url.pathExtension
            let dst = Storage.temp.appendingPathComponent(UUID().uuidString + "." + ext)
            try FileManager.default.moveItem(at: file, to: dst)
            await install(from: dst, name: name, category: category, license: license, source: urlString, expectedSHA: expectedSHA)
        } catch {
            status = (error as NSError).code == NSURLErrorCancelled ? "Download cancelled." : "Download failed: \(error.localizedDescription)"
        }
        downloadProgress = nil; downloadName = nil; busy = false
    }

    func cancelDownload() { task?.cancel() }

    private func install(from file: URL, name: String, category: ModelCategory, license: String, source: String, expectedSHA: String?) async {
        busy = true
        defer { busy = false; try? FileManager.default.removeItem(at: file) }
        do {
            let hash = try Storage.sha256(of: file)
            if let e = expectedSHA, !e.isEmpty, e.lowercased() != hash {
                status = "Integrity check failed: SHA-256 does not match. Model was not installed."
                return
            }
            let ext = file.pathExtension.lowercased()
            let compiled: URL
            switch ext {
            case "mlmodelc": compiled = file
            case "mlmodel", "mlpackage":
                status = "Compiling \(name) on-device…"
                compiled = try await MLModel.compileModel(at: file)
            default:
                status = "Unsupported format .\(ext). Use .mlmodel, .mlpackage or .mlmodelc (Core ML)."
                return
            }
            let folder = UUID().uuidString + ".mlmodelc"
            let dst = Storage.models.appendingPathComponent(folder)
            try FileManager.default.copyItem(at: compiled, to: dst)
            if compiled != file { try? FileManager.default.removeItem(at: compiled) }
            var m = InstalledModel(name: name, category: category, version: "1", license: license, source: source,
                                   compiledPath: folder, sizeBytes: Storage.sizeOf(dst), sha256: hash, expectedSHA256: expectedSHA)
            // Verify it actually loads on this device.
            let cfg = MLModelConfiguration(); cfg.computeUnits = .all
            let loaded = try MLModel(contentsOf: dst, configuration: cfg)
            let d = loaded.modelDescription
            m.inputs = d.inputDescriptionsByName.map { "\($0.key): \(ModelManager.describe($0.value))" }.sorted()
            m.outputs = d.outputDescriptionsByName.map { "\($0.key): \(ModelManager.describe($0.value))" }.sorted()
            if let v = d.metadata[.versionString] as? String, !v.isEmpty { m.version = v }
            if let l = d.metadata[.license] as? String, !l.isEmpty, license.isEmpty { m.license = l }
            m.loadVerified = true
            models.append(m)
            persist()
            status = "Installed \(name) — verified to load on this device."
        } catch {
            status = "Install failed: \(error.localizedDescription)"
        }
    }

    nonisolated static func describe(_ f: MLFeatureDescription) -> String {
        switch f.type {
        case .image:
            if let c = f.imageConstraint { return "image \(c.pixelsWide)×\(c.pixelsHigh)" }
            return "image"
        case .multiArray:
            if let c = f.multiArrayConstraint { return "array \(c.shape.map { $0.stringValue }.joined(separator: "×"))" }
            return "array"
        case .string: return "string"
        case .double: return "double"
        case .int64: return "int"
        case .dictionary: return "dictionary"
        case .sequence: return "sequence"
        default: return "other"
        }
    }

    func delete(_ m: InstalledModel) {
        try? FileManager.default.removeItem(at: url(for: m))
        models.removeAll { $0.id == m.id }
        persist()
    }

    func setCompute(_ c: ComputePreference, for m: InstalledModel) {
        guard let i = models.firstIndex(of: m) else { return }
        models[i].compute = c; persist()
    }

    func reverify(_ m: InstalledModel) {
        guard let i = models.firstIndex(of: m) else { return }
        let hash = (try? Storage.sha256(of: url(for: m))) ?? ""
        let cfg = MLModelConfiguration(); cfg.computeUnits = m.compute.units
        let loads = (try? MLModel(contentsOf: url(for: m), configuration: cfg)) != nil
        models[i].loadVerified = loads
        status = loads ? "\(m.name) loads correctly. Compiled bundle hash: \(hash.prefix(12))…" : "\(m.name) failed to load."
        persist()
    }

    func load(_ m: InstalledModel) throws -> MLModel {
        let cfg = MLModelConfiguration(); cfg.computeUnits = m.compute.units
        return try MLModel(contentsOf: url(for: m), configuration: cfg)
    }

    // MARK: URLSessionDownloadDelegate

    nonisolated func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        let keep = Storage.temp.appendingPathComponent(UUID().uuidString)
        do {
            try FileManager.default.moveItem(at: location, to: keep)
            Task { @MainActor in self.continuation?.resume(returning: keep); self.continuation = nil }
        } catch {
            Task { @MainActor in self.continuation?.resume(throwing: error); self.continuation = nil }
        }
    }

    nonisolated func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
                                totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        guard totalBytesExpectedToWrite > 0 else { return }
        let p = Double(totalBytesWritten) / Double(totalBytesExpectedToWrite)
        Task { @MainActor in self.downloadProgress = p }
    }

    nonisolated func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let error else { return }
        Task { @MainActor in self.continuation?.resume(throwing: error); self.continuation = nil }
    }
}
