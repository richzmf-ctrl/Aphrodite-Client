import SceneKit
import simd
import UIKit

/// Converts simulated guide strands into renderable hair cards (ribbons).
/// Wavy/curly textures are added at render time on top of the physical strands.
enum HairMeshBuilder {
    static func material() -> SCNMaterial {
        let m = SCNMaterial()
        m.lightingModel = .blinn
        m.diffuse.contents = UIColor.white
        m.specular.contents = UIColor(white: 0.35, alpha: 1)
        m.shininess = 0.35
        m.isDoubleSided = true
        return m
    }

    static func geometry(sim: HairSimulator, settings: HairSettings, head: simd_float4x4, material: SCNMaterial) -> SCNGeometry {
        let sub = 3
        let skull = head.transformPoint(HairSimulator.skullCenter)
        let baseWidth = Float(0.006 + 0.012 * settings.strandWidth) * Float(1.2 - 0.4 * settings.density)
        let amp: Float, freq: Float
        switch settings.texture {
        case .straight: amp = 0; freq = 0
        case .wavy: amp = 0.008; freq = 2 * .pi / 0.085
        case .curly: amp = 0.011; freq = 2 * .pi / 0.035
        }
        let base = settings.color, hi = settings.highlightColor
        var verts: [SCNVector3] = []
        var norms: [SCNVector3] = []
        var colors: [SIMD4<Float>] = []
        var indices: [UInt32] = []
        let estimate = sim.positions.count * (sim.config.particlesPerStrand * sub) * 2
        verts.reserveCapacity(estimate); norms.reserveCapacity(estimate); colors.reserveCapacity(estimate)

        for (s, pts) in sim.positions.enumerated() {
            let n = pts.count
            guard n >= 2 else { continue }
            let rnd = sim.strands[s].random
            // Smooth Catmull-Rom subdivision of the guide strand.
            var curve: [SIMD3<Float>] = []
            for i in 0..<(n - 1) {
                let p0 = pts[max(0, i - 1)], p1 = pts[i], p2 = pts[i + 1], p3 = pts[min(n - 1, i + 2)]
                for k in 0..<sub {
                    let t = Float(k) / Float(sub)
                    curve.append(catmull(p0, p1, p2, p3, t))
                }
            }
            curve.append(pts[n - 1])
            let m = curve.count
            let strandColor = rnd < Float(settings.highlightAmount) ? base.mixed(with: hi, 0.75) : base.mixed(with: hi, Double(rnd) * 0.15)
            let startIndex = UInt32(verts.count)
            var arc: Float = 0
            for j in 0..<m {
                let p = curve[j]
                let tan = simd_normalize(curve[min(m - 1, j + 1)] - curve[max(0, j - 1)] + SIMD3<Float>(0, 1e-5, 0))
                if j > 0 { arc += simd_distance(curve[j], curve[j - 1]) }
                var nrm = simd_normalize(p - skull + SIMD3<Float>(0, 1e-5, 0))
                var side = simd_cross(tan, nrm)
                let sl = simd_length(side)
                side = sl > 1e-5 ? side / sl : SIMD3<Float>(1, 0, 0)
                nrm = simd_normalize(simd_cross(side, tan))
                let u = Float(j) / Float(m - 1)
                var q = p
                if amp > 0 {
                    let ramp = min(1, u * 3)
                    let a = arc * freq + rnd * 6.28
                    if settings.texture == .wavy {
                        q += side * sin(a) * amp * ramp
                    } else {
                        q += (side * cos(a) + nrm * sin(a)) * amp * ramp
                    }
                }
                let w = baseWidth * (1 - 0.75 * u)
                verts.append(SCNVector3(q - side * w * 0.5))
                verts.append(SCNVector3(q + side * w * 0.5))
                norms.append(SCNVector3(nrm)); norms.append(SCNVector3(nrm))
                let shade = Float(0.72 + 0.35 * Double(u))
                let c = SIMD4<Float>(Float(strandColor.r) * shade, Float(strandColor.g) * shade, Float(strandColor.b) * shade, 1)
                colors.append(c); colors.append(c)
                if j < m - 1 {
                    let a = startIndex + UInt32(j * 2)
                    indices.append(contentsOf: [a, a + 1, a + 2, a + 1, a + 3, a + 2])
                }
            }
        }
        let colorData = colors.withUnsafeBufferPointer { Data(buffer: $0) }
        let colorSource = SCNGeometrySource(data: colorData, semantic: .color, vectorCount: colors.count,
                                            usesFloatComponents: true, componentsPerVector: 4, bytesPerComponent: 4,
                                            dataOffset: 0, dataStride: MemoryLayout<SIMD4<Float>>.stride)
        let g = SCNGeometry(sources: [SCNGeometrySource(vertices: verts), SCNGeometrySource(normals: norms), colorSource],
                            elements: [SCNGeometryElement(indices: indices, primitiveType: .triangles)])
        g.materials = [material]
        return g
    }

