import ARKit
import SceneKit
import Vision
import CoreImage
import UIKit

/// Face landmarks with a fixed, region-by-region point order, so two faces correspond point-for-point.
struct LandmarkSet {
    var points: [CGPoint]          // top-left pixel coordinates
    var innerLips: Set<Int>
    var eyes: (left: Set<Int>, right: Set<Int>)
    var yaw: Double

    static func detect(in cg: CGImage, orientation: CGImagePropertyOrientation = .up) -> LandmarkSet? {
        let req = VNDetectFaceLandmarksRequest()
        req.revision = VNDetectFaceLandmarksRequestRevision3
        req.constellation = .constellation76Points
        do { try VNImageRequestHandler(cgImage: cg, orientation: orientation, options: [:]).perform([req]) } catch { return nil }
        guard let obs = req.results?.max(by: { $0.boundingBox.width * $0.boundingBox.height < $1.boundingBox.width * $1.boundingBox.height }),
              let lm = obs.landmarks else { return nil }
        let size = CGSize(width: cg.width, height: cg.height)
        func conv(_ r: VNFaceLandmarkRegion2D?) -> [CGPoint]? {
            guard let r, r.pointCount > 0 else { return nil }
            return r.pointsInImage(imageSize: size).map { CGPoint(x: $0.x, y: size.height - $0.y) }
        }
        guard let contour = conv(lm.faceContour), let lb = conv(lm.leftEyebrow), let rb = conv(lm.rightEyebrow),
              let le = conv(lm.leftEye), let re = conv(lm.rightEye), let nose = conv(lm.nose),
              let crest = conv(lm.noseCrest), let outer = conv(lm.outerLips), let inner = conv(lm.innerLips) else { return nil }
        var pts: [CGPoint] = []
        func add(_ p: [CGPoint]) -> Set<Int> { let s = Set(pts.count..<(pts.count + p.count)); pts += p; return s }
        _ = add(contour); _ = add(lb); _ = add(rb)
        let leftSet = add(le), rightSet = add(re)
        _ = add(nose); _ = add(crest); _ = add(outer)
        let innerSet = add(inner)
        // Forehead points above each brow point, so the forehead blends too.
        if let chin = contour.max(by: { $0.y < $1.y }) {
            let brows = lb + rb
            let bc = SwapGeometry.centroid(brows)
            let len = max(1, hypot(bc.x - chin.x, bc.y - chin.y))
            let up = CGPoint(x: (bc.x - chin.x) / len, y: (bc.y - chin.y) / len)
            _ = add(brows.map { CGPoint(x: $0.x + up.x * len * 0.24, y: $0.y + up.y * len * 0.24) })
        }
        return LandmarkSet(points: pts, innerLips: innerSet, eyes: (leftSet, rightSet), yaw: obs.yaw?.doubleValue ?? 0)
    }
}

/// WAN X LIVE "Photo face": a photographic, real-time face replacement.
///
/// Instead of a CG mask, the morph's actual reference photo is warped onto the tracked face:
/// 1. Reference photo → Vision landmarks → Delaunay triangulation (once per reference).
/// 2. Calibration (once, while you look at the camera): Vision landmarks on a live camera frame
///    are bound to triangles of the ARKit face mesh with barycentric weights.
/// 3. Every frame: bound points follow the ARKit mesh (60 fps, smooth, expressions, head turns),
///    and the reference photo is drawn through that mesh, unlit, so it keeps its photographic look.
/// 4. The reference is colour-matched to your skin at calibration; its edge is feathered; the
///    mouth interior (and optionally the eyes) stay yours, so teeth, blinks and gaze are real.
final class PhotorealFaceSwap {
    let node = SCNNode()
    private let material = SCNMaterial()
    private let ctx = CIContext(options: [.cacheIntermediates: false])
    private let srgb = CGColorSpace(name: CGColorSpace.sRGB)!
    private let lock = NSLock()

    private struct Reference {
        let key: String
        let image: CGImage
        let landmarks: LandmarkSet
        let keep: [Int]            // landmark indices used (near-duplicates removed)
        let triangles: [Int32]     // indices into `keep`
        let uv: [CGPoint]          // normalized texture coordinates for each kept point
    }
    struct Binding { var i0: Int; var i1: Int; var i2: Int; var w: SIMD3<Float> }

    // Shared (lock-protected)
    private var reference: Reference?
    private var loadingKey = ""
    private var bindings: [Binding]?
    private var pendingTexture: UIImage?
    private var calibrating = false
    private var lastAttempt: TimeInterval = 0
    private var workingOrientation: CGImagePropertyOrientation?
    private var statusText = "Loading morph photo…"

