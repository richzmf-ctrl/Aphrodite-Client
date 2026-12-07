import ARKit
import SceneKit
import Vision
import simd
import UIKit

/// Snapshot of what the renderer needs; written on the main thread, read on the render thread.
struct MirrorConfiguration {
    var profile: MorphProfile
    var faceTexture: UIImage?
    var cloneMode: CloneMode
    var budget: RenderBudget
    var garment: WardrobeItem?
    var garmentTexture: UIImage?
    var paused: Bool
    var flipHandX: Bool
    var wind: Float
    /// Photo face: warp the morph's real reference photo onto the tracked face (photographic).
    /// Off: the 3D avatar mask.
    var photoReal: Bool = true
    var referencePhoto: UIImage? = nil
    var photoRealHair: Bool = false
    var keepRealEyes: Bool = true
}

struct MirrorStats: Equatable {
    var fps: Double = 0
    var minFPS: Double = 0
    var faceTracked = false
    var trackingConfidence: Double = 0
    var handCount = 0
    var gesture: HandGesture = .none
    var bodyDetected = false
    var lightIntensity: Double = 0
    var blink: Double = 0
    var jawOpen: Double = 0
    var gazeX: Double = 0
    var gazeY: Double = 0
    var grabbedStrands = 0
    var trackingMessage = "Starting…"
}

/// WAN X MOBILE LIVE: the interactive persistent digital-human renderer.
final class MirrorEngine: NSObject, ObservableObject, ARSCNViewDelegate, ARSessionDelegate {
    enum CameraSide: String { case front, rear }

    @Published private(set) var stats = MirrorStats()
    @Published private(set) var outputHidden = true
    @Published private(set) var isRunning = false
    @Published private(set) var handOverlay: [CGPoint] = []
    @Published var errorMessage: String?
    @Published private(set) var cameraSide: CameraSide = .front

    let sceneView = ARSCNView(frame: .zero)

    // Shared state (lock protected)
    private let lock = NSLock()
    private var config: MirrorConfiguration?
    private var comparing = false
    private var handColliders: [SphereCollider] = []
    private var pinchPoint: SIMD3<Float>?
    private var shoulders: (left: SIMD3<Float>, right: SIMD3<Float>)?
    private var shoulderSeen = Date.distantPast

    // Render-thread state
    private let faceRig = FaceRig()
    private let photoFace = PhotorealFaceSwap()
    private let calibrationQueue = DispatchQueue(label: "aphrodite.photoface", qos: .userInitiated)
    private let hairNode = SCNNode()
    private let garmentNode = SCNNode()
    private let bodyNode = SCNNode()
    private let keyLight = SCNNode()
    private let ambientLight = SCNNode()
    private let hairMaterial = HairMeshBuilder.material()
    private var hairSim: HairSimulator?
    private var cloth = ClothSimulator()
    private var clothMaterialKey = ""
    private var appliedProfileKey = ""
    private var headTransform: simd_float4x4?
    private var lastFaceSeen: TimeInterval = 0
    private var lastFaceGeometry: ARFaceGeometry?
    private var lastUpdate: TimeInterval = 0
    private var frameCount = 0
    private var windowStart: TimeInterval = 0
    private var minFPSWindow = 999.0
    private var benchmarkFrames = 0
    private var benchmarkStart: TimeInterval = 0
    private var benchmarkMin = 999.0

    // Vision
    private let visionQueue = DispatchQueue(label: "aphrodite.vision", qos: .userInitiated)
    private var visionBusy = false
    private var lastVision: TimeInterval = 0

    var onBenchmark: ((BenchmarkStore.Sample) -> Void)?