    static func catmull(_ p0: SIMD3<Float>, _ p1: SIMD3<Float>, _ p2: SIMD3<Float>, _ p3: SIMD3<Float>, _ t: Float) -> SIMD3<Float> {
        let t2 = t * t, t3 = t2 * t
        let a = 2 * p1
        let b = (p2 - p0) * t
        let c = (2 * p0 - 5 * p1 + 4 * p2 - p3) * t2
        let d = (3 * p1 - p0 - 3 * p2 + p3) * t3
        return 0.5 * (a + b + c + d)
    }
}

/// Builds a renderable cloth mesh for the Cloth-X simulator.
enum ClothMeshBuilder {
    static func geometry(cloth: ClothSimulator, material: SCNMaterial) -> SCNGeometry {
        let cols = cloth.columns, rows = cloth.rows
        var verts: [SCNVector3] = [], norms: [SCNVector3] = [], uvs: [CGPoint] = []
        var idx: [UInt16] = []
        for r in 0..<rows {
            for c in 0..<cols {
                let p = cloth.positions[cloth.index(c, r)]
                verts.append(SCNVector3(p))
                let l = cloth.positions[cloth.index(max(0, c - 1), r)], rr = cloth.positions[cloth.index(min(cols - 1, c + 1), r)]
                let u = cloth.positions[cloth.index(c, max(0, r - 1))], d = cloth.positions[cloth.index(c, min(rows - 1, r + 1))]
                var n = simd_cross(rr - l, d - u)
                let len = simd_length(n)
                n = len > 1e-6 ? n / len : SIMD3<Float>(0, 0, 1)
                norms.append(SCNVector3(-n))
                uvs.append(CGPoint(x: Double(c) / Double(cols - 1), y: Double(r) / Double(rows - 1)))
                if r < rows - 1 && c < cols - 1 {
                    let a = UInt16(r * cols + c), b = UInt16(r * cols + c + 1)
                    let e = UInt16((r + 1) * cols + c), f = UInt16((r + 1) * cols + c + 1)
                    idx.append(contentsOf: [a, e, b, b, e, f])
                }
            }
        }
        let g = SCNGeometry(sources: [SCNGeometrySource(vertices: verts), SCNGeometrySource(normals: norms),
                                      SCNGeometrySource(textureCoordinates: uvs)],
                            elements: [SCNGeometryElement(indices: idx, primitiveType: .triangles)])
        g.materials = [material]
        return g
    }

    static func material(for item: WardrobeItem, texture: UIImage?) -> SCNMaterial {
        let m = SCNMaterial()
        m.lightingModel = .physicallyBased
        m.diffuse.contents = texture ?? FabricTexture.image(for: item)
        m.roughness.contents = NSNumber(value: item.material.roughness)
        m.metalness.contents = NSNumber(value: item.material == .satin ? 0.15 : 0.0)
        m.isDoubleSided = true
        return m
    }
}

/// Procedural fabric patterns for wardrobe items.
enum FabricTexture {
    static func image(for item: WardrobeItem, size: CGFloat = 256) -> UIImage {
        let fmt = UIGraphicsImageRendererFormat(); fmt.scale = 1
        return UIGraphicsImageRenderer(size: CGSize(width: size, height: size), format: fmt).image { ctx in
            let c = ctx.cgContext
            let a = item.color.uiColor, b = item.secondaryColor.uiColor
            a.setFill(); c.fill(CGRect(x: 0, y: 0, width: size, height: size))
            switch item.pattern {
            case .solid, .texture: break
            case .stripes:
                b.setFill()
                for i in stride(from: 0, to: size, by: 32) { c.fill(CGRect(x: i, y: 0, width: 10, height: size)) }
            case .checks:
                b.withAlphaComponent(0.6).setFill()
                for i in stride(from: 0, to: size, by: 32) {
                    c.fill(CGRect(x: i, y: 0, width: 12, height: size)); c.fill(CGRect(x: 0, y: i, width: size, height: 12))
                }
            case .dots:
                b.setFill()
                for x in stride(from: 8, to: size, by: 32) { for y in stride(from: 8, to: size, by: 32) {
                    c.fillEllipse(in: CGRect(x: x, y: y, width: 10, height: 10))
                } }
            case .gradient:
                let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: [a.cgColor, b.cgColor] as CFArray, locations: [0, 1])!
                c.drawLinearGradient(g, start: .zero, end: CGPoint(x: 0, y: size), options: [])
            }
            // Subtle weave noise for realism.
            var rng = SplitMix(seed: 42)
            for _ in 0..<600 {
                let x = CGFloat(rng.nextFloat()) * size, y = CGFloat(rng.nextFloat()) * size
                UIColor(white: CGFloat(rng.nextFloat()) > 0.5 ? 1 : 0, alpha: 0.05).setFill()
                c.fill(CGRect(x: x, y: y, width: 2, height: 2))
            }
        }
    }
}
