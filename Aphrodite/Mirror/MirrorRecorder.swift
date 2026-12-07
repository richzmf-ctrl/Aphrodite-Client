import AVFoundation
import ReplayKit
import UIKit

/// Records the Mirror output: video frames via ReplayKit in-app capture, and the
/// *processed* Vox-X voice from the audio engine, then muxes them with
/// host-clock alignment for audio/video synchronisation.
final class MirrorRecorder: ObservableObject {
    @Published private(set) var isRecording = false
    @Published private(set) var elapsed: TimeInterval = 0
    @Published var lastError: String?

    private var writer: AVAssetWriter?
    private var videoInput: AVAssetWriterInput?
    private var videoStart: CMTime?
    private var videoURL: URL?
    private var audioURL: URL?
    private var startedAt: Date?
    private var timer: Timer?
    private let queue = DispatchQueue(label: "aphrodite.recorder")

    var isAvailable: Bool { RPScreenRecorder.shared().isAvailable }

    func start(voice: VoiceEngine) {
        guard !isRecording else { return }
        let recorder = RPScreenRecorder.shared()
        guard recorder.isAvailable else { lastError = "Screen capture is not available right now."; return }
        recorder.isMicrophoneEnabled = false   // audio comes from the Vox-X engine (already converted)
        let id = UUID().uuidString.prefix(8)
        let vURL = Storage.temp.appendingPathComponent("mirror-\(id).mp4")
        let aURL = Storage.temp.appendingPathComponent("mirror-\(id).caf")
        videoURL = vURL; audioURL = aURL; videoStart = nil
        try? FileManager.default.removeItem(at: vURL)
        do {
            try voice.startRecording(to: aURL)
        } catch {
            audioURL = nil
            lastError = "Recording without voice: \(error.localizedDescription)"
        }
        recorder.startCapture(handler: { [weak self] sample, type, error in
            guard let self, error == nil, type == .video else { return }
            self.queue.sync { self.append(sample, to: vURL) }
        }, completionHandler: { [weak self] error in
            DispatchQueue.main.async {
                if let error { self?.lastError = error.localizedDescription; self?.isRecording = false; _ = voice.stopRecording(); return }
                self?.isRecording = true
                self?.startedAt = Date()
                self?.timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { _ in
                    guard let s = self?.startedAt else { return }
                    self?.elapsed = Date().timeIntervalSince(s)
                }
            }
        })
    }

    private func append(_ sample: CMSampleBuffer, to url: URL) {
        guard CMSampleBufferDataIsReady(sample) else { return }
        if writer == nil {
            guard let fmt = CMSampleBufferGetFormatDescription(sample) else { return }
            let dims = CMVideoFormatDescriptionGetDimensions(fmt)
            guard let w = try? AVAssetWriter(outputURL: url, fileType: .mp4) else { return }
            let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
                AVVideoCodecKey: AVVideoCodecType.hevc,
                AVVideoWidthKey: Int(dims.width),
                AVVideoHeightKey: Int(dims.height),
                AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: Int(dims.width * dims.height) * 6]
            ])
            input.expectsMediaDataInRealTime = true
            if w.canAdd(input) { w.add(input) }
            writer = w; videoInput = input
            w.startWriting()
            let pts = CMSampleBufferGetPresentationTimeStamp(sample)
            w.startSession(atSourceTime: pts)
            videoStart = pts
        }
        if let input = videoInput, input.isReadyForMoreMediaData { input.append(sample) }
    }

    func stop(voice: VoiceEngine, completion: @escaping (Result<URL, Error>) -> Void) {
        guard isRecording else { return }
        timer?.invalidate(); timer = nil
        isRecording = false
        let audioHost = voice.recordingStartHostTime
        let aURL = voice.stopRecording()
        RPScreenRecorder.shared().stopCapture { [weak self] _ in
            guard let self else { return }
            self.queue.async {
                guard let writer = self.writer, let vURL = self.videoURL else {
                    DispatchQueue.main.async { completion(.failure(NSError(domain: "Mirror", code: 1, userInfo: [NSLocalizedDescriptionKey: "No video frames were captured."]))) }
                    return
                }
                self.videoInput?.markAsFinished()
                let vStart = self.videoStart
                writer.finishWriting {
                    self.writer = nil; self.videoInput = nil
                    // Audio offset relative to the first video frame (both on the host clock).
                    var offset: Double = 0
                    if let vStart, audioHost != 0 {
                        offset = AVAudioTime.seconds(forHostTime: audioHost) - vStart.seconds
                        if abs(offset) > 2 { offset = 0 }
                    }
                    Task {
                        do {
                            let out = try await MirrorRecorder.mux(video: vURL, audio: aURL, audioOffset: offset)
                            await MainActor.run { completion(.success(out)) }
                        } catch {
                            await MainActor.run { completion(.failure(error)) }
                        }
                    }
                }
            }
        }
    }

    static func mux(video: URL, audio: URL?, audioOffset: Double) async throws -> URL {
        let out = Storage.temp.appendingPathComponent("APHRODITE-\(Int(Date().timeIntervalSince1970)).mp4")
        let comp = AVMutableComposition()
        let vAsset = AVURLAsset(url: video)
        let vTracks = try await vAsset.loadTracks(withMediaType: .video)
        guard let vSrc = vTracks.first else { throw NSError(domain: "Mirror", code: 2, userInfo: [NSLocalizedDescriptionKey: "Empty video"]) }
        let duration = try await vAsset.load(.duration)
        let vTrack = comp.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid)
        try vTrack?.insertTimeRange(CMTimeRange(start: .zero, duration: duration), of: vSrc, at: .zero)
        if let audio, FileManager.default.fileExists(atPath: audio.path) {
            let aAsset = AVURLAsset(url: audio)
            if let aSrc = try await aAsset.loadTracks(withMediaType: .audio).first {
                let aDur = try await aAsset.load(.duration)
                let aTrack = comp.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid)
                var start = CMTime.zero
                var at = CMTime(seconds: max(0, audioOffset), preferredTimescale: 600)
                if audioOffset < 0 { start = CMTime(seconds: -audioOffset, preferredTimescale: 600); at = .zero }
                let len = CMTimeMinimum(CMTimeSubtract(aDur, start), CMTimeSubtract(duration, at))
                if len.seconds > 0 {
                    try aTrack?.insertTimeRange(CMTimeRange(start: start, duration: len), of: aSrc, at: at)
                }
            }
        }
        guard let export = AVAssetExportSession(asset: comp, presetName: AVAssetExportPresetHighestQuality) else {
            throw NSError(domain: "Mirror", code: 3, userInfo: [NSLocalizedDescriptionKey: "Export unavailable"])
        }
        export.outputURL = out
        export.outputFileType = .mp4
        try await MediaExport.run(export)
        try? FileManager.default.removeItem(at: video)
        if let audio { try? FileManager.default.removeItem(at: audio) }
        return out
    }
}

enum MediaExport {
    /// Runs an export session and surfaces its error.
    static func run(_ export: AVAssetExportSession) async throws {
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
            export.exportAsynchronously { c.resume() }
        }
        if export.status != .completed {
            throw export.error ?? NSError(domain: "Export", code: 1, userInfo: [NSLocalizedDescriptionKey: "Export failed (\(export.status.rawValue))"])
        }
    }
}