    override init() {
        super.init()
        sceneView.delegate = self
        sceneView.session.delegate = self
        sceneView.automaticallyUpdatesLighting = false
        sceneView.autoenablesDefaultLighting = false
        sceneView.rendersContinuously = true
        sceneView.scene = SCNScene()
        let kl = SCNLight(); kl.type = .directional; kl.intensity = 900; kl.castsShadow = false
        keyLight.light = kl
        keyLight.simdEulerAngles = SIMD3<Float>(-0.5, 0.3, 0)
        let al = SCNLight(); al.type = .ambient; al.intensity = 350
        ambientLight.light = al
        for n in [keyLight, ambientLight, hairNode, garmentNode, bodyNode] { sceneView.scene.rootNode.addChildNode(n) }
        faceRig.node.addChildNode(photoFace.node)
    }

    /// Re-runs Photo face calibration (look straight at the camera).
    func recalibratePhotoFace() { photoFace.recalibrate() }

    static var faceTrackingSupported: Bool { ARFaceTrackingConfiguration.isSupported }
    static var bodyTrackingSupported: Bool { ARBodyTrackingConfiguration.isSupported }

    // MARK: Control

    func apply(_ c: MirrorConfiguration) {
        lock.lock(); config = c; lock.unlock()
        DispatchQueue.main.async {
            self.sceneView.preferredFramesPerSecond = c.budget.preferredFPS
            self.sceneView.antialiasingMode = c.budget.antialiasing ? .multisampling4X : .none
            // Camera-match realism: give the virtual face the same sensor grain and motion
            // blur as the real camera feed so it doesn't look "pasted on". Off in Lite mode.
            self.sceneView.rendersCameraGrain = c.budget.pbrSkin
            self.sceneView.rendersMotionBlur = c.budget.pbrSkin
        }
    }

    func setComparing(_ on: Bool) { lock.lock(); comparing = on; lock.unlock() }

    func start(_ side: CameraSide) {
        errorMessage = nil
        cameraSide = side
        hairSim?.reset(); cloth.reset()
        switch side {
        case .front:
            guard ARFaceTrackingConfiguration.isSupported else {
                errorMessage = "Face tracking needs a TrueDepth camera (not available on this device or the Simulator)."
                return
            }
            let c = ARFaceTrackingConfiguration()
            c.isLightEstimationEnabled = true
            c.maximumNumberOfTrackedFaces = 1
            sceneView.session.run(c, options: [.resetTracking, .removeExistingAnchors])
        case .rear:
            guard ARBodyTrackingConfiguration.isSupported else {
                errorMessage = "Full-body tracking is not supported on this device."
                return
            }
            let c = ARBodyTrackingConfiguration()
            c.isLightEstimationEnabled = true
            sceneView.session.run(c, options: [.resetTracking, .removeExistingAnchors])
        }
        isRunning = true
        benchmarkStart = 0; benchmarkFrames = 0; benchmarkMin = 999
    }

    /// Emergency stop: halts the camera immediately and shows the neutral placeholder.
    func stop() {
        sceneView.session.pause()
        isRunning = false
        outputHidden = true
        stats.trackingMessage = "Stopped"
        finishBenchmark()
    }

    func snapshot() -> UIImage? {
        guard isRunning, !outputHidden else { return nil }
        return sceneView.snapshot()
    }

    private func finishBenchmark() {
        guard benchmarkStart > 0, let cfg = currentConfig() else { return }
        let secs = CACurrentMediaTime() - benchmarkStart
        guard secs > 0 else { return }
        let sample = BenchmarkStore.Sample(date: Date(), device: DeviceMonitor.name(for: DeviceMonitor.currentIdentifier()), mode: cfg.budget == RenderBudget.forMode(.lite) ? "LITE" : "Live \(cfg.budget.preferredFPS)fps target",
                                           averageFPS: Double(benchmarkFrames) / secs, minFPS: benchmarkMin == 999 ? 0 : benchmarkMin,
                                           seconds: secs, thermalAtEnd: "\(ProcessInfo.processInfo.thermalState.rawValue)")
        onBenchmark?(sample)
        benchmarkStart = 0
    }

    private func currentConfig() -> MirrorConfiguration? { lock.lock(); defer { lock.unlock() }; return config }

    // MARK: ARSCNViewDelegate

