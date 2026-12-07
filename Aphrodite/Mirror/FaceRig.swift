import ARKit
import SceneKit
import simd
import UIKit

/// WAN X LIVE face rig: a morph face mesh driven by ARKit face tracking.
/// The mesh is rebuilt every frame from ARFaceGeometry (expressions, blinking,
/// lip sync) and deformed by the morph's facial geometry settings.
final class FaceRig {
    let node = SCNNode()
    let meshNode = SCNNode()
    let occluder = SCNNode()
    let leftEye = SCNNode()
    let rightEye = SCNNode()
    let material = SCNMaterial()

    private var element: SCNGeometryElement?
    private var uvSource: SCNGeometrySource?
    private var currentTextureKey = ""

    init() {
        material.lightingModel = .physicallyBased
        material.diffuse.contents = UIColor(red: 0.87, green: 0.68, blue: 0.58, alpha: 1)
        material.roughness.contents = NSNumber(value: 0.55)
        // Pore-level micro detail, tiled across the face UVs.
        material.normal.contents = SkinDetail.normalMap
        material.normal.wrapS = .repeat
        material.normal.wrapT = .repeat
        material.normal.contentsTransform = SCNMatrix4MakeScale(22, 22, 1)
        material.normal.intensity = 0.5
        meshNode.renderingOrder = 1
        node.addChildNode(meshNode)

        // Invisible skull occluder: hides hair strands that pass behind the head.
        let sphere = SCNSphere(radius: CGFloat(HairSimulator.skullRadius - 0.006))
        let occ = SCNMaterial(); occ.colorBufferWriteMask = []
        sphere.materials = [occ]
        occluder.geometry = sphere
        occluder.simdPosition = HairSimulator.skullCenter
        occluder.renderingOrder = -1
        node.addChildNode(occluder)

        for eye in [leftEye, rightEye] {
            eye.addChildNode(FaceRig.makeEye())
            eye.isHidden = true
            node.addChildNode(eye)
        }
    }

    static func makeEye() -> SCNNode {
        let root = SCNNode()
        let sclera = SCNSphere(radius: 0.0118)
        let sm = SCNMaterial(); sm.lightingModel = .physicallyBased
        sm.diffuse.contents = UIColor(white: 0.95, alpha: 1); sm.roughness.contents = NSNumber(value: 0.15)
        sclera.materials = [sm]
        root.addChildNode(SCNNode(geometry: sclera))
        let iris = SCNCylinder(radius: 0.0058, height: 0.0006)
        let im = SCNMaterial(); im.lightingModel = .physicallyBased; im.roughness.contents = NSNumber(value: 0.1)
        iris.materials = [im]
        let irisNode = SCNNode(geometry: iris)
        irisNode.name = "iris"
        irisNode.eulerAngles.x = .pi / 2
        irisNode.simdPosition = SIMD3<Float>(0, 0, 0.0113)
        root.addChildNode(irisNode)
        let pupil = SCNCylinder(radius: 0.0024, height: 0.0008)
        let pm = SCNMaterial(); pm.diffuse.contents = UIColor.black
        pupil.materials = [pm]
        let pupilNode = SCNNode(geometry: pupil)
        pupilNode.eulerAngles.x = .pi / 2
        pupilNode.simdPosition = SIMD3<Float>(0, 0, 0.0117)
        root.addChildNode(pupilNode)
        return root
    }

    func configure(profile: MorphProfile, texture: UIImage?, budget: RenderBudget, geometry: ARFaceGeometry?) {
        let f = profile.face
        material.lightingModel = budget.pbrSkin ? .physicallyBased : .blinn
        // Real skin sits around roughness 0.45–0.7; very low values read as plastic.
        material.roughness.contents = NSNumber(value: 0.72 - f.skinSmoothness * 0.3)
        // Less smoothing keeps more visible pore detail.
        material.normal.intensity = CGFloat(0.25 + (1 - f.skinSmoothness) * 0.6)
        material.transparency = CGFloat(f.faceOpacity)
        // A faint warm emission approximates subsurface scattering; kept low so the
        // face is still shaded by the room's real light instead of glowing.
        material.emission.contents = UIColor(red: 0.9, green: 0.35, blue: 0.3, alpha: 1).withAlphaComponent(CGFloat(f.subsurfaceWarmth * 0.06))
        let key = "\(profile.id)-\(profile.modifiedAt.timeIntervalSince1970)-\(texture != nil)"
        if key != currentTextureKey {
            currentTextureKey = key
            if f.useReferenceTexture, let texture {
                material.diffuse.contents = texture
                let s = Float(f.textureScale)
                var m = SCNMatrix4MakeScale(s, s, 1)
                m = SCNMatrix4Translate(m, Float(f.textureOffsetX) * 0.2, Float(f.textureOffsetY) * 0.2, 0)
                material.diffuse.contentsTransform = m
            } else if let geometry {
                material.diffuse.contents = FaceTextureBuilder.build(geometry: geometry, face: f, browColor: profile.hair.color)
                material.diffuse.contentsTransform = SCNMatrix4Identity
            } else {
                material.diffuse.contents = f.skinTone.uiColor
                currentTextureKey = ""   // retry once geometry is known
            }
        }
        for eye in [leftEye, rightEye] {
            eye.isHidden = !f.morphEyes
            eye.childNodes.first?.childNode(withName: "iris", recursively: true)?.geometry?.firstMaterial?.diffuse.contents = f.eyeColor.uiColor
        }
    }

