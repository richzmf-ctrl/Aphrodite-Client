import UIKit
import Vision
import CoreImage

/// Hair transfer for APHRODITE SWAP: lifts the morph's hair out of its reference photo,
/// aligns it to your head, removes your own hair where it would stick out, and layers it on.
enum HairTransfer {
    /// Similarity transform (rotation + uniform scale + translation) mapping a.0→b.0 and a.1→b.1.
    static func similarity(from a: (CGPoint, CGPoint), to b: (CGPoint, CGPoint)) -> CGAffineTransform {
        let va = CGPoint(x: a.1.x - a.0.x, y: a.1.y - a.0.y), vb = CGPoint(x: b.1.x - b.0.x, y: b.1.y - b.0.y)
        let la = max(1e-6, hypot(va.x, va.y)), lb = hypot(vb.x, vb.y)
        let s = lb / la
        let ang = atan2(vb.y, vb.x) - atan2(va.y, va.x)
        return CGAffineTransform(translationX: b.0.x, y: b.0.y)
            .rotated(by: ang).scaledBy(x: s, y: s).translatedBy(x: -a.0.x, y: -a.0.y)
    }

    struct LabStats { var mean: (Double, Double, Double); var std: (Double, Double, Double) }

    static func stats(_ px: UnsafePointer<UInt8>, w: Int, rect: CGRect, include: (Int) -> Bool) -> LabStats? {
        var n = 0.0, s = (0.0, 0.0, 0.0), s2 = (0.0, 0.0, 0.0)
        let r = rect.integral
        guard r.width > 1, r.height > 1 else { return nil }
        for y in stride(from: Int(r.minY), to: Int(r.maxY), by: 2) {
            for x in stride(from: Int(r.minX), to: Int(r.maxX), by: 2) {
                let i = y * w + x
                guard include(i) else { continue }
                let l = ColorTransfer.srgbToLab(px[i * 4], px[i * 4 + 1], px[i * 4 + 2])
                s.0 += l.0; s.1 += l.1; s.2 += l.2
                s2.0 += l.0 * l.0; s2.1 += l.1 * l.1; s2.2 += l.2 * l.2
                n += 1
            }
        }
        guard n >= 40 else { return nil }
        let m = (s.0 / n, s.1 / n, s.2 / n)
        func sd(_ q: Double, _ mm: Double) -> Double { sqrt(max(0, q / n - mm * mm)) }
        return LabStats(mean: m, std: (sd(s2.0, m.0), sd(s2.1, m.1), sd(s2.2, m.2)))
    }

    static func distance(_ l: (Double, Double, Double), _ st: LabStats) -> Double {
        let dL = (l.0 - st.mean.0) * (l.0 - st.mean.0) / (st.std.0 * st.std.0 + 36)
        let da = (l.1 - st.mean.1) * (l.1 - st.mean.1) / (st.std.1 * st.std.1 + 9)
        let db = (l.2 - st.mean.2) * (l.2 - st.mean.2) / (st.std.2 * st.std.2 + 9)
        return sqrt((dL + da + db) / 3)
    }

    /// Estimates a soft hair matte (0–255, row 0 = top) from colour: hair is sampled just above the
    /// forehead, skin from the cheeks, and person pixels around the head that look like the hair
    /// (and not like the skin) are kept. Works best when hair, skin and clothing differ in colour.
    static func estimateMatte(px: UnsafePointer<UInt8>, w: Int, h: Int, person: [UInt8], face: SwapFace) -> [UInt8]? {
        let fb = face.bounds
        let fw = fb.width, fh = fb.height
        let img = CGRect(x: 0, y: 0, width: w, height: h)
        let hairBand = CGRect(x: fb.midX - fw * 0.3, y: fb.minY - fh * 0.32, width: fw * 0.6, height: fh * 0.28).intersection(img)
        let skinBand = CGRect(x: fb.midX - fw * 0.22, y: fb.midY, width: fw * 0.44, height: fh * 0.18).intersection(img)
        guard !hairBand.isNull, !skinBand.isNull,
              let hair = stats(px, w: w, rect: hairBand, include: { person[$0] > 128 }),
              let skin = stats(px, w: w, rect: skinBand, include: { _ in true }) else { return nil }
        // Too similar to skin (e.g. bald or very short hair): nothing to transfer.
        guard distance(hair.mean, skin) > 1.4 else { return nil }

        let hull = SwapGeometry.convexHull(face.points)
        guard let inner = AphroditeSwapEngine.mask(SwapGeometry.scaled(hull, about: SwapGeometry.centroid(hull), by: 0.86), w, h) else { return nil }
        var out = [UInt8](repeating: 0, count: w * h)
        let region = CGRect(x: fb.minX - fw * 1.4, y: 0, width: fw * 3.8, height: fb.maxY + fh * 2.6).intersection(img).integral
        guard !region.isNull else { return nil }
        var count = 0
        for y in Int(region.minY)..<Int(region.maxY) {
            let belowChin = CGFloat(y) > fb.maxY
            for x in Int(region.minX)..<Int(region.maxX) {
                let i = y * w + x
                guard person[i] > 90, inner[i] < 128 else { continue }
                // Below the chin, the centre is neck/chest, not hair.
                if belowChin && abs(CGFloat(x) - fb.midX) < fw * 0.33 { continue }
                let l = ColorTransfer.srgbToLab(px[i * 4], px[i * 4 + 1], px[i * 4 + 2])
                let dh = distance(l, hair)
                guard dh < 2.4, dh < distance(l, skin) * 0.9 else { continue }
                let v = min(1, (2.4 - dh) / 0.9) * Double(person[i]) / 255
                out[i] = UInt8(max(0, min(255, v * 255)))
                count += 1
            }
        }
        return count > Int(fw * fh * 0.08) ? out : nil
    }
}