    // Render thread
    private var builtKey = ""
    private var element: SCNGeometryElement?
    private var uvSource: SCNGeometrySource?

    init() {
        material.lightingModel = .constant
        material.isDoubleSided = true
        material.readsFromDepthBuffer = false
        material.writesToDepthBuffer = false
        material.blendMode = .alpha
        node.renderingOrder = 50
        node.isHidden = true
    }

    var status: String { lock.lock(); defer { lock.unlock() }; return statusText }
    var isReady: Bool { lock.lock(); defer { lock.unlock() }; return bindings != nil && reference != nil }

    private func setStatus(_ s: String) { lock.lock(); statusText = s; lock.unlock() }

    /// Loads a new reference photo when `key` changes (asynchronously, on `queue`).
    func setReference(_ image: UIImage?, key: String, keepRealEyes: Bool, queue: DispatchQueue) {
        let fullKey = key + (keepRealEyes ? "-eyes" : "")
        lock.lock()
        if fullKey == loadingKey { lock.unlock(); return }
        loadingKey = fullKey; reference = nil; bindings = nil; pendingTexture = nil
        statusText = image == nil ? "Add a front-facing reference photo to this morph" : "Loading morph photo…"
        lock.unlock()
        guard let image else { return }
        queue.async { [weak self] in
            guard let self else { return }
            guard let cg = image.normalizedUp().resized(maxDimension: 1024).cgImage,
                  let lm = LandmarkSet.detect(in: cg) else {
                self.setStatus("No face found in the morph's reference photo"); return
            }
            let keep = SwapGeometry.uniqueIndices(lm.points)
            let kp = keep.map { lm.points[$0] }
            func inside(_ s: Set<Int>, _ a: Int, _ b: Int, _ c: Int) -> Bool { s.contains(keep[a]) && s.contains(keep[b]) && s.contains(keep[c]) }
            var tris: [Int32] = []
            for (a, b, c) in SwapGeometry.delaunay(kp) {
                if inside(lm.innerLips, a, b, c) { continue }                 // your real mouth/teeth show through
                if keepRealEyes && (inside(lm.eyes.left, a, b, c) || inside(lm.eyes.right, a, b, c)) { continue }
                tris += [Int32(a), Int32(b), Int32(c)]
            }
            let W = CGFloat(cg.width), H = CGFloat(cg.height)
            let ref = Reference(key: fullKey, image: cg, landmarks: lm, keep: keep, triangles: tris,
                                uv: kp.map { CGPoint(x: $0.x / W, y: $0.y / H) })
            self.lock.lock()
            if self.loadingKey == fullKey { self.reference = ref; self.statusText = "Look straight at the camera to calibrate" }
            self.lock.unlock()
        }
    }

    func recalibrate() { lock.lock(); bindings = nil; statusText = "Look straight at the camera to calibrate"; lock.unlock() }

    // MARK: Calibration (session thread → background queue)

    func calibrateIfNeeded(frame: ARFrame, queue: DispatchQueue) {
        lock.lock()
        guard let ref = reference, bindings == nil, !calibrating, frame.timestamp - lastAttempt > 0.4 else { lock.unlock(); return }
        guard let anchor = frame.anchors.compactMap({ $0 as? ARFaceAnchor }).first, anchor.isTracked else { lock.unlock(); return }
        calibrating = true; lastAttempt = frame.timestamp
        let orientationHint = workingOrientation
        lock.unlock()
        let buffer = frame.capturedImage, camera = frame.camera
        let verts = anchor.geometry.vertices, tri = anchor.geometry.triangleIndices, transform = anchor.transform
        queue.async { [weak self] in
            guard let self else { return }
            self.calibrate(ref: ref, buffer: buffer, camera: camera, verts: verts, tri: tri, transform: transform, hint: orientationHint)
            self.lock.lock(); self.calibrating = false; self.lock.unlock()
        }
    }