    /// Rebuilds the morph face mesh from the latest tracked face geometry.
    func update(anchor: ARFaceAnchor, face: FaceSettings) {
        let g = anchor.geometry
        if element == nil {
            element = SCNGeometryElement(indices: g.triangleIndices, primitiveType: .triangles)
            uvSource = SCNGeometrySource(textureCoordinates: g.textureCoordinates.map { CGPoint(x: CGFloat($0.x), y: CGFloat($0.y)) })
        }
        let src = g.vertices
        var v = [SIMD3<Float>](repeating: .zero, count: src.count)
        for i in 0..<src.count { v[i] = FaceRig.deform(src[i], face) }
        let normals = FaceRig.normals(vertices: v, indices: g.triangleIndices)
        guard let element, let uvSource else { return }
        let geo = SCNGeometry(sources: [SCNGeometrySource(vertices: v.map { SCNVector3($0) }),
                                        SCNGeometrySource(normals: normals.map { SCNVector3($0) }), uvSource],
                              elements: [element])
        geo.materials = [material]
        meshNode.geometry = geo
        leftEye.simdTransform = anchor.leftEyeTransform
        rightEye.simdTransform = anchor.rightEyeTransform
    }

    /// Morph facial geometry in face-anchor space (metres). Pure function, unit-tested.
    static func deform(_ p: SIMD3<Float>, _ f: FaceSettings) -> SIMD3<Float> {
        var q = p
        q.x *= Float(f.faceWidth)
        let low = min(1, max(0, (p.y + 0.01) / -0.06))            // 0 above the cheeks → 1 at the jaw
        q.x *= 1 + (Float(f.jawWidth) - 1) * low
        if p.y < -0.04 {
            let w = min(1, (-0.04 - p.y) / 0.04)
            q.y -= Float(f.chinLength) * 0.02 * w
        }
        if p.z > 0.03 && abs(p.x) < 0.025 && p.y > -0.04 && p.y < 0.03 {
            q.z = 0.03 + (p.z - 0.03) * Float(f.noseScale)
        }
        return q
    }

    static func normals(vertices v: [SIMD3<Float>], indices: [Int16]) -> [SIMD3<Float>] {
        var n = [SIMD3<Float>](repeating: .zero, count: v.count)
        var i = 0
        while i + 2 < indices.count {
            let a = Int(indices[i]), b = Int(indices[i + 1]), c = Int(indices[i + 2])
            let fn = simd_cross(v[b] - v[a], v[c] - v[a])
            n[a] += fn; n[b] += fn; n[c] += fn
            i += 3
        }
        return n.map { let l = simd_length($0); return l > 1e-9 ? $0 / l : SIMD3<Float>(0, 0, 1) }
    }
}

/// Paints a morph skin texture in the ARKit face UV layout: skin tone, lips and brows.
enum FaceTextureBuilder {
    static func build(geometry g: ARFaceGeometry, face: FaceSettings, browColor: RGBAColor) -> UIImage {
        let size: CGFloat = 512
        let fmt = UIGraphicsImageRendererFormat(); fmt.scale = 1
        return UIGraphicsImageRenderer(size: CGSize(width: size, height: size), format: fmt).image { ctx in
            let c = ctx.cgContext
            face.skinTone.uiColor.setFill()
            c.fill(CGRect(x: 0, y: 0, width: size, height: size))
            let verts = g.vertices, uvs = g.textureCoordinates
            for i in 0..<min(verts.count, uvs.count) {
                let p = verts[i]
                let uv = CGPoint(x: CGFloat(uvs[i].x) * size, y: CGFloat(uvs[i].y) * size)
                if abs(p.x) < 0.026 && p.y < -0.022 && p.y > -0.056 && p.z > 0.035 {
                    face.lipTint.uiColor.withAlphaComponent(0.55).setFill()
                    c.fillEllipse(in: CGRect(x: uv.x - 6, y: uv.y - 6, width: 12, height: 12))
                } else if p.y > 0.03 && p.y < 0.05 && abs(p.x) > 0.012 && abs(p.x) < 0.058 && p.z > 0.025 {
                    browColor.uiColor.withAlphaComponent(0.35).setFill()
                    c.fillEllipse(in: CGRect(x: uv.x - 4, y: uv.y - 3, width: 8, height: 6))
                } else if abs(p.x) > 0.03 && abs(p.x) < 0.055 && p.y > -0.03 && p.y < 0.0 && p.z > 0.02 {
                    UIColor(red: 0.95, green: 0.5, blue: 0.5, alpha: 0.05).setFill()
                    c.fillEllipse(in: CGRect(x: uv.x - 8, y: uv.y - 8, width: 16, height: 16))
                }
            }
        }
    }
}
