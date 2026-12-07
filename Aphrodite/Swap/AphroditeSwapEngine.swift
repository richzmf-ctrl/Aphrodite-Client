import UIKit
import Vision
import CoreImage
import CoreImage.CIFilterBuiltins
import ImageIO
import UniformTypeIdentifiers

/// Photographic finishing looks. These imitate how real cameras and lenses render a
/// portrait (depth of field, film tone curve, halation), which is what separates a
/// photo from a flat, over-clean "AI" image.
enum SwapLook: String, CaseIterable, Identifiable {
    case natural = "Natural", cinematic = "Cinematic", studio = "Studio"
    var id: String { rawValue }
    var summary: String {
        switch self {
        case .natural: return "Keeps the photo as shot."
        case .cinematic: return "Film still: shallow depth of field, warm filmic tone, soft halation, vignette."
        case .studio: return "Studio portrait: soft contrast, gentle glow, clean colour."
        }
    }
}

/// User-adjustable APHRODITE SWAP parameters.
struct SwapSettings: Equatable {
    var look: SwapLook = .natural
    var skinTexture: Double = 0.4     // re-applies the photo's real pore/sensor texture over the swapped face
    var backgroundBlur: Double = 0.6  // Cinematic look only
    var strength: Double = 1.0        // how much of the morph face replaces the photo face
    var colorMatch: Double = 0.8      // match morph skin to the photo's colour
    var lighting: Double = 0.65       // transfer the photo's shading onto the morph face
    var feather: Double = 0.5         // edge softness
    var detail: Double = 0.3          // luminance sharpening on the swapped face
    var grain: Double = 0.15          // unified film grain over the whole photo
    var morphHair = true              // transfer the morph's hair from its reference photo
    var bodyReshape = true            // reshape your body toward the morph's proportions
    var bodyAmount: Double = 1.0
    var body = BodySettings()
    var hairRecolor = true
    var hairColor = RGBAColor(0.24, 0.15, 0.10)
    var hairAmount: Double = 0.75
    var skinHarmonize = true
    var aspect: AspectPreset = .original
    var disclosure: String? = "AI-modified • Aphrodite Swap"
}

/// A photo to swap into, with optional semantic segmentation mattes (from the camera or HEIC).
struct SwapTarget {
    var image: CIImage
    var hairMatte: CIImage?
    var skinMatte: CIImage?

    /// Loads an image file's pixels and any embedded hair/skin mattes, upright.
    static func load(data: Data) -> SwapTarget? {
        guard let img = CIImage(data: data, options: [.applyOrientationProperty: true]) else { return nil }
        func matte(_ key: CIImageOption) -> CIImage? {
            CIImage(data: data, options: [key: true, .applyOrientationProperty: true])
        }
        return SwapTarget(image: img,
                          hairMatte: matte(.auxiliarySemanticSegmentationHairMatte),
                          skinMatte: matte(.auxiliarySemanticSegmentationSkinMatte))
    }

    static func load(image: UIImage) -> SwapTarget? {
        guard let cg = image.normalizedUp().cgImage else { return nil }
        return SwapTarget(image: CIImage(cgImage: cg), hairMatte: nil, skinMatte: nil)
    }
}

/// Face landmarks in top-left pixel coordinates.
struct SwapFace {
    var points: [CGPoint]
    var leftEye: CGPoint = .zero
    var rightEye: CGPoint = .zero
    var bounds: CGRect
    var yaw: Double
    var roll: Double
}

struct SwapResult {
    var image: UIImage
    var before: UIImage
    var warnings: [String]
    var milliseconds: Int
}

enum SwapError: LocalizedError {
    case noTargetFace, noMorphFace, landmarkMismatch, render
    var errorDescription: String? {
        switch self {
        case .noTargetFace: return "No face was found in your photo. Use a clear, front-facing photo with good light."
        case .noMorphFace: return "No face was found in the morph's reference image. Add a clear front-facing reference in the Morph Library."
        case .landmarkMismatch: return "Face landmarks could not be matched between the two images."
        case .render: return "The swap could not be rendered."
        }
    }
}

/// APHRODITE SWAP — on-device photo face replacement.
///
/// Pipeline (all local, no network, no ML downloads):
/// 1. Vision 76-point landmarks on both faces, plus derived forehead points.
/// 2. Delaunay triangulation of the photo's face; piecewise-affine warp of the morph face onto it.
/// 3. Reinhard L*a*b* colour transfer so the morph skin matches the photo's skin and white balance.
/// 4. Low-frequency lighting-ratio transfer so shadows and highlights follow the photo's light.
/// 5. Feathered hull mask composite, luminance detail, unified grain.
/// 6. Optional hair recolour and neck/arm skin harmonisation from Apple's semantic segmentation mattes.
///
/// This is a classic landmark-based swap. It is not a diffusion model and is not Wan2.2.
final class AphroditeSwapEngine {
    private let ctx = CIContext(options: [.cacheIntermediates: false])
    private let srgb = CGColorSpace(name: CGColorSpace.sRGB)!

