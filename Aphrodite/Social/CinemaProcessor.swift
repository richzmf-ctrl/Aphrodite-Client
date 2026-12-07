import CoreImage
import CoreImage.CIFilterBuiltins
import Vision
import CoreML
import AVFoundation
import UIKit

enum AspectPreset: String, CaseIterable, Identifiable {
    case vertical = "9:16", portrait45 = "4:5", square = "1:1", landscape = "16:9", original = "Original"
    var id: String { rawValue }
    var ratio: CGFloat? {
        switch self { case .vertical: return 9.0 / 16.0; case .portrait45: return 0.8; case .square: return 1; case .landscape: return 16.0 / 9.0; case .original: return nil }
    }
}

/// WAN X MOBILE CINEMA settings for offline photo/video transformation.
struct CinemaSettings: Equatable {
    var aspect: AspectPreset = .vertical
    var exposure: Double = 0
    var warmth: Double = 0
    var vibrance: Double = 0.1
    var skinSmoothing: Double = 0.3
    var personTint: RGBAColor? = nil      // morph skin tone applied to the segmented person
    var tintStrength: Double = 0.35
    var preserveBackground = true
    var backgroundBlur: Double = 0
    var caption: String = ""
    var disclosure: String? = "AI-modified • Aphrodite"
    var useImportedModel = false
}

/// The offline Cinema pipeline. Everything runs locally with Core Image, Vision
/// (person segmentation) and optionally an imported Core ML image-to-image model.
/// It does **not** run Wan2.2-Animate-14B (far beyond iPhone memory); it performs
/// segmentation-aware stylisation that preserves background, pose and expression.
final class CinemaProcessor {
    let context = CIContext(options: [.useSoftwareRenderer: false])
    private let model: VNCoreMLModel?

    init(model: MLModel? = nil) {
        self.model = model.flatMap { try? VNCoreMLModel(for: $0) }
    }

    var hasModel: Bool { model != nil }

    func personMask(for image: CIImage, quality: VNGeneratePersonSegmentationRequest.QualityLevel) -> CIImage? {
        let req = VNGeneratePersonSegmentationRequest()
        req.qualityLevel = quality
        req.outputPixelFormat = kCVPixelFormatType_OneComponent8
        let handler = VNImageRequestHandler(ciImage: image, options: [:])
        try? handler.perform([req])
        guard let buf = req.results?.first?.pixelBuffer else { return nil }
        var mask = CIImage(cvPixelBuffer: buf)
        let sx = image.extent.width / mask.extent.width, sy = image.extent.height / mask.extent.height
        mask = mask.transformed(by: CGAffineTransform(scaleX: sx, y: sy)).transformed(by: CGAffineTransform(translationX: image.extent.minX, y: image.extent.minY))
        return mask
    }

    func process(_ input: CIImage, _ s: CinemaSettings, quality: VNGeneratePersonSegmentationRequest.QualityLevel = .accurate) -> CIImage {
        var img = input
        // Global grade
        let exp = CIFilter.exposureAdjust(); exp.inputImage = img; exp.ev = Float(s.exposure); img = exp.outputImage ?? img
        let temp = CIFilter.temperatureAndTint(); temp.inputImage = img
        temp.neutral = CIVector(x: 6500, y: 0); temp.targetNeutral = CIVector(x: 6500 - CGFloat(s.warmth) * 1500, y: 0)
        img = temp.outputImage ?? img
        let vib = CIFilter.vibrance(); vib.inputImage = img; vib.amount = Float(s.vibrance); img = vib.outputImage ?? img

        let needsMask = s.personTint != nil || s.skinSmoothing > 0 || s.backgroundBlur > 0 || (s.useImportedModel && model != nil)
        guard needsMask, let mask = personMask(for: input, quality: quality) else { return img.cropped(to: input.extent) }

        // Person layer
        var person = img
        if s.skinSmoothing > 0 {
            let blur = CIFilter.gaussianBlur(); blur.inputImage = person.clampedToExtent(); blur.radius = Float(2 + 6 * s.skinSmoothing)
            if let b = blur.outputImage?.cropped(to: input.extent) {
                let mix = CIFilter.dissolveTransition(); mix.inputImage = person; mix.targetImage = b; mix.time = Float(s.skinSmoothing * 0.55)
                person = mix.outputImage ?? person
            }
        }
        if let tint = s.personTint {
            let color = CIImage(color: CIColor(red: tint.r, green: tint.g, blue: tint.b)).cropped(to: input.extent)
            let blend = CIFilter.softLightBlendMode(); blend.inputImage = color; blend.backgroundImage = person
            if let tinted = blend.outputImage {
                let mix = CIFilter.dissolveTransition(); mix.inputImage = person; mix.targetImage = tinted; mix.time = Float(s.tintStrength)
                person = mix.outputImage ?? person
            }
        }
        if s.useImportedModel, let styled = runModel(on: person) { person = styled }

        // Background layer (preserved, optionally blurred)
        var background = s.preserveBackground ? img : input
        if s.backgroundBlur > 0 {
            let blur = CIFilter.gaussianBlur(); blur.inputImage = background.clampedToExtent(); blur.radius = Float(s.backgroundBlur * 20)
            background = blur.outputImage?.cropped(to: input.extent) ?? background
        }
        let composite = CIFilter.blendWithMask()
        composite.inputImage = person; composite.backgroundImage = background; composite.maskImage = mask
        return (composite.outputImage ?? img).cropped(to: input.extent)
    }