    func renderer(_ renderer: SCNSceneRenderer, nodeFor anchor: ARAnchor) -> SCNNode? {
        if anchor is ARFaceAnchor { return faceRig.node }
        if anchor is ARBodyAnchor {
            let n = SCNNode()
            return n
        }
        return nil
    }

    func renderer(_ renderer: SCNSceneRenderer, didUpdate node: SCNNode, for anchor: ARAnchor) {
        guard let cfg = currentConfig() else { return }
        if let face = anchor as? ARFaceAnchor {
            lastFaceGeometry = face.geometry
            if face.isTracked {
                lastFaceSeen = CACurrentMediaTime()
                headTransform = face.transform
            }
            if cfg.cloneMode.replacesAppearance {
                if cfg.photoReal { photoFace.update(anchor: face) } else { faceRig.update(anchor: face, face: cfg.profile.face) }
            }
            let bs = face.blendShapes
            let blink = ((bs[.eyeBlinkLeft]?.doubleValue ?? 0) + (bs[.eyeBlinkRight]?.doubleValue ?? 0)) / 2
            let jaw = bs[.jawOpen]?.doubleValue ?? 0
            let gx = Double(face.lookAtPoint.x), gy = Double(face.lookAtPoint.y)
            DispatchQueue.main.async {
                self.stats.blink = blink; self.stats.jawOpen = jaw; self.stats.gazeX = gx; self.stats.gazeY = gy
            }
        } else if let body = anchor as? ARBodyAnchor {
            updateBody(node: node, anchor: body, cfg: cfg)
        }
    }