    // MARK: Landmarks

    static func detectFace(in cg: CGImage) -> SwapFace? {
        let req = VNDetectFaceLandmarksRequest()
        req.revision = VNDetectFaceLandmarksRequestRevision3
        req.constellation = .constellation76Points
        do { try VNImageRequestHandler(cgImage: cg, orientation: .up, options: [:]).perform([req]) } catch { return nil }
        guard let obs = req.results?.max(by: { $0.boundingBox.width * $0.boundingBox.height < $1.boundingBox.width * $1.boundingBox.height }),
              let lm = obs.landmarks, let all = lm.allPoints, all.pointCount >= 40 else { return nil }
        let size = CGSize(width: cg.width, height: cg.height)
        func conv(_ r: VNFaceLandmarkRegion2D?) -> [CGPoint] {
            (r?.pointsInImage(imageSize: size) ?? []).map { CGPoint(x: $0.x, y: size.height - $0.y) }
        }
        var pts = conv(all)
        // Derived forehead points so the swap covers the brow ridge and lower forehead.
        let brows = conv(lm.leftEyebrow) + conv(lm.rightEyebrow)
        let contour = conv(lm.faceContour)
        if brows.count >= 4, let chin = contour.max(by: { $0.y < $1.y }) {
            let bc = SwapGeometry.centroid(brows)
            let len = max(1, hypot(bc.x - chin.x, bc.y - chin.y))
            let up = CGPoint(x: (bc.x - chin.x) / len, y: (bc.y - chin.y) / len)
            for b in brows { pts.append(CGPoint(x: b.x + up.x * len * 0.22, y: b.y + up.y * len * 0.22)) }
        }
        var face = SwapFace(points: pts, bounds: SwapGeometry.bounds(pts),
                            yaw: obs.yaw?.doubleValue ?? 0, roll: obs.roll?.doubleValue ?? 0)
        let le = conv(lm.leftEye), re = conv(lm.rightEye)
        if !le.isEmpty && !re.isEmpty {
            face.leftEye = SwapGeometry.centroid(le); face.rightEye = SwapGeometry.centroid(re)
        } else {
            let b = face.bounds
            face.leftEye = CGPoint(x: b.minX + b.width * 0.3, y: b.minY + b.height * 0.4)
            face.rightEye = CGPoint(x: b.minX + b.width * 0.7, y: b.minY + b.height * 0.4)
        }
        return face
    }

    // MARK: Swap