    private func calibrate(ref: Reference, buffer: CVPixelBuffer, camera: ARCamera, verts: [SIMD3<Float>],
                           tri: [Int16], transform: simd_float4x4, hint: CGImagePropertyOrientation?) {
        let raw = CIImage(cvPixelBuffer: buffer)
        let W = raw.extent.width, H = raw.extent.height

        // Find an orientation in which the face is upright, run Vision there.
        let candidates: [CGImagePropertyOrientation] = hint.map { [$0] } ?? [.right, .left, .leftMirrored, .rightMirrored, .up]
        var found: (LandmarkSet, CGAffineTransform, CGRect, CGImage, CGImagePropertyOrientation)?
        for o in candidates {
            let t = raw.orientationTransform(for: o)
            let oriented = raw.transformed(by: t)
            let oe = oriented.extent
            guard let ocg = ctx.createCGImage(oriented, from: oe, format: .RGBA8, colorSpace: srgb),
                  let lm = LandmarkSet.detect(in: ocg), lm.points.count == ref.landmarks.points.count else { continue }
            found = (lm, t, oe, ocg, o); break
        }
        guard let hit = found else { setStatus("Face the camera in good light to calibrate"); return }
        let (live, toOriented, oe, ocg, orient) = hit
        lock.lock(); workingOrientation = orient; lock.unlock()
        guard abs(live.yaw) < 0.3 else { setStatus("Look straight at the camera to calibrate"); return }

        // Oriented top-left pixels → raw top-left pixels.
        let inv = toOriented.inverted()
        func toRaw(_ p: CGPoint) -> CGPoint {
            let ci = CGPoint(x: p.x + oe.minX, y: (oe.height - p.y) + oe.minY).applying(inv)
            return CGPoint(x: ci.x, y: H - ci.y)
        }

        // Project the ARKit face mesh into the raw camera image.
        let viewport = CGSize(width: W, height: H)
        let camInv = camera.transform.inverse
        var screen = [CGPoint](); screen.reserveCapacity(verts.count)
        var depth = [Float](); depth.reserveCapacity(verts.count)
        for v in verts {
            let w = transform * SIMD4<Float>(v.x, v.y, v.z, 1)
            screen.append(camera.projectPoint(SIMD3<Float>(w.x, w.y, w.z), orientation: .landscapeRight, viewportSize: viewport))
            depth.append((camInv * w).z)
        }

        // Bind each landmark to the front-most mesh triangle under it.
        var binds: [Binding] = []
        binds.reserveCapacity(ref.keep.count)
        for k in ref.keep {
            let p = toRaw(live.points[k])
            var best: Binding?
            var bestZ = -Float.greatestFiniteMagnitude
            var t = 0
            while t + 2 < tri.count {
                let i0 = Int(tri[t]), i1 = Int(tri[t + 1]), i2 = Int(tri[t + 2])
                t += 3
                if let w = Self.barycentric(p, screen[i0], screen[i1], screen[i2]) {
                    let z = depth[i0] * w.x + depth[i1] * w.y + depth[i2] * w.z
                    if z > bestZ { bestZ = z; best = Binding(i0: i0, i1: i1, i2: i2, w: w) }
                }
            }
            if best == nil {   // outside the mesh: pin to the nearest vertex
                var bi = 0, bd = CGFloat.greatestFiniteMagnitude
                for (i, s) in screen.enumerated() { let d = hypot(s.x - p.x, s.y - p.y); if d < bd { bd = d; bi = i } }
                best = Binding(i0: bi, i1: bi, i2: bi, w: SIMD3<Float>(1, 0, 0))
            }
            binds.append(best!)
        }

        // Colour-match the reference to your skin and feather its edge.
        let texture = makeTexture(ref: ref, live: live, liveImage: ocg)
        lock.lock()
        if reference?.key == ref.key {
            bindings = binds
            pendingTexture = texture
            statusText = "Photo face ready"
        }
        lock.unlock()
    }

    static func barycentric(_ p: CGPoint, _ a: CGPoint, _ b: CGPoint, _ c: CGPoint) -> SIMD3<Float>? {
        let v0 = CGPoint(x: b.x - a.x, y: b.y - a.y), v1 = CGPoint(x: c.x - a.x, y: c.y - a.y), v2 = CGPoint(x: p.x - a.x, y: p.y - a.y)
        let den = v0.x * v1.y - v1.x * v0.y
        guard abs(den) > 1e-6 else { return nil }
        let v = (v2.x * v1.y - v1.x * v2.y) / den
        let w = (v0.x * v2.y - v2.x * v0.y) / den
        let u = 1 - v - w
        guard u >= 0, v >= 0, w >= 0 else { return nil }
        return SIMD3<Float>(Float(u), Float(v), Float(w))
    }