    func renderer(_ renderer: SCNSceneRenderer, updateAtTime time: TimeInterval) {
        let dt = lastUpdate == 0 ? 1.0 / 60 : time - lastUpdate
        lastUpdate = time
        measure(time: time)
        guard let cfg = currentConfig() else { return }
        lock.lock()
        let compare = comparing
        let hands = handColliders
        let pinch = pinchPoint
        let sh = Date().timeIntervalSince(shoulderSeen) < 0.5 ? shoulders : nil
        lock.unlock()

        let morph = cfg.cloneMode.replacesAppearance && !compare && !cfg.paused
        let now = CACurrentMediaTime()
        let tracked = cameraSide == .rear ? true : (now - lastFaceSeen) < 0.25

        // Profile / budget changes
        let key = "\(cfg.profile.id)-\(cfg.profile.modifiedAt.timeIntervalSince1970)-\(cfg.budget.hairStrands)-\(cfg.cloneMode.rawValue)"
        if key != appliedProfileKey || (lastFaceGeometry != nil && appliedProfileKey.hasSuffix("-nogeo")) {
            faceRig.configure(profile: cfg.profile, texture: cfg.faceTexture, budget: cfg.budget, geometry: lastFaceGeometry)
            let hc = HairSimulator.Config(settings: cfg.profile.hair, budget: cfg.budget)
            if let sim = hairSim { sim.reconfigure(hc) } else { hairSim = HairSimulator(config: hc) }
            appliedProfileKey = key + (lastFaceGeometry == nil ? "-nogeo" : "")
        }

        if cfg.photoReal {
            photoFace.setReference(cfg.referencePhoto, key: "\(cfg.profile.id)-\(cfg.profile.modifiedAt.timeIntervalSince1970)",
                                   keepRealEyes: cfg.keepRealEyes, queue: calibrationQueue)
        }
        let photoReady = cfg.photoReal && photoFace.isReady
        let showHair = morph && (!cfg.photoReal || cfg.photoRealHair)
        faceRig.meshNode.isHidden = !morph || cfg.photoReal
        faceRig.occluder.isHidden = !showHair
        photoFace.node.isHidden = !(morph && photoReady)
        hairNode.isHidden = !showHair || cameraSide == .rear
        let placeholder = cfg.cloneMode.replacesAppearance && (!tracked || cfg.paused)
        if placeholder != outputHiddenRenderCopy {
            outputHiddenRenderCopy = placeholder
            DispatchQueue.main.async { self.outputHidden = placeholder }
        }

        // Hair-X
        if morph, cameraSide == .front, let head = headTransform, let sim = hairSim, tracked {
            sim.windStrength = cfg.wind + Float(cfg.profile.hair.wind) * 3
            var colliders: [SphereCollider] = []
            if cfg.profile.hair.shoulderCollision {
                let (l, r) = sh ?? MirrorEngine.estimatedShoulders(head: head)
                colliders.append(SphereCollider(center: l + SIMD3<Float>(0, -0.02, 0), radius: 0.075))
                colliders.append(SphereCollider(center: r + SIMD3<Float>(0, -0.02, 0), radius: 0.075))
                colliders.append(SphereCollider(center: (l + r) / 2 + SIMD3<Float>(0, -0.05, -0.04), radius: 0.1))
            }
            if cfg.profile.hair.handInteraction { colliders += hands }
            sim.step(dt: Float(dt), head: head, colliders: colliders,
                     grabPoint: cfg.profile.hair.handInteraction ? pinch : nil)
            hairNode.geometry = HairMeshBuilder.geometry(sim: sim, settings: cfg.profile.hair, head: head, material: hairMaterial)
            let grabbed = sim.grabbedCount
            if grabbed != stats.grabbedStrands { DispatchQueue.main.async { self.stats.grabbedStrands = grabbed } }
        }

        // Cloth-X garment on tracked shoulders (front camera, experimental)
        if morph, cameraSide == .front, cfg.budget.clothEnabled, let item = cfg.garment, let s = sh {
            garmentNode.isHidden = false
            stepGarment(item: item, texture: cfg.garmentTexture, left: s.left, right: s.right, body: cfg.profile.body,
                        colliders: hands, dt: Float(dt))
        } else if cameraSide == .front {
            garmentNode.isHidden = true
        }

        // Environmental lighting estimation
        if let est = sceneView.session.currentFrame?.lightEstimate {
            ambientLight.light?.intensity = est.ambientIntensity * 0.4
            ambientLight.light?.temperature = est.ambientColorTemperature
            keyLight.light?.intensity = est.ambientIntensity * 0.9
            keyLight.light?.temperature = est.ambientColorTemperature
            if let dir = est as? ARDirectionalLightEstimate {
                keyLight.simdLook(at: dir.primaryLightDirection)
                keyLight.light?.intensity = dir.primaryLightIntensity
            }
            photoFace.setLight(ambientIntensity: est.ambientIntensity, opacity: CGFloat(cfg.profile.face.faceOpacity))
            let intensity = Double(est.ambientIntensity)
            if abs(intensity - stats.lightIntensity) > 50 { DispatchQueue.main.async { self.stats.lightIntensity = intensity } }
        }

        let msg: String
        let conf: Double
        if cameraSide == .front {
            if tracked && morph && cfg.photoReal && !photoReady {
                msg = "Photo face: " + photoFace.status
            } else {
                msg = tracked ? "Face tracked" : "Face not visible — output paused"
            }
            conf = tracked ? 1 : 0
        } else {
            msg = stats.bodyDetected ? "Body tracked (experimental)" : "Point the rear camera at a full body"
            conf = stats.bodyDetected ? 0.7 : 0
        }
        if msg != stats.trackingMessage || tracked != stats.faceTracked {
            DispatchQueue.main.async {
                self.stats.trackingMessage = msg; self.stats.faceTracked = tracked; self.stats.trackingConfidence = conf
            }
        }
    }

    private var outputHiddenRenderCopy = true

    private func measure(time: TimeInterval) {
        frameCount += 1
        benchmarkFrames += 1
        if benchmarkStart == 0 { benchmarkStart = CACurrentMediaTime(); benchmarkFrames = 0 }
        if windowStart == 0 { windowStart = time }
        let elapsed = time - windowStart
        if elapsed >= 0.5 {
            let fps = Double(frameCount) / elapsed
            minFPSWindow = min(minFPSWindow, fps)
            if CACurrentMediaTime() - benchmarkStart > 2 { benchmarkMin = min(benchmarkMin, fps) }
            let minV = minFPSWindow
            frameCount = 0; windowStart = time
            DispatchQueue.main.async { self.stats.fps = fps; self.stats.minFPS = minV }
        }
    }