    func swap(target: SwapTarget, morph: UIImage, settings s: SwapSettings, maxDimension: CGFloat) throws -> SwapResult {
        let t0 = Date()
        var warnings: [String] = []

        // Target at working resolution.
        let e = target.image.extent
        let scale = min(1, maxDimension / max(e.width, e.height))
        let base = target.image.transformed(by: CGAffineTransform(translationX: -e.minX, y: -e.minY))
            .transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let W = Int(base.extent.width.rounded(.down)), H = Int(base.extent.height.rounded(.down))
        let full = CGRect(x: 0, y: 0, width: W, height: H)
        guard W > 64, H > 64, var targetCG = ctx.createCGImage(base, from: full, format: .RGBA8, colorSpace: srgb) else { throw SwapError.render }
        var hairMatte = target.hairMatte.map { Self.fit($0, to: full) }
        var skinMatte = target.skinMatte.map { Self.fit($0, to: full) }

        // Body: reshape toward the morph's proportions first, so everything else works on the new silhouette.
        if s.bodyReshape {
            let (plan, reason) = BodyReshaper.plan(cg: targetCG, body: s.body, amount: s.bodyAmount)
            if let plan, let warped = BodyReshaper.apply(plan, to: targetCG) {
                targetCG = warped
                func warpMatte(_ m: CIImage?) -> CIImage? {
                    guard let m, let mcg = ctx.createCGImage(m, from: full, format: .RGBA8, colorSpace: srgb),
                          let w = BodyReshaper.apply(plan, to: mcg) else { return nil }
                    return CIImage(cgImage: w)
                }
                hairMatte = warpMatte(hairMatte); skinMatte = warpMatte(skinMatte)
            } else if let reason {
                warnings.append(reason)
            }
        }
        let targetCI = CIImage(cgImage: targetCG)

        guard let srcCGFull = morph.normalizedUp().resized(maxDimension: 1600).cgImage else { throw SwapError.render }
        guard let dstFace = Self.detectFace(in: targetCG) else { throw SwapError.noTargetFace }
        guard let srcFace = Self.detectFace(in: srcCGFull) else { throw SwapError.noMorphFace }
        guard dstFace.points.count == srcFace.points.count else { throw SwapError.landmarkMismatch }
        if abs(dstFace.yaw) > 0.35 { warnings.append("Your face is turned to the side; a front-facing photo blends better.") }
        if abs(srcFace.yaw) > 0.35 { warnings.append("The morph reference is turned to the side; a frontal reference blends better.") }
        if abs(dstFace.yaw - srcFace.yaw) > 0.4 { warnings.append("Head angles differ a lot between the photo and the morph reference.") }
        if dstFace.bounds.width < 120 { warnings.append("The face is small in this photo, so detail is limited.") }

        // Crop the source to its face region to keep the per-triangle draws cheap.
        let sb = srcFace.bounds
        let srcCrop = sb.insetBy(dx: -sb.width * 0.15, dy: -sb.height * 0.15).integral
            .intersection(CGRect(x: 0, y: 0, width: srcCGFull.width, height: srcCGFull.height))
        guard let srcCG = srcCGFull.cropping(to: srcCrop) else { throw SwapError.render }
        let srcImage = UIImage(cgImage: srcCG)

        // Matching landmark sets, near-duplicates removed.
        let keep = SwapGeometry.uniqueIndices(dstFace.points)
        let dst = keep.map { dstFace.points[$0] }
        let src = keep.map { CGPoint(x: srcFace.points[$0].x - srcCrop.minX, y: srcFace.points[$0].y - srcCrop.minY) }
        let tris = SwapGeometry.delaunay(dst)
        guard tris.count > 10 else { throw SwapError.landmarkMismatch }

        // 2. Piecewise-affine warp.
        let fmt = UIGraphicsImageRendererFormat()
        fmt.scale = 1; fmt.opaque = false; fmt.preferredRange = .standard
        let warpedUI = UIGraphicsImageRenderer(size: CGSize(width: W, height: H), format: fmt).image { r in
            let c = r.cgContext
            c.interpolationQuality = .high
            for (i, j, k) in tris {
                guard let t = SwapGeometry.affine(from: (src[i], src[j], src[k]), to: (dst[i], dst[j], dst[k])) else { continue }
                let tri = SwapGeometry.scaled([dst[i], dst[j], dst[k]], about: SwapGeometry.centroid([dst[i], dst[j], dst[k]]), by: 1.03)
                c.saveGState()
                c.beginPath(); c.move(to: tri[0]); c.addLine(to: tri[1]); c.addLine(to: tri[2]); c.closePath()
                c.clip()
                c.concatenate(t)
                srcImage.draw(at: .zero)
                c.restoreGState()
            }
        }
        guard let warpedCG = warpedUI.cgImage, var warpedPx = Self.rgba(warpedCG, W, H), let targetPx = Self.rgba(targetCG, W, H) else { throw SwapError.render }

        // Masks: hard inner mask for statistics, soft mask for compositing.
        let hull = SwapGeometry.convexHull(dst)
        let hc = SwapGeometry.centroid(hull)
        guard let statMask = Self.mask(SwapGeometry.scaled(hull, about: hc, by: 0.82), W, H),
              let blendMaskCG = Self.maskImage(SwapGeometry.scaled(hull, about: hc, by: 0.93), W, H) else { throw SwapError.render }

        // 3. Colour transfer (Reinhard in L*a*b*).
        var labShift = (0.0, 0.0, 0.0)
        var targetMeanRGB: (UInt8, UInt8, UInt8)?
        warpedPx.withUnsafeMutableBufferPointer { wp in
            targetPx.withUnsafeBufferPointer { tp in
                guard let wBase = wp.baseAddress, let tBase = tp.baseAddress else { return }
                let inc: (Int) -> Bool = { statMask[$0] > 127 && wBase[$0 * 4 + 3] == 255 }
                guard let from = ColorTransfer.stats(UnsafePointer(wBase), count: W * H, include: inc),
                      let to = ColorTransfer.stats(tBase, count: W * H, include: { statMask[$0] > 127 }) else { return }
                targetMeanRGB = ColorTransfer.labToSrgb(to.mean.0, to.mean.1, to.mean.2)
                let cm = max(0, min(1, s.colorMatch))
                // Mean of the swapped face after transfer (linear in Lab).
                labShift = (from.mean.0 + (to.mean.0 - from.mean.0) * cm,
                            from.mean.1 + (to.mean.1 - from.mean.1) * cm,
                            from.mean.2 + (to.mean.2 - from.mean.2) * cm)
                guard cm > 0.001 else { return }
                let fb = dstFace.bounds.insetBy(dx: -dstFace.bounds.width * 0.1, dy: -dstFace.bounds.height * 0.1).integral.intersection(full)
                for y in Int(fb.minY)..<Int(fb.maxY) {
                    for x in Int(fb.minX)..<Int(fb.maxX) {
                        let o = (y * W + x) * 4
                        guard wBase[o + 3] == 255 else { continue }
                        let c = ColorTransfer.transfer(wBase[o], wBase[o + 1], wBase[o + 2], from: from, to: to, strength: cm)
                        wBase[o] = c.0; wBase[o + 1] = c.1; wBase[o + 2] = c.2
                    }
                }
            }
        }
        guard let coloredCG = Self.cgImage(warpedPx, W, H, srgb) else { throw SwapError.render }
        // Fill any gaps with the original photo so blurs never sample transparent black.
        var face = CIImage(cgImage: coloredCG).composited(over: targetCI)

        // 4. Lighting ratio transfer.
        let faceW = Double(dstFace.bounds.width)
        if s.lighting > 0.01 {
            let radius = max(4, faceW * 0.07)
            func lowpass(_ i: CIImage) -> CIImage {
                let lifted = i.applyingFilter("CIColorMatrix", parameters: ["inputBiasVector": CIVector(x: 0.02, y: 0.02, z: 0.02, w: 0)])
                return lifted.clampedToExtent().applyingGaussianBlur(sigma: radius).cropped(to: full)
            }
            let ratio = CIFilter.divideBlendMode()
            ratio.inputImage = lowpass(face); ratio.backgroundImage = lowpass(targetCI)
            let clampF = CIFilter.colorClamp()
            clampF.inputImage = ratio.outputImage
            clampF.minComponents = CIVector(x: 0.45, y: 0.45, z: 0.45, w: 1)
            clampF.maxComponents = CIVector(x: 1.8, y: 1.8, z: 1.8, w: 1)
            let mult = CIFilter.multiplyCompositing()
            mult.inputImage = clampF.outputImage; mult.backgroundImage = face
            if let lit = mult.outputImage?.cropped(to: full) {
                let mix = CIFilter.dissolveTransition()
                mix.inputImage = face; mix.targetImage = lit; mix.time = Float(max(0, min(1, s.lighting)))
                face = mix.outputImage?.cropped(to: full) ?? face
            }
        }

        // 5. Detail.
        if s.detail > 0.01 {
            let sh = CIFilter.sharpenLuminance()
            sh.inputImage = face; sh.sharpness = Float(s.detail * 0.9); sh.radius = 1.6
            face = sh.outputImage?.cropped(to: full) ?? face
        }

        // Real skin texture: add back the photo's own fine detail (pores, sensor noise),
        // which the warped reference face lost when it was resampled.
        if s.skinTexture > 0.01 {
            let zeroA = CIVector(x: 0, y: 0, z: 0, w: 0)
            let negBlur = targetCI.clampedToExtent().applyingGaussianBlur(sigma: 1.6).cropped(to: full)
                .applyingFilter("CIColorMatrix", parameters: [
                    "inputRVector": CIVector(x: -1, y: 0, z: 0, w: 0),
                    "inputGVector": CIVector(x: 0, y: -1, z: 0, w: 0),
                    "inputBVector": CIVector(x: 0, y: 0, z: -1, w: 0),
                    "inputAVector": zeroA])
            let hp = CIFilter.additionCompositing()
            hp.inputImage = negBlur; hp.backgroundImage = targetCI
            if let high = hp.outputImage?.cropped(to: full) {
                let a = CGFloat(max(0, min(1, s.skinTexture)))
                let scaled = high.applyingFilter("CIColorMatrix", parameters: [
                    "inputRVector": CIVector(x: a, y: 0, z: 0, w: 0),
                    "inputGVector": CIVector(x: 0, y: a, z: 0, w: 0),
                    "inputBVector": CIVector(x: 0, y: 0, z: a, w: 0),
                    "inputAVector": zeroA])
                let add = CIFilter.additionCompositing()
                add.inputImage = scaled; add.backgroundImage = face
                face = add.outputImage?.cropped(to: full) ?? face
            }
        }

        // Soft mask, scaled by strength.
        let featherSigma = max(1.5, faceW * (0.012 + 0.04 * s.feather))
        let ks = CGFloat(max(0, min(1, s.strength)))
        let softMask = CIImage(cgImage: blendMaskCG).clampedToExtent()
            .applyingGaussianBlur(sigma: featherSigma).cropped(to: full)
            .applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": CIVector(x: ks, y: 0, z: 0, w: 0),
                "inputGVector": CIVector(x: 0, y: ks, z: 0, w: 0),
                "inputBVector": CIVector(x: 0, y: 0, z: ks, w: 0)])

        // Hair: lift the morph's hair from its reference photo, align it to your head, and
        // remove your own hair where it would stick out from under it.
        var baseCI = targetCI
        var hairLayer: CIImage?
        if s.morphHair {
            let (layer, cleaned, note) = hairTransfer(targetCG: targetCG, targetPx: targetPx, dstFace: dstFace,
                                                      srcCG: srcCGFull, srcFace: srcFace, userHair: hairMatte, full: full)
            if let layer { hairLayer = layer; if let cleaned { baseCI = cleaned } }
            if let note { warnings.append(note) }
        }

        let blend = CIFilter.blendWithMask()
        blend.inputImage = face; blend.backgroundImage = baseCI; blend.maskImage = softMask
        var out = blend.outputImage?.cropped(to: full) ?? baseCI
        if let hairLayer {
            let over = CIFilter.sourceOverCompositing()
            over.inputImage = hairLayer; over.backgroundImage = out
            out = over.outputImage?.cropped(to: full) ?? out
        }

        // 6a. Skin harmonisation: shift neck/arm skin towards the new face's tone.
        if s.skinHarmonize {
            if let skin = skinMatte, let tm = targetMeanRGB {
                let fm = ColorTransfer.labToSrgb(labShift.0, labShift.1, labShift.2)
                func gain(_ a: UInt8, _ b: UInt8) -> CGFloat { CGFloat(max(0.6, min(1.6, (Double(a) + 4) / (Double(b) + 4)))) }
                let g = (gain(fm.0, tm.0), gain(fm.1, tm.1), gain(fm.2, tm.2))
                let toned = out.applyingFilter("CIColorMatrix", parameters: [
                    "inputRVector": CIVector(x: g.0, y: 0, z: 0, w: 0),
                    "inputGVector": CIVector(x: 0, y: g.1, z: 0, w: 0),
                    "inputBVector": CIVector(x: 0, y: 0, z: g.2, w: 0)])
                let notFace = softMask.applyingFilter("CIColorInvert")
                let m = CIFilter.multiplyCompositing()
                m.inputImage = skin.clampedToExtent().applyingGaussianBlur(sigma: 3).cropped(to: full)
                    .applyingFilter("CIColorMatrix", parameters: [
                        "inputRVector": CIVector(x: 0.8, y: 0, z: 0, w: 0),
                        "inputGVector": CIVector(x: 0, y: 0.8, z: 0, w: 0),
                        "inputBVector": CIVector(x: 0, y: 0, z: 0.8, w: 0)])
                m.backgroundImage = notFace
                let b2 = CIFilter.blendWithMask()
                b2.inputImage = toned; b2.backgroundImage = out; b2.maskImage = m.outputImage?.cropped(to: full)
                out = b2.outputImage?.cropped(to: full) ?? out
            } else {
                warnings.append("Skin harmonise needs a photo taken in Aphrodite Swap's camera (or a HEIC with skin data).")
            }
        }

        // 6b. Hair recolour to the morph's hair colour.
        if s.hairRecolor && hairLayer == nil {
            if let hair = hairMatte {
                let hcol = s.hairColor
                let mono = CIFilter.colorMonochrome()
                mono.inputImage = out
                mono.color = CIColor(red: CGFloat(hcol.r), green: CGFloat(hcol.g), blue: CGFloat(hcol.b))
                mono.intensity = 1
                let a = CGFloat(max(0, min(1, s.hairAmount)))
                let hm = hair.clampedToExtent().applyingGaussianBlur(sigma: 2).cropped(to: full)
                    .applyingFilter("CIColorMatrix", parameters: [
                        "inputRVector": CIVector(x: a, y: 0, z: 0, w: 0),
                        "inputGVector": CIVector(x: 0, y: a, z: 0, w: 0),
                        "inputBVector": CIVector(x: 0, y: 0, z: a, w: 0)])
                let b3 = CIFilter.blendWithMask()
                b3.inputImage = mono.outputImage?.cropped(to: full); b3.backgroundImage = out; b3.maskImage = hm
                out = b3.outputImage?.cropped(to: full) ?? out
            } else {
                warnings.append("Hair recolour needs a photo taken in Aphrodite Swap's camera (or a HEIC with hair data).")
            }
        }

        out = applyLook(out, s, full: full, faceWidth: faceW)

        // Unified grain so the swapped region and the rest of the photo share the same noise.
        if s.grain > 0.01, let noise = CIFilter.randomGenerator().outputImage {
            let a = CGFloat(s.grain * 0.07)
            let mono = noise.cropped(to: full).applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": CIVector(x: a, y: 0, z: 0, w: 0),
                "inputGVector": CIVector(x: a, y: 0, z: 0, w: 0),
                "inputBVector": CIVector(x: a, y: 0, z: 0, w: 0),
                "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 0),
                "inputBiasVector": CIVector(x: -a / 2, y: -a / 2, z: -a / 2, w: 0)])
            let add = CIFilter.additionCompositing()
            add.inputImage = mono; add.backgroundImage = out
            out = add.outputImage?.cropped(to: full) ?? out
        }

        let finalCI = CinemaProcessor.crop(out, to: s.aspect)
        let beforeCI = CinemaProcessor.crop(targetCI, to: s.aspect)
        guard let outCG = ctx.createCGImage(finalCI, from: finalCI.extent, format: .RGBA8, colorSpace: srgb),
              let beforeCG = ctx.createCGImage(beforeCI, from: beforeCI.extent, format: .RGBA8, colorSpace: srgb) else { throw SwapError.render }
        var result = UIImage(cgImage: outCG)
        if let d = s.disclosure, !d.isEmpty { result = DisclosureStamp.apply(to: result, text: d) }
        return SwapResult(image: result, before: UIImage(cgImage: beforeCG), warnings: warnings,
                          milliseconds: Int(Date().timeIntervalSince(t0) * 1000))
    }

    // MARK: Hair transfer

    /// Returns (aligned morph-hair layer with alpha, target with your stray hair removed, note).
    private func hairTransfer(targetCG: CGImage, targetPx: [UInt8], dstFace: SwapFace, srcCG: CGImage, srcFace: SwapFace,
                              userHair: CIImage?, full: CGRect) -> (CIImage?, CIImage?, String?) {
        let sw = srcCG.width, sh = srcCG.height
        let srcCI = CIImage(cgImage: srcCG)
        let processor = CinemaProcessor()
        guard let srcPerson = processor.personMask(for: srcCI, quality: .accurate),
              let srcPersonPx = grayBuffer(srcPerson, sw, sh),
              let srcPx = Self.rgba(srcCG, sw, sh) else { return (nil, nil, "Couldn't separate the morph's hair from its photo.") }
        let matte: [UInt8]? = srcPx.withUnsafeBufferPointer { b in
            b.baseAddress.flatMap { HairTransfer.estimateMatte(px: $0, w: sw, h: sh, person: srcPersonPx, face: srcFace) }
        }
        guard let matte, let matteCG = Self.grayImage(matte, sw, sh) else {
            return (nil, nil, "The morph's hair couldn't be separated (hair too close to skin or clothing colour). Using your hair.")
        }

        // Morph hair as a premultiplied RGBA layer in reference space, brightness-matched to your photo.
        let soft = CIImage(cgImage: matteCG).clampedToExtent().applyingGaussianBlur(sigma: 1.2).cropped(to: srcCI.extent)
        var tone = srcCI
        let sb = CGRect(x: srcFace.bounds.midX - srcFace.bounds.width * 0.2, y: srcFace.bounds.midY, width: srcFace.bounds.width * 0.4, height: srcFace.bounds.height * 0.2)
        let db = CGRect(x: dstFace.bounds.midX - dstFace.bounds.width * 0.2, y: dstFace.bounds.midY, width: dstFace.bounds.width * 0.4, height: dstFace.bounds.height * 0.2)
        let tw = targetCG.width
        let srcL = srcPx.withUnsafeBufferPointer { b in b.baseAddress.flatMap { HairTransfer.stats($0, w: sw, rect: sb, include: { _ in true }) } }
        let dstL = targetPx.withUnsafeBufferPointer { b in b.baseAddress.flatMap { HairTransfer.stats($0, w: tw, rect: db, include: { _ in true }) } }
        if let a = srcL, let b = dstL {
            let k = CGFloat(max(0.6, min(1.5, (b.mean.0 + 5) / (a.mean.0 + 5))))
            tone = tone.applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": CIVector(x: k, y: 0, z: 0, w: 0),
                "inputGVector": CIVector(x: 0, y: k, z: 0, w: 0),
                "inputBVector": CIVector(x: 0, y: 0, z: k, w: 0)])
        }
        let cut = CIFilter.blendWithMask()
        cut.inputImage = tone; cut.backgroundImage = CIImage(color: .clear).cropped(to: srcCI.extent); cut.maskImage = soft
        guard let cutOut = cut.outputImage, let cutCG = ctx.createCGImage(cutOut, from: srcCI.extent, format: .RGBA8, colorSpace: srgb) else {
            return (nil, nil, nil)
        }

        // Align by the eyes (rotation + scale + translation) and draw into your photo's space.
        let t = HairTransfer.similarity(from: (srcFace.leftEye, srcFace.rightEye), to: (dstFace.leftEye, dstFace.rightEye))
        let fmt = UIGraphicsImageRendererFormat()
        fmt.scale = 1; fmt.opaque = false; fmt.preferredRange = .standard
        let layerUI = UIGraphicsImageRenderer(size: full.size, format: fmt).image { r in
            r.cgContext.interpolationQuality = .high
            r.cgContext.concatenate(t)
            UIImage(cgImage: cutCG).draw(at: .zero)
        }
        guard let layerCG = layerUI.cgImage else { return (nil, nil, nil) }
        let layer = CIImage(cgImage: layerCG)

        // Your hair: from the camera's hair matte, otherwise estimated the same way.
        var myHair = userHair
        let targetCI = CIImage(cgImage: targetCG)
        let tPerson = processor.personMask(for: targetCI, quality: .accurate)
        if myHair == nil, let tp = tPerson, let tpx = grayBuffer(tp, tw, targetCG.height) {
            let m: [UInt8]? = targetPx.withUnsafeBufferPointer { b in
                b.baseAddress.flatMap { HairTransfer.estimateMatte(px: $0, w: tw, h: targetCG.height, person: tpx, face: dstFace) }
            }
            if let m, let mcg = Self.grayImage(m, tw, targetCG.height) { myHair = CIImage(cgImage: mcg) }
        }
        guard let mine = myHair, let tp = tPerson else { return (layer, nil, nil) }

        // Remove your hair: fill it from the surrounding background (normalized convolution).
        let bg = tp.applyingFilter("CIColorInvert").cropped(to: full)
        let sigma = Double(dstFace.bounds.width) * 0.45
        let masked = CIFilter.blendWithMask()
        masked.inputImage = targetCI; masked.backgroundImage = CIImage(color: .black).cropped(to: full); masked.maskImage = bg
        let num = (masked.outputImage ?? targetCI).clampedToExtent().applyingGaussianBlur(sigma: sigma).cropped(to: full)
        let den = bg.clampedToExtent().applyingGaussianBlur(sigma: sigma).cropped(to: full)
            .applyingFilter("CIColorMatrix", parameters: ["inputBiasVector": CIVector(x: 0.003, y: 0.003, z: 0.003, w: 0)])
        let div = CIFilter.divideBlendMode()
        div.inputImage = den; div.backgroundImage = num
        guard let fill = div.outputImage?.cropped(to: full) else { return (layer, nil, nil) }
        // Grow your hair matte a little so no fringe is left, but never touch your face.
        let grown = mine.clampedToExtent().applyingGaussianBlur(sigma: 4).cropped(to: full)
            .applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": CIVector(x: 2, y: 0, z: 0, w: 0), "inputGVector": CIVector(x: 0, y: 2, z: 0, w: 0),
                "inputBVector": CIVector(x: 0, y: 0, z: 2, w: 0)])
            .applyingFilter("CIColorClamp")
        let clean = CIFilter.blendWithMask()
        clean.inputImage = fill; clean.backgroundImage = targetCI; clean.maskImage = grown
        return (layer, clean.outputImage?.cropped(to: full), nil)
    }

    private func grayBuffer(_ img: CIImage, _ w: Int, _ h: Int) -> [UInt8]? {
        var buf = [UInt8](repeating: 0, count: w * h)
        let e = img.extent
        let fitted = img.transformed(by: CGAffineTransform(translationX: -e.minX, y: -e.minY))
            .transformed(by: CGAffineTransform(scaleX: CGFloat(w) / max(1, e.width), y: CGFloat(h) / max(1, e.height)))
        buf.withUnsafeMutableBytes { raw in
            guard let base = raw.baseAddress else { return }
            ctx.render(fitted, toBitmap: base, rowBytes: w, bounds: CGRect(x: 0, y: 0, width: w, height: h), format: .L8, colorSpace: nil)
        }
        return buf
    }

    static func grayImage(_ px: [UInt8], _ w: Int, _ h: Int) -> CGImage? {
        guard let provider = CGDataProvider(data: Data(px) as CFData) else { return nil }
        return CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(),
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue), provider: provider, decode: nil,
                       shouldInterpolate: true, intent: .defaultIntent)
    }

    // MARK: Photographic looks

    private func toneCurve(_ i: CIImage, _ p: [(CGFloat, CGFloat)]) -> CIImage {
        let f = CIFilter.toneCurve()
        f.inputImage = i
        f.point0 = CGPoint(x: p[0].0, y: p[0].1); f.point1 = CGPoint(x: p[1].0, y: p[1].1)
        f.point2 = CGPoint(x: p[2].0, y: p[2].1); f.point3 = CGPoint(x: p[3].0, y: p[3].1)
        f.point4 = CGPoint(x: p[4].0, y: p[4].1)
        return f.outputImage ?? i
    }

    private func bloom(_ i: CIImage, radius: Double, intensity: Double, full: CGRect) -> CIImage {
        let b = CIFilter.bloom()
        b.inputImage = i.clampedToExtent(); b.radius = Float(radius); b.intensity = Float(intensity)
        return b.outputImage?.cropped(to: full) ?? i
    }

    private func applyLook(_ input: CIImage, _ s: SwapSettings, full: CGRect, faceWidth: Double) -> CIImage {
        var out = input
        switch s.look {
        case .natural:
            return out
        case .cinematic:
            // Shallow depth of field: blur everything except the person.
            if s.backgroundBlur > 0.01, let person = CinemaProcessor().personMask(for: out, quality: .accurate) {
                let sigma = max(2, Double(full.width) * 0.009 * s.backgroundBlur)
                let blurred = out.clampedToExtent().applyingGaussianBlur(sigma: sigma).cropped(to: full)
                let m = CIFilter.blendWithMask()
                m.inputImage = out; m.backgroundImage = blurred
                m.maskImage = person.clampedToExtent().applyingGaussianBlur(sigma: 3).cropped(to: full)
                out = m.outputImage?.cropped(to: full) ?? out
            }
            // Warm, slightly desaturated film tone with lifted blacks and soft highlights.
            out = out.applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": CIVector(x: 1.04, y: 0, z: 0, w: 0),
                "inputGVector": CIVector(x: 0, y: 1.0, z: 0, w: 0),
                "inputBVector": CIVector(x: 0, y: 0, z: 0.93, w: 0)])
            out = toneCurve(out, [(0, 0.04), (0.25, 0.21), (0.5, 0.49), (0.75, 0.78), (1, 0.96)])
            let cc = CIFilter.colorControls()
            cc.inputImage = out; cc.saturation = 0.92; cc.contrast = 1; cc.brightness = 0
            out = cc.outputImage ?? out
            out = bloom(out, radius: max(6, faceWidth * 0.04), intensity: 0.22, full: full)
            let v = CIFilter.vignette()
            v.inputImage = out; v.intensity = 0.45; v.radius = Float(max(full.width, full.height) / 1000)
            out = v.outputImage?.cropped(to: full) ?? out
        case .studio:
            out = toneCurve(out, [(0, 0.02), (0.25, 0.26), (0.5, 0.52), (0.75, 0.78), (1, 0.99)])
            let cc = CIFilter.colorControls()
            cc.inputImage = out; cc.saturation = 0.97; cc.contrast = 0.97; cc.brightness = 0.01
            out = cc.outputImage ?? out
            out = bloom(out, radius: max(5, faceWidth * 0.03), intensity: 0.12, full: full)
        }
        return out.cropped(to: full)
    }

    // MARK: Export with AI-content metadata

    /// JPEG data carrying an AI-modification note in TIFF/EXIF/IPTC metadata.
    static func exportData(_ image: UIImage, morphName: String) -> Data? {
        guard let cg = image.cgImage else { return nil }
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        let note = "AI-modified: face replaced with the fictional/authorized character \"\(morphName)\" using Aphrodite Swap (on-device)."
        let props: [CFString: Any] = [
            kCGImageDestinationLossyCompressionQuality: 0.93,
            kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFImageDescription: note,
                                             kCGImagePropertyTIFFSoftware: "Aphrodite Client 0.1.6"],
            kCGImagePropertyExifDictionary: [kCGImagePropertyExifUserComment: note],
            kCGImagePropertyIPTCDictionary: [kCGImagePropertyIPTCCaptionAbstract: note,
                                             kCGImagePropertyIPTCExtDigitalSourceType: "http://cv.iptc.org/newscodes/digitalsourcetype/compositeWithTrainedAlgorithmicMedia"]
        ]
        CGImageDestinationAddImage(dest, cg, props as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { return nil }
        return data as Data
    }

    // MARK: Bitmap helpers

    static func rgba(_ cg: CGImage, _ w: Int, _ h: Int) -> [UInt8]? {
        var buf = [UInt8](repeating: 0, count: w * h * 4)
        let ok: Bool = buf.withUnsafeMutableBytes { raw in
            guard let c = CGContext(data: raw.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                    space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            c.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        return ok ? buf : nil
    }

    static func cgImage(_ px: [UInt8], _ w: Int, _ h: Int, _ cs: CGColorSpace) -> CGImage? {
        guard let provider = CGDataProvider(data: Data(px) as CFData) else { return nil }
        return CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4, space: cs,
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }

    /// Gray 8-bit bitmap with the polygon filled (row 0 = top).
    static func mask(_ poly: [CGPoint], _ w: Int, _ h: Int) -> [UInt8]? {
        guard poly.count >= 3 else { return nil }
        var buf = [UInt8](repeating: 0, count: w * h)
        let ok: Bool = buf.withUnsafeMutableBytes { raw in
            guard let c = CGContext(data: raw.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                                    space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            c.translateBy(x: 0, y: CGFloat(h)); c.scaleBy(x: 1, y: -1)
            c.setFillColor(gray: 1, alpha: 1)
            c.addLines(between: poly); c.closePath(); c.fillPath()
            return true
        }
        return ok ? buf : nil
    }

    static func maskImage(_ poly: [CGPoint], _ w: Int, _ h: Int) -> CGImage? {
        guard let px = mask(poly, w, h), let provider = CGDataProvider(data: Data(px) as CFData) else { return nil }
        return CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(),
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue), provider: provider, decode: nil,
                       shouldInterpolate: true, intent: .defaultIntent)
    }

    /// Scales a (lower-resolution) matte to cover `rect`.
    static func fit(_ m: CIImage, to rect: CGRect) -> CIImage {
        let e = m.extent
        guard e.width > 0, e.height > 0 else { return m }
        return m.transformed(by: CGAffineTransform(translationX: -e.minX, y: -e.minY))
            .transformed(by: CGAffineTransform(scaleX: rect.width / e.width, y: rect.height / e.height))
    }
}
