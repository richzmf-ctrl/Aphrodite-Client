import CoreGraphics
import Foundation

/// Pure geometry for APHRODITE SWAP: Delaunay triangulation, affine solving and hulls.
/// Unit-tested; no UIKit dependency.
enum SwapGeometry {
    /// Bowyer–Watson Delaunay triangulation. Returns index triples into `points`.
    static func delaunay(_ points: [CGPoint]) -> [(Int, Int, Int)] {
        guard points.count >= 3 else { return [] }
        let xs = points.map(\.x), ys = points.map(\.y)
        let minX = xs.min()!, maxX = xs.max()!, minY = ys.min()!, maxY = ys.max()!
        let d = max(maxX - minX, maxY - minY) * 20 + 10
        let mx = (minX + maxX) / 2, my = (minY + maxY) / 2
        var pts = points
        pts.append(CGPoint(x: mx - d, y: my - d))
        pts.append(CGPoint(x: mx, y: my + d))
        pts.append(CGPoint(x: mx + d, y: my - d))
        let n = points.count
        var tris: [(Int, Int, Int)] = [(n, n + 1, n + 2)]

        for i in 0..<n {
            let p = pts[i]
            var bad: [Int] = []
            for (t, tri) in tris.enumerated() where inCircumcircle(p, pts[tri.0], pts[tri.1], pts[tri.2]) { bad.append(t) }
            var edges: [(Int, Int)] = []
            for t in bad {
                let tri = tris[t]
                for e in [(tri.0, tri.1), (tri.1, tri.2), (tri.2, tri.0)] {
                    var shared = false
                    for o in bad where o != t {
                        let ot = tris[o]
                        let oe = [(ot.0, ot.1), (ot.1, ot.2), (ot.2, ot.0)]
                        if oe.contains(where: { ($0.0 == e.0 && $0.1 == e.1) || ($0.0 == e.1 && $0.1 == e.0) }) { shared = true; break }
                    }
                    if !shared { edges.append(e) }
                }
            }
            for t in bad.sorted(by: >) { tris.remove(at: t) }
            for e in edges { tris.append((e.0, e.1, i)) }
        }
        return tris.filter { $0.0 < n && $0.1 < n && $0.2 < n }
    }

    static func inCircumcircle(_ p: CGPoint, _ a: CGPoint, _ b: CGPoint, _ c: CGPoint) -> Bool {
        let d = 2 * (a.x * (b.y - c.y) + b.x * (c.y - a.y) + c.x * (a.y - b.y))
        guard abs(d) > 1e-9 else { return false }
        let a2 = a.x * a.x + a.y * a.y, b2 = b.x * b.x + b.y * b.y, c2 = c.x * c.x + c.y * c.y
        let ux = (a2 * (b.y - c.y) + b2 * (c.y - a.y) + c2 * (a.y - b.y)) / d
        let uy = (a2 * (c.x - b.x) + b2 * (a.x - c.x) + c2 * (b.x - a.x)) / d
        let r2 = (a.x - ux) * (a.x - ux) + (a.y - uy) * (a.y - uy)
        return (p.x - ux) * (p.x - ux) + (p.y - uy) * (p.y - uy) < r2
    }

    /// The affine transform mapping triangle `s` onto triangle `d` (UIKit/CG convention).
    static func affine(from s: (CGPoint, CGPoint, CGPoint), to d: (CGPoint, CGPoint, CGPoint)) -> CGAffineTransform? {
        let m11 = s.1.x - s.0.x, m12 = s.2.x - s.0.x
        let m21 = s.1.y - s.0.y, m22 = s.2.y - s.0.y
        let det = m11 * m22 - m12 * m21
        guard abs(det) > 1e-9 else { return nil }
        let i11 = m22 / det, i12 = -m12 / det, i21 = -m21 / det, i22 = m11 / det
        let n11 = d.1.x - d.0.x, n12 = d.2.x - d.0.x
        let n21 = d.1.y - d.0.y, n22 = d.2.y - d.0.y
        let a11 = n11 * i11 + n12 * i21, a12 = n11 * i12 + n12 * i22
        let a21 = n21 * i11 + n22 * i21, a22 = n21 * i12 + n22 * i22
        let tx = d.0.x - (a11 * s.0.x + a12 * s.0.y)
        let ty = d.0.y - (a21 * s.0.x + a22 * s.0.y)
        return CGAffineTransform(a: a11, b: a21, c: a12, d: a22, tx: tx, ty: ty)
    }

    /// Andrew's monotone-chain convex hull (counter-clockwise).
    static func convexHull(_ points: [CGPoint]) -> [CGPoint] {
        let p = points.sorted { $0.x == $1.x ? $0.y < $1.y : $0.x < $1.x }
        guard p.count > 2 else { return p }
        func cross(_ o: CGPoint, _ a: CGPoint, _ b: CGPoint) -> CGFloat { (a.x - o.x) * (b.y - o.y) - (a.y - o.y) * (b.x - o.x) }
        var lower: [CGPoint] = [], upper: [CGPoint] = []
        for q in p { while lower.count >= 2 && cross(lower[lower.count - 2], lower[lower.count - 1], q) <= 0 { lower.removeLast() }; lower.append(q) }
        for q in p.reversed() { while upper.count >= 2 && cross(upper[upper.count - 2], upper[upper.count - 1], q) <= 0 { upper.removeLast() }; upper.append(q) }
        return Array(lower.dropLast() + upper.dropLast())
    }

