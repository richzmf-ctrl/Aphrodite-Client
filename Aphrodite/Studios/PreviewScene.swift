import SceneKit
import SwiftUI
import simd

/// Offline 3D preview used by Hair Studio, Body Studio and Wardrobe: a mannequin
/// whose head can be moved, shaken and touched, running the same Hair-X and
/// Cloth-X engines as the live Mirror.
final class PreviewController: NSObject, ObservableObject, SCNSceneRendererDelegate {
    let view = SCNView()
    private let scene = SCNScene()
    private let headPivot = SCNNode()
    private let headNode = SCNNode()
    private let hairNode = SCNNode()
    private let bodyNode = SCNNode()
    private let garmentNode = SCNNode()
    private let handNode = SCNNode()
    private let hairMaterial = HairMeshBuilder.material()
    private var clothMaterial = SCNMaterial()
    private var sim: HairSimulator?
    private let cloth = ClothSimulator(columns: 9, rows: 12)
    private let lock = NSLock()
    private var profile: MorphProfile?
    private var budget = RenderBudget.forMode(.balanced)
    private var yaw: Float = 0, pitch: Float = 0
    private var shakeTime: Float = -1
    private var nodTime: Float = -1
    private var handPoint: SIMD3<Float>?
    private var lastTime: TimeInterval = 0
    private var garmentKey = ""
    @Published var showGarment = true
    var wind: Float = 0
    var dance = false
    private var danceT: Float = 0

    override init() {
        super.init()
        view.scene = scene
        view.backgroundColor = .clear
        view.antialiasingMode = .multisampling4X
        view.rendersContinuously = true
        view.delegate = self
        view.isPlaying = true
        let cam = SCNNode(); cam.camera = SCNCamera(); cam.camera?.fieldOfView = 32
        cam.simdPosition = SIMD3<Float>(0, 1.55, 1.25)
        cam.simdLook(at: SIMD3<Float>(0, 1.45, 0))
        scene.rootNode.addChildNode(cam)
        view.pointOfView = cam
        let key = SCNNode(); key.light = SCNLight(); key.light?.type = .directional; key.light?.intensity = 900
        key.simdEulerAngles = SIMD3<Float>(-0.6, 0.5, 0); scene.rootNode.addChildNode(key)
        let fill = SCNNode(); fill.light = SCNLight(); fill.light?.type = .ambient; fill.light?.intensity = 380
        fill.light?.color = UIColor(red: 1, green: 0.85, blue: 0.85, alpha: 1); scene.rootNode.addChildNode(fill)

        headPivot.simdPosition = SIMD3<Float>(0, 1.55, 0)
        scene.rootNode.addChildNode(headPivot)
        headPivot.addChildNode(headNode)
        for n in [hairNode, bodyNode, garmentNode, handNode] { scene.rootNode.addChildNode(n) }
        let hand = SCNSphere(radius: 0.045); hand.firstMaterial?.diffuse.contents = UIColor(white: 1, alpha: 0.35)
        handNode.geometry = hand; handNode.isHidden = true
    }

    func set(profile p: MorphProfile, budget b: RenderBudget) {
        lock.lock(); profile = p; budget = b; lock.unlock()
        rebuildBody(p)
        let cfg = HairSimulator.Config(settings: p.hair, budget: b)
        if let sim { sim.reconfigure(cfg) } else { sim = HairSimulator(config: cfg) }
    }