    private func makeTexture(ref: Reference, live: LandmarkSet, liveImage: CGImage) -> UIImage? {
        let rw = ref.image.width, rh = ref.image.height, lw = liveImage.width, lh = liveImage.height
        guard var refPx = AphroditeSwapEngine.rgba(ref.image, rw, rh),
              let livePx = AphroditeSwapEngine.rgba(liveImage, lw, lh) else { return nil }
        let refPts = ref.keep.map { ref.landmarks.points[$0] }
        let livePts = ref.keep.map { live.points[$0] }
        let refHull = SwapGeometry.convexHull(refPts), liveHull = SwapGeometry.convexHull(livePts)
        let rc = SwapGeometry.centroid(refHull), lc = SwapGeometry.centroid(liveHull)
        if let rm = AphroditeSwapEngine.mask(SwapGeometry.scaled(refHull, about: rc, by: 0.82), rw, rh),
           let lm = AphroditeSwapEngine.mask(SwapGeometry.scaled(liveHull, about: lc, by: 0.82), lw, lh) {
            refPx.withUnsafeMutableBufferPointer { rp in
                livePx.withUnsafeBufferPointer { lp in
                    guard let rb = rp.baseAddress, let lb = lp.baseAddress,
                          let from = ColorTransfer.stats(UnsafePointer(rb), count: rw * rh, include: { rm[$0] > 127 }),
                          let to = ColorTransfer.stats(lb, count: lw * lh, include: { lm[$0] > 127 }) else { return }
                    let fb = SwapGeometry.bounds(refHull).integral.intersection(CGRect(x: 0, y: 0, width: rw, height: rh))
                    guard !fb.isNull else { return }
                    for y in Int(fb.minY)..<Int(fb.maxY) {
                        for x in Int(fb.minX)..<Int(fb.maxX) {
                            let o = (y * rw + x) * 4
                            let c = ColorTransfer.transfer(rb[o], rb[o + 1], rb[o + 2], from: from, to: to, strength: 0.8)
                            rb[o] = c.0; rb[o + 1] = c.1; rb[o + 2] = c.2
                        }
                    }
                }
            }
        }
        guard let colored = AphroditeSwapEngine.cgImage(refPx, rw, rh, srgb),
              let maskCG = AphroditeSwapEngine.maskImage(SwapGeometry.scaled(refHull, about: rc, by: 0.93), rw, rh) else { return nil }
        let full = CGRect(x: 0, y: 0, width: rw, height: rh)
        let faceW = Double(SwapGeometry.bounds(refHull).width)
        let soft = CIImage(cgImage: maskCG).clampedToExtent().applyingGaussianBlur(sigma: max(2, faceW * 0.035)).cropped(to: full)
        let f = CIFilter(name: "CIBlendWithMask")!
        f.setValue(CIImage(cgImage: colored), forKey: kCIInputImageKey)
        f.setValue(CIImage(color: .clear).cropped(to: full), forKey: kCIInputBackgroundImageKey)
        f.setValue(soft, forKey: kCIInputMaskImageKey)
        guard let out = f.outputImage, let cg = ctx.createCGImage(out, from: full, format: .RGBA8, colorSpace: srgb) else { return nil }
        return UIImage(cgImage: cg)
    }

    // MARK: Per-frame (render thread)

    func update(anchor: ARFaceAnchor) {
        lock.lock()
        let b = bindings, ref = reference, tex = pendingTexture
        pendingTexture = nil
        lock.unlock()
        guard let b, let ref, b.count == ref.uv.count else { node.isHidden = true; return }
        if let tex { material.diffuse.contents = tex }
        if builtKey != ref.key || element == nil || uvSource == nil {
            element = SCNGeometryElement(indices: ref.triangles, primitiveType: .triangles)
            uvSource = SCNGeometrySource(textureCoordinates: ref.uv)
            builtKey = ref.key
        }
        guard let element, let uvSource else { return }
        let v = anchor.geometry.vertices
        var pos: [SCNVector3] = []
        pos.reserveCapacity(b.count)
        for x in b where x.i0 < v.count && x.i1 < v.count && x.i2 < v.count {
            let p = v[x.i0] * x.w.x + v[x.i1] * x.w.y + v[x.i2] * x.w.z
            pos.append(SCNVector3(p.x, p.y, p.z + 0.0015))
        }
        guard pos.count == b.count else { return }
        let g = SCNGeometry(sources: [SCNGeometrySource(vertices: pos), uvSource], elements: [element])
        g.materials = [material]
        node.geometry = g
    }

    /// Scales brightness with the room light (the photo itself is unlit).
    func setLight(ambientIntensity: CGFloat, opacity: CGFloat) {
        let k = max(0.55, min(1.0, ambientIntensity / 1000))
        material.multiply.contents = UIColor(white: k, alpha: 1)
        node.opacity = opacity
    }
}