    private func runModel(on image: CIImage) -> CIImage? {
        guard let model else { return nil }
        let req = VNCoreMLRequest(model: model)
        req.imageCropAndScaleOption = .scaleFill
        try? VNImageRequestHandler(ciImage: image, options: [:]).perform([req])
        guard let obs = req.results?.first as? VNPixelBufferObservation else { return nil }
        let out = CIImage(cvPixelBuffer: obs.pixelBuffer)
        let sx = image.extent.width / out.extent.width, sy = image.extent.height / out.extent.height
        return out.transformed(by: CGAffineTransform(scaleX: sx, y: sy)).transformed(by: CGAffineTransform(translationX: image.extent.minX, y: image.extent.minY))
    }

    // MARK: Photos

    func renderPhoto(_ ui: UIImage, _ s: CinemaSettings) -> UIImage? {
        guard let cg = ui.normalizedUp().cgImage else { return nil }
        var img = process(CIImage(cgImage: cg), s)
        img = Self.crop(img, to: s.aspect)
        guard let out = context.createCGImage(img, from: img.extent) else { return nil }
        var result = UIImage(cgImage: out)
        if !s.caption.isEmpty { result = Self.drawCaption(result, s.caption) }
        if let d = s.disclosure { result = DisclosureStamp.apply(to: result, text: d) }
        return result
    }

    static func crop(_ img: CIImage, to aspect: AspectPreset) -> CIImage {
        guard let r = aspect.ratio else { return img }
        let e = img.extent
        var w = e.width, h = e.height
        if w / h > r { w = h * r } else { h = w / r }
        let rect = CGRect(x: e.midX - w / 2, y: e.midY - h / 2, width: w, height: h).integral
        return img.cropped(to: rect).transformed(by: CGAffineTransform(translationX: -rect.minX, y: -rect.minY))
    }

    static func drawCaption(_ image: UIImage, _ text: String) -> UIImage {
        UIGraphicsImageRenderer(size: image.size).image { _ in
            image.draw(at: .zero)
            captionAttributed(text, width: image.size.width).draw(in: captionRect(image.size))
        }
    }

    static func captionAttributed(_ text: String, width: CGFloat) -> NSAttributedString {
        let para = NSMutableParagraphStyle(); para.alignment = .center
        let shadow = NSShadow(); shadow.shadowBlurRadius = 6; shadow.shadowColor = UIColor.black
        return NSAttributedString(string: text, attributes: [
            .font: UIFont.systemFont(ofSize: max(18, width * 0.055), weight: .bold),
            .foregroundColor: UIColor.white, .paragraphStyle: para, .shadow: shadow])
    }

    static func captionRect(_ size: CGSize) -> CGRect {
        CGRect(x: size.width * 0.06, y: size.height * 0.72, width: size.width * 0.88, height: size.height * 0.2)
    }