    private func rebuildBody(_ p: MorphProfile) {
        headNode.childNodes.forEach { $0.removeFromParentNode() }
        bodyNode.childNodes.forEach { $0.removeFromParentNode() }
        let skin = SCNMaterial(); skin.lightingModel = .physicallyBased
        skin.diffuse.contents = p.face.skinTone.uiColor; skin.roughness.contents = NSNumber(value: 1 - p.face.skinSmoothness * 0.6)
        // Head (head-space matches ARKit face anchor: origin near the nose bridge).
        let skull = SCNSphere(radius: CGFloat(HairSimulator.skullRadius)); skull.materials = [skin]
        let s = SCNNode(geometry: skull); s.simdPosition = HairSimulator.skullCenter
        s.simdScale = SIMD3<Float>(Float(p.face.faceWidth) * 0.92, 1.12, 1.0)
        headNode.addChildNode(s)
        let jaw = SCNSphere(radius: 0.06); jaw.materials = [skin]
        let j = SCNNode(geometry: jaw); j.simdPosition = SIMD3<Float>(0, -0.05, 0.0)
        j.simdScale = SIMD3<Float>(Float(p.face.jawWidth) * Float(p.face.faceWidth), 1 + Float(p.face.chinLength) * 0.2, 1)
        headNode.addChildNode(j)
        for x in [-0.032, 0.032] {
            let e = FaceRig.makeEye(); e.simdPosition = SIMD3<Float>(Float(x), 0.02, 0.07)
            e.childNode(withName: "iris", recursively: true)?.geometry?.firstMaterial?.diffuse.contents = p.face.eyeColor.uiColor
            headNode.addChildNode(e)
        }
        let lips = SCNCapsule(capRadius: 0.008, height: 0.04); lips.firstMaterial?.diffuse.contents = p.face.lipTint.uiColor
        let l = SCNNode(geometry: lips); l.eulerAngles.z = .pi / 2; l.simdPosition = SIMD3<Float>(0, -0.045, 0.072)
        headNode.addChildNode(l)
        // Body
        let b = p.body
        let h = Float(b.height) / 1.7
        let bodySkin = SCNMaterial(); bodySkin.lightingModel = .physicallyBased
        bodySkin.diffuse.contents = b.skinTone.uiColor; bodySkin.roughness.contents = NSNumber(value: 0.6)
        func capsule(_ r: Float, _ len: Float, _ pos: SIMD3<Float>, _ rotZ: Float = 0) {
            let c = SCNCapsule(capRadius: CGFloat(r), height: CGFloat(len)); c.materials = [bodySkin]
            let n = SCNNode(geometry: c); n.simdPosition = pos; n.eulerAngles.z = rotZ
            bodyNode.addChildNode(n)
        }
        let sw = 0.19 * Float(b.shoulderWidth)
        capsule(0.05, 0.12, SIMD3<Float>(0, 1.43, -0.03))                                   // neck
        let torso = SCNBox(width: CGFloat(sw * 1.9), height: CGFloat(0.5 * h), length: CGFloat(0.2 * Float(b.chest)), chamferRadius: 0.08)
        torso.materials = [bodySkin]
        let t = SCNNode(geometry: torso); t.simdPosition = SIMD3<Float>(0, 1.13, -0.03); bodyNode.addChildNode(t)
        let waist = SCNBox(width: CGFloat(0.3 * Float(b.waist)), height: 0.14, length: 0.18, chamferRadius: 0.06); waist.materials = [bodySkin]
        let w = SCNNode(geometry: waist); w.simdPosition = SIMD3<Float>(0, 0.86, -0.03); bodyNode.addChildNode(w)
        let hips = SCNBox(width: CGFloat(0.34 * Float(b.hips)), height: 0.16, length: 0.2, chamferRadius: 0.07); hips.materials = [bodySkin]
        let hp = SCNNode(geometry: hips); hp.simdPosition = SIMD3<Float>(0, 0.74, -0.03); bodyNode.addChildNode(hp)
        let arm = 0.62 * Float(b.armLength)
        capsule(0.04, arm, SIMD3<Float>(-sw - 0.03, 1.38 - arm / 2, -0.03), 0.08)
        capsule(0.04, arm, SIMD3<Float>(sw + 0.03, 1.38 - arm / 2, -0.03), -0.08)
        let leg = 0.78 * Float(b.legLength)
        capsule(0.06, leg, SIMD3<Float>(-0.09 * Float(b.hips), 0.68 - leg / 2, -0.03))
        capsule(0.06, leg, SIMD3<Float>(0.09 * Float(b.hips), 0.68 - leg / 2, -0.03))
    }

    func addAsset(_ node: SCNNode?) {
        bodyNode.childNode(withName: "asset", recursively: false)?.removeFromParentNode()
        guard let node else { return }
        node.name = "asset"
        let (minV, maxV) = node.boundingBox
        let size = max(maxV.x - minV.x, maxV.y - minV.y, maxV.z - minV.z)
        if size > 0 { node.scale = SCNVector3(0.5 / size, 0.5 / size, 0.5 / size) }
        node.position = SCNVector3(0, 1.1, 0.1)
        bodyNode.addChildNode(node)
    }

    // MARK: Interaction

    func rotate(by dx: Float, _ dy: Float) { yaw = max(-1.2, min(1.2, yaw + dx)); pitch = max(-0.5, min(0.5, pitch + dy)) }
    func shake() { shakeTime = 0 }
    func nod() { nodTime = 0 }
    func reset() { yaw = 0; pitch = 0; sim?.reset(); cloth.reset() }

    /// Touch-X in preview: moves a virtual hand collider through the hair.
    func touch(at p: CGPoint?) {
        guard let p else { lock.lock(); handPoint = nil; lock.unlock(); handNode.isHidden = true; return }
        let headScreen = view.projectPoint(SCNVector3(0, 1.55, 0.05))
        let w = view.unprojectPoint(SCNVector3(Float(p.x), Float(p.y), headScreen.z))
        let pt = SIMD3<Float>(w.x, w.y, w.z)
        lock.lock(); handPoint = pt; lock.unlock()
        handNode.simdPosition = pt; handNode.isHidden = false
    }

    // MARK: Render loop