    static func centroid(_ p: [CGPoint]) -> CGPoint {
        guard !p.isEmpty else { return .zero }
        return CGPoint(x: p.map(\.x).reduce(0, +) / CGFloat(p.count), y: p.map(\.y).reduce(0, +) / CGFloat(p.count))
    }

    static func scaled(_ p: [CGPoint], about c: CGPoint, by f: CGFloat) -> [CGPoint] {
        p.map { CGPoint(x: c.x + ($0.x - c.x) * f, y: c.y + ($0.y - c.y) * f) }
    }

    static func bounds(_ p: [CGPoint]) -> CGRect {
        guard let f = p.first else { return .null }
        var r = CGRect(origin: f, size: .zero)
        for q in p { r = r.union(CGRect(origin: q, size: .zero)) }
        return r
    }

    /// Indices of points that are at least `eps` apart (keeps the first of near-duplicates).
    static func uniqueIndices(_ p: [CGPoint], eps: CGFloat = 0.75) -> [Int] {
        var keep: [Int] = []
        for i in p.indices where !keep.contains(where: { hypot(p[$0].x - p[i].x, p[$0].y - p[i].y) < eps }) { keep.append(i) }
        return keep
    }
}

/// Reinhard colour transfer in CIE L*a*b* on RGBA8 buffers.
enum ColorTransfer {
    struct Stats: Equatable { var mean: (Double, Double, Double); var std: (Double, Double, Double)
        static func == (a: Stats, b: Stats) -> Bool { a.mean == b.mean && a.std == b.std } }

    static func srgbToLab(_ r: UInt8, _ g: UInt8, _ b: UInt8) -> (Double, Double, Double) {
        func lin(_ c: UInt8) -> Double { let v = Double(c) / 255; return v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
        let R = lin(r), G = lin(g), B = lin(b)
        let x = (0.4124 * R + 0.3576 * G + 0.1805 * B) / 0.95047
        let y = 0.2126 * R + 0.7152 * G + 0.0722 * B
        let z = (0.0193 * R + 0.1192 * G + 0.9505 * B) / 1.08883
        func f(_ t: Double) -> Double { t > 0.008856 ? cbrt(t) : 7.787 * t + 16.0 / 116 }
        let fx = f(x), fy = f(y), fz = f(z)
        return (116 * fy - 16, 500 * (fx - fy), 200 * (fy - fz))
    }

    static func labToSrgb(_ L: Double, _ a: Double, _ b: Double) -> (UInt8, UInt8, UInt8) {
        let fy = (L + 16) / 116, fx = fy + a / 500, fz = fy - b / 200
        func finv(_ t: Double) -> Double { let t3 = t * t * t; return t3 > 0.008856 ? t3 : (t - 16.0 / 116) / 7.787 }
        let x = finv(fx) * 0.95047, y = finv(fy), z = finv(fz) * 1.08883
        let R = 3.2406 * x - 1.5372 * y - 0.4986 * z
        let G = -0.9689 * x + 1.8758 * y + 0.0415 * z
        let B = 0.0557 * x - 0.2040 * y + 1.0570 * z
        func enc(_ v: Double) -> UInt8 {
            let c = max(0, min(1, v))
            let s = c <= 0.0031308 ? 12.92 * c : 1.055 * pow(c, 1 / 2.4) - 0.055
            return UInt8(max(0, min(255, (s * 255).rounded())))
        }
        return (enc(R), enc(G), enc(B))
    }

    /// Statistics of pixels where `include(i)` is true. Pixel `i` is at byte offset i*4.
    static func stats(_ px: UnsafePointer<UInt8>, count: Int, include: (Int) -> Bool) -> Stats? {
        var n = 0.0, s = (0.0, 0.0, 0.0), s2 = (0.0, 0.0, 0.0)
        var i = 0
        while i < count {
            if include(i) {
                let o = i * 4
                let l = srgbToLab(px[o], px[o + 1], px[o + 2])
                s.0 += l.0; s.1 += l.1; s.2 += l.2
                s2.0 += l.0 * l.0; s2.1 += l.1 * l.1; s2.2 += l.2 * l.2
                n += 1
            }
            i += 2 // subsample for speed
        }
        guard n > 20 else { return nil }
        let m = (s.0 / n, s.1 / n, s.2 / n)
        func sd(_ q: Double, _ mm: Double) -> Double { max(1e-3, sqrt(max(0, q / n - mm * mm))) }
        return Stats(mean: m, std: (sd(s2.0, m.0), sd(s2.1, m.1), sd(s2.2, m.2)))
    }

    /// Maps pixel colour from `from` statistics to `to` statistics, mixed by `strength`.
    static func transfer(_ r: UInt8, _ g: UInt8, _ b: UInt8, from: Stats, to: Stats, strength: Double) -> (UInt8, UInt8, UInt8) {
        let l = srgbToLab(r, g, b)
        let L = (l.0 - from.mean.0) / from.std.0 * to.std.0 + to.mean.0
        let A = (l.1 - from.mean.1) / from.std.1 * to.std.1 + to.mean.1
        let B = (l.2 - from.mean.2) / from.std.2 * to.std.2 + to.mean.2
        return labToSrgb(l.0 + (L - l.0) * strength, l.1 + (A - l.1) * strength, l.2 + (B - l.2) * strength)
    }
}
