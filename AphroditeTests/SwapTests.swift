import XCTest
import CoreGraphics
@testable import Aphrodite

final class SwapTests: XCTestCase {
    func testDelaunaySquareGivesTwoTriangles() {
        let pts = [CGPoint(x: 0, y: 0), CGPoint(x: 10, y: 0), CGPoint(x: 10, y: 10), CGPoint(x: 0, y: 10)]
        XCTAssertEqual(SwapGeometry.delaunay(pts).count, 2)
    }

    func testDelaunayRandomPointsEulerCount() {
        // A triangulation of n points in general position has 2n - 2 - h triangles (h = hull vertices).
        var rng = SplitMix(seed: 7)
        let pts = (0..<60).map { _ in CGPoint(x: CGFloat(rng.next() % 10_000) / 10, y: CGFloat(rng.next() % 10_000) / 10) }
        let tris = SwapGeometry.delaunay(pts)
        let h = SwapGeometry.convexHull(pts).count
        XCTAssertEqual(tris.count, 2 * pts.count - 2 - h)
        // Empty-circumcircle property.
        for (a, b, c) in tris {
            for (i, p) in pts.enumerated() where i != a && i != b && i != c {
                XCTAssertFalse(SwapGeometry.inCircumcircle(p, pts[a], pts[b], pts[c]))
            }
        }
    }

    func testAffineMapsTriangleExactly() throws {
        let s = (CGPoint(x: 1, y: 2), CGPoint(x: 7, y: 3), CGPoint(x: 2, y: 9))
        let d = (CGPoint(x: 40, y: 10), CGPoint(x: 55, y: 30), CGPoint(x: 20, y: 44))
        let t = try XCTUnwrap(SwapGeometry.affine(from: s, to: d))
        for (a, b) in [(s.0, d.0), (s.1, d.1), (s.2, d.2)] {
            let m = a.applying(t)
            XCTAssertEqual(m.x, b.x, accuracy: 1e-6); XCTAssertEqual(m.y, b.y, accuracy: 1e-6)
        }
        XCTAssertNil(SwapGeometry.affine(from: (.zero, CGPoint(x: 1, y: 1), CGPoint(x: 2, y: 2)), to: d))
    }

    func testConvexHull() {
        let pts = [CGPoint(x: 0, y: 0), CGPoint(x: 4, y: 0), CGPoint(x: 4, y: 4), CGPoint(x: 0, y: 4), CGPoint(x: 2, y: 2), CGPoint(x: 1, y: 3)]
        let h = SwapGeometry.convexHull(pts)
        XCTAssertEqual(h.count, 4)
        XCTAssertFalse(h.contains(CGPoint(x: 2, y: 2)))
    }

    func testUniqueIndicesDropsDuplicates() {
        let pts = [CGPoint(x: 0, y: 0), CGPoint(x: 0.2, y: 0.1), CGPoint(x: 5, y: 5)]
        XCTAssertEqual(SwapGeometry.uniqueIndices(pts), [0, 2])
    }

    func testLabRoundTrip() {
        for c in [(UInt8(0), UInt8(0), UInt8(0)), (255, 255, 255), (220, 170, 150), (30, 90, 200), (128, 64, 32)] {
            let lab = ColorTransfer.srgbToLab(c.0, c.1, c.2)
            let back = ColorTransfer.labToSrgb(lab.0, lab.1, lab.2)
            XCTAssertLessThanOrEqual(abs(Int(back.0) - Int(c.0)), 1)
            XCTAssertLessThanOrEqual(abs(Int(back.1) - Int(c.1)), 1)
            XCTAssertLessThanOrEqual(abs(Int(back.2) - Int(c.2)), 1)
        }
        XCTAssertEqual(ColorTransfer.srgbToLab(255, 255, 255).0, 100, accuracy: 0.1)
    }

    func testColorTransferMovesMean() {
        // Source: pinkish pixels; target: darker, warmer skin. After full transfer the mean should match.
        var src = [UInt8](), dst = [UInt8]()
        for i in 0..<400 {
            let v = UInt8(i % 20)
            src += [230 &- v, 180 &- v, 190 &- v, 255]
            dst += [150 &- v, 100 &- v, 70 &- v, 255]
        }
        let from = src.withUnsafeBufferPointer { ColorTransfer.stats($0.baseAddress!, count: 400, include: { _ in true }) }!
        let to = dst.withUnsafeBufferPointer { ColorTransfer.stats($0.baseAddress!, count: 400, include: { _ in true }) }!
        var out = src
        for i in 0..<400 {
            let c = ColorTransfer.transfer(src[i * 4], src[i * 4 + 1], src[i * 4 + 2], from: from, to: to, strength: 1)
            out[i * 4] = c.0; out[i * 4 + 1] = c.1; out[i * 4 + 2] = c.2
        }
        let res = out.withUnsafeBufferPointer { ColorTransfer.stats($0.baseAddress!, count: 400, include: { _ in true }) }!
        XCTAssertEqual(res.mean.0, to.mean.0, accuracy: 1.5)
        XCTAssertEqual(res.mean.1, to.mean.1, accuracy: 1.5)
        XCTAssertEqual(res.mean.2, to.mean.2, accuracy: 1.5)
    }

    func testBarycentricBinding() throws {
        let a = CGPoint(x: 0, y: 0), b = CGPoint(x: 10, y: 0), c = CGPoint(x: 0, y: 10)
        let w = try XCTUnwrap(PhotorealFaceSwap.barycentric(CGPoint(x: 2, y: 3), a, b, c))
        XCTAssertEqual(w.x + w.y + w.z, 1, accuracy: 1e-5)
        XCTAssertEqual(Double(w.y) * 10, 2, accuracy: 1e-4)
        XCTAssertEqual(Double(w.z) * 10, 3, accuracy: 1e-4)
        XCTAssertNil(PhotorealFaceSwap.barycentric(CGPoint(x: 8, y: 8), a, b, c))
    }

    func testSimilarityMapsEyes() {
        let t = HairTransfer.similarity(from: (CGPoint(x: 10, y: 20), CGPoint(x: 30, y: 20)),
                                        to: (CGPoint(x: 100, y: 200), CGPoint(x: 100, y: 240)))
        let a = CGPoint(x: 10, y: 20).applying(t), b = CGPoint(x: 30, y: 20).applying(t)
        XCTAssertEqual(a.x, 100, accuracy: 1e-6); XCTAssertEqual(a.y, 200, accuracy: 1e-6)
        XCTAssertEqual(b.x, 100, accuracy: 1e-6); XCTAssertEqual(b.y, 240, accuracy: 1e-6)
    }

    func testBodyInterpolation() {
        let knots: [(CGFloat, CGFloat)] = [(0, 1), (10, 0.8), (20, 1.2)]
        XCTAssertEqual(BodyReshaper.interpolate(-5, knots), 1)
        XCTAssertEqual(BodyReshaper.interpolate(5, knots), 0.9, accuracy: 1e-9)
        XCTAssertEqual(BodyReshaper.interpolate(15, knots), 1.0, accuracy: 1e-9)
        XCTAssertEqual(BodyReshaper.interpolate(50, knots), 1.2)
        XCTAssertEqual(BodyReshaper.smoothstep(0, 1, 0.5), 0.5, accuracy: 1e-9)
    }

    func testPortraitAspect() {
        XCTAssertEqual(AspectPreset.portrait45.ratio, 0.8)
    }
}
