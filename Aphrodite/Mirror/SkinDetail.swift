import UIKit
import simd

/// Procedural skin micro-detail for the WAN X face: a tiling pore/fine-line normal map.
/// Real skin breaks specular highlights into tiny pores; a perfectly smooth surface is
/// one of the main reasons a rendered face reads as "CG" or "AI".
enum SkinDetail {
    static let normalMap: UIImage = makeNormalMap(size: 256, seed: 0xA9_4D17)

    /// Tiling height field (pores + fine noise), converted to a tangent-space normal map.
    static func makeNormalMap(size n: Int, seed: UInt64) -> UIImage {
        var rng = SplitMix(seed: seed)
        var h = [Float](repeating: 0, count: n * n)

        // Pores: small soft pits scattered at random (wrapping so the tile repeats seamlessly).
        for _ in 0..<(n * n / 28) {
            let cx = Int(rng.next() % UInt64(n)), cy = Int(rng.next() % UInt64(n))
            let r = 1.2 + rng.nextFloat() * 1.6
            let depth = 0.5 + rng.nextFloat() * 0.5
            let ri = Int(r.rounded(.up)) + 1
            for dy in -ri...ri { for dx in -ri...ri {
                let d = sqrt(Float(dx * dx + dy * dy)) / r
                guard d < 1 else { continue }
                let x = (cx + dx + n) % n, y = (cy + dy + n) % n
                h[y * n + x] -= depth * (1 - d * d)
            } }
        }
        // Fine grain.
        for i in 0..<(n * n) { h[i] += (rng.nextFloat() - 0.5) * 0.25 }

        // Height → normal (central differences with wrap).
        var px = [UInt8](repeating: 255, count: n * n * 4)
        let strength: Float = 1.6
        for y in 0..<n { for x in 0..<n {
            let l = h[y * n + (x - 1 + n) % n], r = h[y * n + (x + 1) % n]
            let u = h[((y - 1 + n) % n) * n + x], d = h[((y + 1) % n) * n + x]
            let v = simd_normalize(SIMD3<Float>((l - r) * strength, (u - d) * strength, 1))
            let o = (y * n + x) * 4
            px[o] = UInt8(max(0, min(255, (v.x * 0.5 + 0.5) * 255)))
            px[o + 1] = UInt8(max(0, min(255, (v.y * 0.5 + 0.5) * 255)))
            px[o + 2] = UInt8(max(0, min(255, (v.z * 0.5 + 0.5) * 255)))
        } }
        let cs = CGColorSpaceCreateDeviceRGB()
        guard let provider = CGDataProvider(data: Data(px) as CFData),
              let cg = CGImage(width: n, height: n, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: n * 4, space: cs,
                               bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                               provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
        else { return UIImage() }
        return UIImage(cgImage: cg)
    }
}
