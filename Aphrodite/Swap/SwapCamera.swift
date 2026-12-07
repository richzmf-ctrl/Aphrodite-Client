import AVFoundation
import SwiftUI
import UIKit

/// Photo camera for APHRODITE SWAP. Requests Apple's hair/skin semantic segmentation
/// mattes so Swap can recolour hair and harmonise skin.
final class SwapCamera: NSObject, ObservableObject, AVCapturePhotoCaptureDelegate {
    @Published var position: AVCaptureDevice.Position = .front
    @Published var status: String?
    @Published var mattesEnabled = false
    @Published var capturing = false

    let session = AVCaptureSession()
    private let output = AVCapturePhotoOutput()
    private let queue = DispatchQueue(label: "aphrodite.swap.camera")
    private var input: AVCaptureDeviceInput?
    private var completion: ((Data?) -> Void)?

    func start() {
        let pos = position
        AVCaptureDevice.requestAccess(for: .video) { ok in
            guard ok else { DispatchQueue.main.async { self.status = "Camera access is off. Enable it in Settings › Aphrodite." }; return }
            self.queue.async {
                self.configure(pos)
                if !self.session.isRunning { self.session.startRunning() }
            }
        }
    }

    func stop() { queue.async { if self.session.isRunning { self.session.stopRunning() } } }

    func flip() {
        position = position == .front ? .back : .front
        let pos = position
        queue.async { self.configure(pos) }
    }

    private func device(for pos: AVCaptureDevice.Position) -> AVCaptureDevice? {
        if pos == .front {
            return AVCaptureDevice.default(.builtInTrueDepthCamera, for: .video, position: .front)
                ?? AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .front)
        }
        return AVCaptureDevice.default(.builtInDualWideCamera, for: .video, position: .back)
            ?? AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back)
    }

    private func configure(_ pos: AVCaptureDevice.Position) {
        session.beginConfiguration()
        defer { session.commitConfiguration() }
        session.sessionPreset = .photo
        if let i = input { session.removeInput(i); input = nil }
        guard let dev = device(for: pos), let inp = try? AVCaptureDeviceInput(device: dev), session.canAddInput(inp) else {
            DispatchQueue.main.async { self.status = "Camera unavailable." }
            return
        }
        session.addInput(inp); input = inp
        if !session.outputs.contains(output), session.canAddOutput(output) { session.addOutput(output) }
        output.maxPhotoQualityPrioritization = .quality
        output.isDepthDataDeliveryEnabled = output.isDepthDataDeliverySupported
        output.enabledSemanticSegmentationMatteTypes = output.availableSemanticSegmentationMatteTypes
        if let c = output.connection(with: .video), c.isVideoRotationAngleSupported(90) { c.videoRotationAngle = 90 }
        let mattes = !output.enabledSemanticSegmentationMatteTypes.isEmpty
        DispatchQueue.main.async { self.mattesEnabled = mattes; self.status = nil }
    }

    func capture(_ done: @escaping (Data?) -> Void) {
        capturing = true
        queue.async {
            self.completion = done
            let s: AVCapturePhotoSettings = self.output.availablePhotoCodecTypes.contains(.hevc)
                ? AVCapturePhotoSettings(format: [AVVideoCodecKey: AVVideoCodecType.hevc]) : AVCapturePhotoSettings()
            s.photoQualityPrioritization = .quality
            s.isDepthDataDeliveryEnabled = self.output.isDepthDataDeliveryEnabled
            s.enabledSemanticSegmentationMatteTypes = self.output.enabledSemanticSegmentationMatteTypes
            s.embedsSemanticSegmentationMattesInPhoto = true
            self.output.capturePhoto(with: s, delegate: self)
        }
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        let data = error == nil ? photo.fileDataRepresentation() : nil
        let done = completion
        completion = nil
        DispatchQueue.main.async {
            self.capturing = false
            if let error { self.status = error.localizedDescription }
            done?(data)
        }
    }
}

struct SwapCameraPreview: UIViewRepresentable {
    let session: AVCaptureSession
    final class PreviewView: UIView {
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
        var preview: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
    }
    func makeUIView(context: Context) -> PreviewView {
        let v = PreviewView()
        v.preview.session = session
        v.preview.videoGravity = .resizeAspectFill
        return v
    }
    func updateUIView(_ uiView: PreviewView, context: Context) {}
}

/// Full-screen capture UI with a face guide.
struct SwapCameraView: View {
    @StateObject private var camera = SwapCamera()
    @Environment(\.dismiss) private var dismiss
    let onCapture: (Data) -> Void

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            SwapCameraPreview(session: camera.session).ignoresSafeArea()
            Ellipse().stroke(Theme.roseGold.opacity(0.8), style: StrokeStyle(lineWidth: 2, dash: [8, 6]))
                .frame(width: 230, height: 300).offset(y: -40)
            VStack {
                HStack {
                    Button { dismiss() } label: { Image(systemName: "xmark").font(.title3.weight(.semibold)).padding(12).background(.ultraThinMaterial, in: Circle()) }
                    Spacer()
                    Text(camera.mattesEnabled ? "Hair & skin mattes on" : "Basic photo").font(.caption.weight(.semibold))
                        .padding(.horizontal, 10).padding(.vertical, 6).background(.ultraThinMaterial, in: Capsule())
                }
                .padding()
                if let s = camera.status { Text(s).font(.callout).padding(10).background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 10)) }
                Spacer()
                Text("Face the camera in even light. Keep hair off your face.").font(.caption).foregroundStyle(.white.opacity(0.85))
                HStack(spacing: 40) {
                    Color.clear.frame(width: 50, height: 50)
                    Button {
                        camera.capture { data in
                            if let data { onCapture(data); dismiss() }
                        }
                    } label: {
                        ZStack {
                            Circle().fill(.white).frame(width: 74, height: 74)
                            Circle().stroke(Theme.roseGold, lineWidth: 4).frame(width: 86, height: 86)
                        }
                    }
                    .disabled(camera.capturing)
                    Button { camera.flip() } label: {
                        Image(systemName: "arrow.triangle.2.circlepath.camera").font(.title2).frame(width: 50, height: 50).background(.ultraThinMaterial, in: Circle())
                    }
                }
                .padding(.bottom, 30)
            }
            .foregroundStyle(.white)
        }
        .onAppear { camera.start() }
        .onDisappear { camera.stop() }
    }
}