    static func estimatedShoulders(head: simd_float4x4) -> (SIMD3<Float>, SIMD3<Float>) {
        let p = head.translation
        var fwd = head.transformVector(SIMD3<Float>(0, 0, 1)); fwd.y = 0
        fwd = simd_length(fwd) > 1e-4 ? simd_normalize(fwd) : SIMD3<Float>(0, 0, 1)
        let right = simd_normalize(simd_cross(SIMD3<Float>(0, 1, 0), fwd))
        let base = p + SIMD3<Float>(0, -0.23, 0) - fwd * 0.05
        return (base - right * 0.17, base + right * 0.17)
    }

    private func stepGarment(item: WardrobeItem, texture: UIImage?, left: SIMD3<Float>, right: SIMD3<Float>,
                             body: BodySettings, colliders: [SphereCollider], dt: Float) {
        let key = "\(item.id)-\(item.color.hex)-\(item.pattern.rawValue)-\(texture != nil)"
        if key != clothMaterialKey {
            clothMaterialKey = key
            garmentNode.geometry = nil
            clothMaterial = ClothMeshBuilder.material(for: item, texture: texture)
            cloth.stiffness = item.material.stiffness
            cloth.reset()
        }
        let center = (left + right) / 2
        let half = (right - left) / 2 * Float(body.shoulderWidth) * 1.15
        let width = simd_length(half) * 2
        let length: Float = item.category == .dress ? 0.55 + Float(item.length) * 0.5 : 0.35 + Float(item.length) * 0.2
        cloth.resize(width: width, height: length)
        cloth.gravity = item.physics ? 1 : 0.2
        let cols = cloth.columns
        let topFn: (Int) -> SIMD3<Float> = { c in
            let t = Float(c) / Float(cols - 1) * 2 - 1
            return center + half * t + SIMD3<Float>(0, 0.02 * (1 - t * t), 0.03)
        }
        cloth.step(dt: dt, top: topFn, down: SIMD3<Float>(0, -1, 0.05), colliders: colliders)
        garmentNode.geometry = ClothMeshBuilder.geometry(cloth: cloth, material: clothMaterial)
    }
    private var clothMaterial = SCNMaterial()

    // MARK: Body tracking (rear camera, experimental)

    private static let boneNames: [(String, String)] = [
        ("spine_7_joint", "hips_joint"), ("left_shoulder_1_joint", "left_forearm_joint"), ("left_forearm_joint", "left_hand_joint"),
        ("right_shoulder_1_joint", "right_forearm_joint"), ("right_forearm_joint", "right_hand_joint"),
        ("left_upLeg_joint", "left_leg_joint"), ("left_leg_joint", "left_foot_joint"),
        ("right_upLeg_joint", "right_leg_joint"), ("right_leg_joint", "right_foot_joint"),
        ("neck_1_joint", "head_joint"), ("left_shoulder_1_joint", "right_shoulder_1_joint"), ("left_upLeg_joint", "right_upLeg_joint")
    ]