/// Body reshape for APHRODITE SWAP: a pose-guided smooth warp that moves your silhouette toward the
/// morph's proportions (shoulders, chest, waist, hips, leg length).
enum BodyReshaper {
    struct Warp { var src: [CGPoint]; var dst: [CGPoint]; var cols: Int; var rows: Int }

    /// Piecewise-linear interpolation through (y, value) knots, clamped at both ends.
    static func interpolate(_ y: CGFloat, _ knots: [(CGFloat, CGFloat)]) -> CGFloat {
        guard let first = knots.first, let last = knots.last else { return 1 }
        if y <= first.0 { return first.1 }
        if y >= last.0 { return last.1 }
        for k in 1..<knots.count where y <= knots[k].0 {
            let a = knots[k - 1], b = knots[k]
            let t = (y - a.0) / max(1e-6, b.0 - a.0)
            return a.1 + (b.1 - a.1) * t
        }
        return last.1
    }

    static func smoothstep(_ e0: CGFloat, _ e1: CGFloat, _ x: CGFloat) -> CGFloat {
        let t = max(0, min(1, (x - e0) / (e1 - e0)))
        return t * t * (3 - 2 * t)
    }

    /// Plans the warp. Returns nil and a reason when the pose isn't usable.
    static func plan(cg: CGImage, body: BodySettings, amount: Double) -> (Warp?, String?) {
        let req = VNDetectHumanBodyPoseRequest()
        do { try VNImageRequestHandler(cgImage: cg, orientation: .up, options: [:]).perform([req]) } catch { return (nil, "Body pose detection failed.") }
        guard let obs = req.results?.first, let pts = try? obs.recognizedPoints(.all) else {
            return (nil, "No body found — body reshape needs your shoulders visible.")
        }
        let W = CGFloat(cg.width), H = CGFloat(cg.height)
        func p(_ n: VNHumanBodyPoseObservation.JointName) -> CGPoint? {
            guard let q = pts[n], q.confidence > 0.3 else { return nil }
            return CGPoint(x: q.location.x * W, y: (1 - q.location.y) * H)
        }
        guard let ls = p(.leftShoulder), let rs = p(.rightShoulder) else {
            return (nil, "Body reshape needs both shoulders visible.")
        }
        let k = CGFloat(amount)
        func f(_ v: Double, _ lo: CGFloat, _ hi: CGFloat) -> CGFloat { max(lo, min(hi, 1 + (CGFloat(v) - 1) * k)) }

        let shoulderY = (ls.y + rs.y) / 2, shoulderHalf = abs(ls.x - rs.x) / 2, xcTop = (ls.x + rs.x) / 2
        guard shoulderHalf > 10 else { return (nil, "Body is too small in the photo to reshape.") }
        let lh = p(.leftHip), rh = p(.rightHip)
        let hasHips = lh != nil && rh != nil
        let hipY = hasHips ? (lh!.y + rh!.y) / 2 : shoulderY + shoulderHalf * 2.6
        let hipHalf = hasHips ? max(abs(lh!.x - rh!.x) / 2, shoulderHalf * 0.6) : shoulderHalf * 0.85
        let xcHip = hasHips ? (lh!.x + rh!.x) / 2 : xcTop
        let torso = max(20, hipY - shoulderY)
        let kneeY = [p(.leftKnee), p(.rightKnee)].compactMap { $0?.y }.max() ?? (hipY + torso)
        let ankles = [p(.leftAnkle), p(.rightAnkle)].compactMap { $0 }

        // Horizontal scale by height on the body.
        var knots: [(CGFloat, CGFloat)] = [
            (shoulderY - torso * 0.28, 1),
            (shoulderY, f(body.shoulderWidth, 0.8, 1.25)),
            (shoulderY + torso * 0.3, f(body.chest, 0.8, 1.25)),
            (shoulderY + torso * 0.68, f(body.waist, 0.78, 1.25))
        ]
        if hasHips {
            knots.append((hipY, f(body.hips, 0.8, 1.3)))
            knots.append((kneeY, (1 + f(body.hips, 0.8, 1.3)) / 2))
            knots.append((kneeY + torso * 0.4, 1))
        } else {
            knots.append((shoulderY + torso * 1.1, 1))
        }
        let legScale: CGFloat = (hasHips && !ankles.isEmpty) ? f(body.legLength, 0.94, 1.15) : 1

        let cols = 28, rows = 40
        var src: [CGPoint] = [], dst: [CGPoint] = []
        src.reserveCapacity((cols + 1) * (rows + 1)); dst.reserveCapacity((cols + 1) * (rows + 1))
        var maxShift: CGFloat = 0
        for r in 0...rows {
            for c in 0...cols {
                let x = W * CGFloat(c) / CGFloat(cols), y = H * CGFloat(r) / CGFloat(rows)
                // Leg length: stretch everything below the hips vertically.
                var sy = y
                if legScale != 1 && y > hipY { sy = hipY + (y - hipY) / legScale }
                // Width: scale toward the body centre line, fading out away from the body.
                let t = max(0, min(1, (sy - shoulderY) / torso))
                let xc = xcTop + (xcHip - xcTop) * t
                let half = (shoulderHalf * 1.2) + (hipHalf * 1.35 - shoulderHalf * 1.2) * t
                let s = interpolate(sy, knots)
                let d = abs(x - xc) / max(1, half)
                let wgt = 1 - smoothstep(1.15, 2.3, d)
                let sx = x + wgt * ((xc + (x - xc) / s) - x)
                let q = CGPoint(x: max(0, min(W, sx)), y: max(0, min(H, sy)))
                maxShift = max(maxShift, hypot(q.x - x, q.y - y))
                src.append(q); dst.append(CGPoint(x: x, y: y))
            }
        }
        guard maxShift > 1 else { return (nil, nil) }   // morph proportions match: nothing to do
        return (Warp(src: src, dst: dst, cols: cols, rows: rows), nil)
    }