    func renderer(_ renderer: SCNSceneRenderer, updateAtTime time: TimeInterval) {
        let dt = Float(lastTime == 0 ? 1.0 / 60 : min(0.05, time - lastTime))
        lastTime = time
        lock.lock(); let p = profile; let hand = handPoint; lock.unlock()
        guard let p, let sim else { return }
        var y = yaw, x = pitch, roll: Float = 0
        var offset = SIMD3<Float>.zero
        if shakeTime >= 0 { shakeTime += dt; y += sin(shakeTime * 18) * 0.5 * max(0, 1 - shakeTime / 1.2); if shakeTime > 1.2 { shakeTime = -1 } }
        if nodTime >= 0 { nodTime += dt; x += sin(nodTime * 14) * 0.3 * max(0, 1 - nodTime / 1.0); if nodTime > 1.0 { nodTime = -1 } }
        if dance {
            danceT += dt
            offset = SIMD3<Float>(sin(danceT * 3) * 0.06, abs(sin(danceT * 6)) * 0.03, 0)
            roll = sin(danceT * 3) * 0.15
        }
        headPivot.simdPosition = SIMD3<Float>(0, 1.55, 0) + offset
        headPivot.simdEulerAngles = SIMD3<Float>(x, y, roll)
        bodyNode.simdPosition = offset
        let head = headPivot.simdWorldTransform
        sim.windStrength = wind + Float(p.hair.wind) * 3
        sim.windDirection = SIMD3<Float>(1, 0, 0.4)
        var colliders: [SphereCollider] = []
        let sw = 0.19 * Float(p.body.shoulderWidth)
        if p.hair.shoulderCollision {
            colliders.append(SphereCollider(center: SIMD3<Float>(-sw, 1.34, -0.03) + offset, radius: 0.08))
            colliders.append(SphereCollider(center: SIMD3<Float>(sw, 1.34, -0.03) + offset, radius: 0.08))
            colliders.append(SphereCollider(center: SIMD3<Float>(0, 1.22, -0.03) + offset, radius: 0.13))
        }
        if let hand, p.hair.handInteraction { colliders.append(SphereCollider(center: hand, radius: 0.045, isHand: true)) }
        sim.step(dt: dt, head: head, colliders: colliders)
        hairNode.geometry = HairMeshBuilder.geometry(sim: sim, settings: p.hair, head: head, material: hairMaterial)

        // Garment
        let item = p.wardrobe.items.first { p.wardrobe.equipped.contains($0.id) && ($0.category == .dress || $0.category == .top || $0.category == .outerwear) }
        if showGarment, let item {
            let key = "\(item.id)\(item.color.hex)\(item.pattern)\(item.secondaryColor.hex)\(item.material)"
            if key != garmentKey { garmentKey = key; clothMaterial = ClothMeshBuilder.material(for: item, texture: nil); cloth.stiffness = item.material.stiffness; cloth.reset() }
            let width = sw * 2.3
            let length: Float = item.category == .dress ? 0.75 + Float(item.length) * 0.45 : 0.42 + Float(item.length) * 0.15
            cloth.resize(width: width, height: length)
            cloth.gravity = item.physics ? 1 : 0.2
            let cols = cloth.columns
            let top: (Int) -> SIMD3<Float> = { c in
                let t = Float(c) / Float(cols - 1) * 2 - 1
                return SIMD3<Float>(t * width / 2, 1.38 + 0.02 * (1 - t * t), 0.09) + offset
            }
            var cc = colliders.filter { !$0.isHand }
            cc.append(SphereCollider(center: SIMD3<Float>(0, 1.1, -0.02) + offset, radius: 0.16 * Float(p.body.chest)))
            cc.append(SphereCollider(center: SIMD3<Float>(0, 0.78, -0.02) + offset, radius: 0.17 * Float(p.body.hips)))
            if let hand { cc.append(SphereCollider(center: hand, radius: 0.05, isHand: true)) }
            cloth.step(dt: dt, top: top, down: SIMD3<Float>(0, -1, 0.08), colliders: cc)
            garmentNode.geometry = ClothMeshBuilder.geometry(cloth: cloth, material: clothMaterial)
            garmentNode.isHidden = false
        } else {
            garmentNode.isHidden = true
        }
    }
}

struct PreviewSceneView: View {
    @ObservedObject var controller: PreviewController
    var touchMode = false
    var body: some View {
        PreviewRepresentable(controller: controller)
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { v in
                    if touchMode { controller.touch(at: v.location) }
                    else { controller.rotate(by: Float(v.translation.width - lastDrag.width) * 0.008, Float(v.translation.height - lastDrag.height) * 0.004); lastDrag = v.translation }
                }
                .onEnded { _ in controller.touch(at: nil); lastDrag = .zero })
            .background(RadialGradient(colors: [Theme.burgundy, Theme.ink], center: .center, startRadius: 20, endRadius: 400))
            .clipShape(RoundedRectangle(cornerRadius: 22))
    }
    @State private var lastDrag: CGSize = .zero
}

private struct PreviewRepresentable: UIViewRepresentable {
    let controller: PreviewController
    func makeUIView(context: Context) -> SCNView { controller.view }
    func updateUIView(_ uiView: SCNView, context: Context) {}
}