    private func updateBody(node: SCNNode, anchor: ARBodyAnchor, cfg: MirrorConfiguration) {
        let skeleton = anchor.skeleton
        let def = skeleton.definition
        func world(_ name: String) -> SIMD3<Float>? {
            guard let i = def.jointNames.firstIndex(of: name) else { return nil }
            return (anchor.transform * skeleton.jointModelTransforms[i]).translation
        }
        let morph = cfg.cloneMode.replacesAppearance && !cfg.paused
        bodyNode.isHidden = !morph
        bodyNode.childNodes.forEach { $0.removeFromParentNode() }
        let skin = SCNMaterial(); skin.lightingModel = .physicallyBased
        skin.diffuse.contents = cfg.profile.body.skinTone.uiColor; skin.roughness.contents = NSNumber(value: 0.6)
        let girth: Float = cfg.profile.body.presentation == .masculine ? 0.055 : 0.045
        for (a, b) in MirrorEngine.boneNames {
            guard let pa = world(a), let pb = world(b) else { continue }
            let len = simd_distance(pa, pb)
            let cap = SCNCapsule(capRadius: CGFloat(girth * Float(cfg.profile.body.chest)), height: CGFloat(len + girth * 2))
            cap.materials = [skin]
            let n = SCNNode(geometry: cap)
            n.simdPosition = (pa + pb) / 2
            n.simdLook(at: pb, up: SIMD3<Float>(0, 1, 0), localFront: SIMD3<Float>(0, 1, 0))
            bodyNode.addChildNode(n)
        }
        if let ls = world("left_shoulder_1_joint"), let rs = world("right_shoulder_1_joint") {
            lock.lock(); shoulders = (ls, rs); shoulderSeen = Date(); lock.unlock()
            if let item = cfg.garment, cfg.budget.clothEnabled {
                garmentNode.isHidden = !morph
                stepGarment(item: item, texture: cfg.garmentTexture, left: ls, right: rs, body: cfg.profile.body, colliders: [], dt: 1.0 / 60)
            }
        }
        if !stats.bodyDetected { DispatchQueue.main.async { self.stats.bodyDetected = true } }
    }

    // MARK: ARSessionDelegate — Vision hands & upper body (TOUCH-X)

    func session(_ session: ARSession, didUpdate frame: ARFrame) {
        if let c = currentConfig(), c.photoReal, c.cloneMode.replacesAppearance, cameraSide == .front {
            photoFace.calibrateIfNeeded(frame: frame, queue: calibrationQueue)
        }
        guard let cfg = currentConfig(), cfg.budget.handTrackingHz > 0, cameraSide == .front else { return }
        let now = frame.timestamp
        guard !visionBusy, now - lastVision >= 1.0 / cfg.budget.handTrackingHz else { return }
        lastVision = now
        visionBusy = true
        let buffer = frame.capturedImage
        let size = sceneView.bounds.size
        let display = frame.displayTransform(for: .portrait, viewportSize: size)
        let flip = cfg.flipHandX
        visionQueue.async { [weak self] in
            let hands = VNDetectHumanHandPoseRequest(); hands.maximumHandCount = 2
            let body = VNDetectHumanBodyPoseRequest()
            let handler = VNImageRequestHandler(cvPixelBuffer: buffer, orientation: .leftMirrored, options: [:])
            try? handler.perform([hands, body])
            let handObs = hands.results ?? []
            let bodyObs = body.results?.first
            DispatchQueue.main.async {
                self?.consumeVision(hands: handObs, body: bodyObs, display: display, size: size, flip: flip)
                self?.visionBusy = false
            }
        }
    }

    /// Oriented (.leftMirrored) Vision coordinates → raw captured-image coordinates → view points.
    static func viewPoint(_ p: CGPoint, display: CGAffineTransform, size: CGSize, flip: Bool) -> CGPoint {
        let u = p.x, v = 1 - p.y                       // oriented, top-left origin
        let raw = CGPoint(x: v, y: u)                   // leftMirrored inverse
        let n = raw.applying(display)
        let x = flip ? 1 - n.x : n.x
        return CGPoint(x: x * size.width, y: n.y * size.height)
    }