    /// Applies the warp to an image (or a matte) of the same size.
    static func apply(_ w: Warp, to cg: CGImage) -> CGImage? {
        let size = CGSize(width: cg.width, height: cg.height)
        let fmt = UIGraphicsImageRendererFormat()
        fmt.scale = 1; fmt.opaque = false; fmt.preferredRange = .standard
        let img = UIImage(cgImage: cg)
        let out = UIGraphicsImageRenderer(size: size, format: fmt).image { r in
            let c = r.cgContext
            c.interpolationQuality = .high
            img.draw(at: .zero)
            func idx(_ col: Int, _ row: Int) -> Int { row * (w.cols + 1) + col }
            for row in 0..<w.rows {
                for col in 0..<w.cols {
                    let a = idx(col, row), b = idx(col + 1, row), cc = idx(col, row + 1), d = idx(col + 1, row + 1)
                    for (i, j, k) in [(a, b, d), (a, d, cc)] {
                        let moved = [i, j, k].contains { hypot(w.src[$0].x - w.dst[$0].x, w.src[$0].y - w.dst[$0].y) > 0.3 }
                        guard moved, let t = SwapGeometry.affine(from: (w.src[i], w.src[j], w.src[k]), to: (w.dst[i], w.dst[j], w.dst[k])) else { continue }
                        let tri = SwapGeometry.scaled([w.dst[i], w.dst[j], w.dst[k]], about: SwapGeometry.centroid([w.dst[i], w.dst[j], w.dst[k]]), by: 1.02)
                        c.saveGState()
                        c.beginPath(); c.move(to: tri[0]); c.addLine(to: tri[1]); c.addLine(to: tri[2]); c.closePath()
                        c.clip()
                        c.concatenate(t)
                        img.draw(at: .zero)
                        c.restoreGState()
                    }
                }
            }
        }
        return out.cgImage
    }
}
