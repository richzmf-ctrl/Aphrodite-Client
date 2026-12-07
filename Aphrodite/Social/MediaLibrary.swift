import Foundation
import UIKit
import Photos
import AVFoundation

struct MediaItem: Codable, Identifiable, Hashable {
    enum Kind: String, Codable { case photo, video, audio }
    var id = UUID()
    var kind: Kind
    var fileName: String
    var createdAt = Date()
    var profileID: UUID?
    var title: String
    var transformed: Bool
    var disclosure: String?
    var tags: [String] = []
}

/// Local media library (photos, videos, voice recordings). Files are protected
/// with iOS Data Protection and are never uploaded automatically.
final class MediaLibrary: ObservableObject {
    @Published private(set) var items: [MediaItem] = []
    @Published var lastMessage: String?
    private var indexURL: URL { Storage.media.appendingPathComponent("index.json") }

    init() { items = Storage.load([MediaItem].self, from: indexURL) ?? [] }

    func url(for item: MediaItem) -> URL { Storage.media.appendingPathComponent(item.fileName) }

    private func persist() { try? Storage.save(items, to: indexURL) }

    @discardableResult
    func add(image: UIImage, title: String, profileID: UUID?, transformed: Bool, disclosure: String?) -> MediaItem? {
        guard let data = image.jpegData(compressionQuality: 0.93) else { return nil }
        let name = "photo-\(UUID().uuidString).jpg"
        do {
            try Storage.write(data, to: Storage.media.appendingPathComponent(name))
            let item = MediaItem(kind: .photo, fileName: name, profileID: profileID, title: title, transformed: transformed, disclosure: disclosure)
            items.insert(item, at: 0); persist()
            return item
        } catch { lastMessage = error.localizedDescription; return nil }
    }

    /// Stores already-encoded image data unchanged (keeps its metadata, e.g. the AI-modified note).
    @discardableResult
    func add(imageData data: Data, title: String, profileID: UUID?, transformed: Bool, disclosure: String?, ext: String = "jpg") -> MediaItem? {
        let name = "photo-\(UUID().uuidString).\(ext)"
        do {
            try Storage.write(data, to: Storage.media.appendingPathComponent(name))
            let item = MediaItem(kind: .photo, fileName: name, profileID: profileID, title: title, transformed: transformed, disclosure: disclosure)
            items.insert(item, at: 0); persist()
            return item
        } catch { lastMessage = error.localizedDescription; return nil }
    }

    @discardableResult
    func add(fileAt src: URL, kind: MediaItem.Kind, title: String, profileID: UUID?, transformed: Bool, disclosure: String?, move: Bool = true) -> MediaItem? {
        let ext = src.pathExtension.isEmpty ? (kind == .video ? "mp4" : "m4a") : src.pathExtension
        let name = "\(kind.rawValue)-\(UUID().uuidString).\(ext)"
        let dst = Storage.media.appendingPathComponent(name)
        do {
            if move { try FileManager.default.moveItem(at: src, to: dst) } else { try FileManager.default.copyItem(at: src, to: dst) }
            try? (dst as NSURL).setResourceValue(FileProtectionType.complete, forKey: .fileProtectionKey)
            let item = MediaItem(kind: kind, fileName: name, profileID: profileID, title: title, transformed: transformed, disclosure: disclosure)
            items.insert(item, at: 0); persist()
            return item
        } catch { lastMessage = error.localizedDescription; return nil }
    }

    func delete(_ item: MediaItem) {
        try? FileManager.default.removeItem(at: url(for: item))
        items.removeAll { $0.id == item.id }
        persist()
    }

    func rename(_ item: MediaItem, to title: String) {
        guard let i = items.firstIndex(of: item) else { return }
        items[i].title = title; persist()
    }

    func thumbnail(for item: MediaItem, size: CGFloat = 300) -> UIImage? {
        switch item.kind {
        case .photo:
            return UIImage(contentsOfFile: url(for: item).path)?.resized(maxDimension: size)
        case .video:
            let gen = AVAssetImageGenerator(asset: AVURLAsset(url: url(for: item)))
            gen.appliesPreferredTrackTransform = true
            gen.maximumSize = CGSize(width: size, height: size)
            if let cg = try? gen.copyCGImage(at: CMTime(seconds: 0.2, preferredTimescale: 600), actualTime: nil) { return UIImage(cgImage: cg) }
            return nil
        case .audio:
            return nil
        }
    }

    /// Saves to Apple Photos (add-only permission).
    static func saveToPhotos(_ url: URL, isVideo: Bool, completion: @escaping (String) -> Void) {
        PHPhotoLibrary.requestAuthorization(for: .addOnly) { status in
            guard status == .authorized || status == .limited else {
                DispatchQueue.main.async { completion("Photos access was not granted.") }
                return
            }
            PHPhotoLibrary.shared().performChanges({
                if isVideo { PHAssetCreationRequest.creationRequestForAssetFromVideo(atFileURL: url) }
                else { PHAssetCreationRequest.creationRequestForAssetFromImage(atFileURL: url) }
            }) { ok, err in
                DispatchQueue.main.async { completion(ok ? "Saved to Photos" : (err?.localizedDescription ?? "Could not save")) }
            }
        }
    }
}