    /// Renders an overlay (captions/subtitle + disclosure) as a transparent CIImage.
    static func overlay(size: CGSize, caption: String?, disclosure: String?) -> CIImage? {
        if (caption ?? "").isEmpty && disclosure == nil { return nil }
        let fmt = UIGraphicsImageRendererFormat(); fmt.scale = 1; fmt.opaque = false
        let img = UIGraphicsImageRenderer(size: size, format: fmt).image { _ in
            if let caption, !caption.isEmpty { captionAttributed(caption, width: size.width).draw(in: captionRect(size)) }
        }
        var out = img
        if let disclosure { out = DisclosureStamp.apply(to: img, text: disclosure) }
        return out.cgImage.map { CIImage(cgImage: $0) }
    }

    // MARK: Videos

    struct Subtitle: Identifiable, Equatable {
        let id = UUID()
        var start: Double
        var end: Double
        var text: String
    }

    func exportVideo(_ url: URL, _ s: CinemaSettings, trim: ClosedRange<Double>?, subtitles: [Subtitle],
                     maxDimension: Int, progress: @escaping (Float) -> Void) async throws -> URL {
        let asset = AVURLAsset(url: url)
        guard let track = try await asset.loadTracks(withMediaType: .video).first else {
            throw NSError(domain: "Cinema", code: 1, userInfo: [NSLocalizedDescriptionKey: "No video track"])
        }
        let natural = try await track.load(.naturalSize)
        let transform = try await track.load(.preferredTransform)
        let oriented = CGRect(origin: .zero, size: natural).applying(transform).size
        var size = CGSize(width: abs(oriented.width), height: abs(oriented.height))
        if let r = s.aspect.ratio {
            if size.width / size.height > r { size.width = size.height * r } else { size.height = size.width / r }
        }
        let scale = min(1, CGFloat(maxDimension) / max(size.width, size.height))
        let render = CGSize(width: (size.width * scale / 2).rounded() * 2, height: (size.height * scale / 2).rounded() * 2)

        var overlays: [(Subtitle?, CIImage?)] = [(nil, CinemaProcessor.overlay(size: render, caption: s.caption, disclosure: s.disclosure))]
        for sub in subtitles {
            overlays.append((sub, CinemaProcessor.overlay(size: render, caption: sub.text, disclosure: s.disclosure)))
        }
        let settings = s
        let comp = try await AVMutableVideoComposition.videoComposition(with: asset) { [weak self] req in
            guard let self else { req.finish(with: req.sourceImage, context: nil); return }
            var img = self.process(req.sourceImage, settings, quality: .balanced)
            img = CinemaProcessor.crop(img, to: settings.aspect)
            let sx = render.width / img.extent.width, sy = render.height / img.extent.height
            img = img.transformed(by: CGAffineTransform(scaleX: sx, y: sy))
            let t = req.compositionTime.seconds + (trim?.lowerBound ?? 0)
            let active = overlays.first { o in if let sub = o.0 { return t >= sub.start && t < sub.end }; return false } ?? overlays[0]
            if let ov = active.1 { img = ov.composited(over: img) }
            req.finish(with: img.cropped(to: CGRect(origin: .zero, size: render)), context: self.context)
        }
        comp.renderSize = render

        let out = Storage.temp.appendingPathComponent("cinema-\(UUID().uuidString.prefix(6)).mp4")
        guard let export = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetHighestQuality) else {
            throw NSError(domain: "Cinema", code: 2, userInfo: [NSLocalizedDescriptionKey: "Export unavailable"])
        }
        export.videoComposition = comp
        export.outputURL = out
        export.outputFileType = .mp4
        if let trim { export.timeRange = CMTimeRange(start: CMTime(seconds: trim.lowerBound, preferredTimescale: 600),
                                                       end: CMTime(seconds: trim.upperBound, preferredTimescale: 600)) }
        let timer = Task {
            while !Task.isCancelled {
                progress(export.progress)
                try? await Task.sleep(nanoseconds: 300_000_000)
            }
        }
        defer { timer.cancel() }
        try await MediaExport.run(export)
        progress(1)
        return out
    }
}