    private func consumeVision(hands: [VNHumanHandPoseObservation], body: VNHumanBodyPoseObservation?,
                               display: CGAffineTransform, size: CGSize, flip: Bool) {
        guard let head = headTransform else { return }
        let headScreen = sceneView.projectPoint(SCNVector3(head.translation))
        func unproject(_ pt: CGPoint, depthBias: Float = 0) -> SIMD3<Float> {
            let w = sceneView.unprojectPoint(SCNVector3(Float(pt.x), Float(pt.y), headScreen.z - depthBias))
            return SIMD3<Float>(w.x, w.y, w.z)
        }
        var overlay: [CGPoint] = []
        var colliders: [SphereCollider] = []
        var pinch: SIMD3<Float>?
        var gesture: HandGesture = .none
        let names: [VNHumanHandPoseObservation.JointName] = [.wrist, .thumbTip, .indexTip, .middleTip, .ringTip, .littleTip,
                                                             .indexMCP, .middleMCP, .ringMCP, .littleMCP]
        for h in hands {
            guard let pts = try? h.recognizedPoints(.all) else { continue }
            var vp: [VNHumanHandPoseObservation.JointName: CGPoint] = [:]
            var confSum: Float = 0
            for (name, rp) in pts where rp.confidence > 0.3 {
                let v = MirrorEngine.viewPoint(rp.location, display: display, size: size, flip: flip)
                vp[name] = v
                overlay.append(v)
            }
            for n in names { confSum += pts[n]?.confidence ?? 0 }
            func s(_ n: VNHumanHandPoseObservation.JointName) -> SIMD2<Float> {
                let p = vp[n] ?? .zero; return SIMD2<Float>(Float(p.x), Float(p.y))
            }
            let skel = HandSkeleton(wrist: s(.wrist), thumbTip: s(.thumbTip), indexTip: s(.indexTip), middleTip: s(.middleTip),
                                    ringTip: s(.ringTip), littleTip: s(.littleTip), indexMCP: s(.indexMCP), middleMCP: s(.middleMCP),
                                    ringMCP: s(.ringMCP), littleMCP: s(.littleMCP), confidence: confSum / Float(names.count))
            let g = GestureClassifier.classify(skel)
            if g != .none { gesture = g }
            if let w = vp[.wrist], let m = vp[.middleMCP] {
                let palm = CGPoint(x: (w.x + m.x) / 2, y: (w.y + m.y) / 2)
                colliders.append(SphereCollider(center: unproject(palm, depthBias: 0.002), radius: 0.045, isHand: true))
            }
            for tip in [VNHumanHandPoseObservation.JointName.thumbTip, .indexTip, .middleTip, .ringTip, .littleTip] {
                if let p = vp[tip] { colliders.append(SphereCollider(center: unproject(p, depthBias: 0.002), radius: 0.018, isHand: true)) }
            }
            if g == .pinch, let t = vp[.thumbTip], let i = vp[.indexTip] {
                pinch = unproject(CGPoint(x: (t.x + i.x) / 2, y: (t.y + i.y) / 2))
            }
        }
        var bodySeen = false
        if let body, let ls = try? body.recognizedPoint(.leftShoulder), let rs = try? body.recognizedPoint(.rightShoulder),
           ls.confidence > 0.3, rs.confidence > 0.3 {
            let l = unproject(MirrorEngine.viewPoint(ls.location, display: display, size: size, flip: flip))
            let r = unproject(MirrorEngine.viewPoint(rs.location, display: display, size: size, flip: flip))
            // Shoulders are behind the face plane.
            let back = SIMD3<Float>(0, 0, -0.06)
            lock.lock(); shoulders = (l + back, r + back); shoulderSeen = Date(); lock.unlock()
            bodySeen = true
        }
        lock.lock(); handColliders = colliders; pinchPoint = pinch; lock.unlock()
        handOverlay = overlay
        stats.handCount = hands.count
        stats.gesture = gesture
        stats.bodyDetected = bodySeen
    }

    func session(_ session: ARSession, didFailWithError error: Error) {
        DispatchQueue.main.async {
            self.errorMessage = error.localizedDescription
            self.isRunning = false
            self.outputHidden = true
        }
    }

    func sessionWasInterrupted(_ session: ARSession) {
        DispatchQueue.main.async { self.outputHidden = true; self.stats.trackingMessage = "Camera interrupted" }
    }
}
