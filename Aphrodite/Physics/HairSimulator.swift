import Foundation
import simd

/// A sphere collider in world space (head, shoulders, tracked hands).
struct SphereCollider: Equatable {
    var center: SIMD3<Float>
    var radius: Float
    var isHand: Bool = false
}

/// HAIR-X MOBILE: persistent guide-strand hair simulation.
///
/// * Strands are rooted on a scalp in **head space** and simulated in **world space**,
///   so head motion produces real inertia, momentum and bounce.
/// * Positions persist between frames (Verlet integration) — hair is never re-generated per frame.
/// * Shape memory keeps the authored style; gravity, wind and colliders act on top of it.
/// * Independent of the user's real hair: only the head pose drives it.
final class HairSimulator {
    struct Config: Equatable {
        var strandCount: Int = 140
        var particlesPerStrand: Int = 8
        var length: Float = 0.2
        var style: HairStyle = .loose
        var texture: HairTexture = .straight
        var hairline: Float = 0.5
        var gravity: Float = 1.0
        var stiffness: Float = 0.35
        var damping: Float = 0.08
        var bounce: Float = 0.4
        var iterations: Int = 3
        var seed: UInt64 = 7

        init() {}
        init(settings s: HairSettings, budget: RenderBudget) {
            strandCount = max(12, Int(Float(budget.hairStrands) * Float(0.35 + 0.65 * s.density)))
            particlesPerStrand = budget.particlesPerStrand
            length = s.length.meters * (s.texture == .curly ? 0.75 : s.texture == .wavy ? 0.9 : 1.0)
            style = s.style; texture = s.texture
            hairline = Float(s.hairlineHeight)
            gravity = s.physicsEnabled ? Float(s.gravity) : 0
            stiffness = s.physicsEnabled ? Float(s.stiffness) : 1
            damping = Float(s.damping); bounce = Float(s.bounce)
            iterations = budget.solverIterations
        }
    }

    struct Strand {
        var rootLocal: SIMD3<Float>
        var restLocal: [SIMD3<Float>]
        var segment: Float
        var random: Float
    }

    // Skull model in head space (ARKit face-anchor convention: +y up, +z out of the face).
    static let skullCenter = SIMD3<Float>(0, 0.025, -0.035)
    static let skullRadius: Float = 0.095

    private(set) var config: Config
    private(set) var strands: [Strand] = []
    private(set) var positions: [[SIMD3<Float>]] = []
    private var previous: [[SIMD3<Float>]] = []
    private var grabbed: [(strand: Int, particle: Int, offset: SIMD3<Float>)] = []
    private var time: Float = 0
    private var initialized = false

    var windStrength: Float = 0
    var windDirection = SIMD3<Float>(1, 0, 0.3)

    init(config: Config) {
        self.config = config
        buildStrands()
    }

    func reconfigure(_ c: Config) {
        guard c != config else { return }
        let topologyChanged = c.strandCount != config.strandCount || c.particlesPerStrand != config.particlesPerStrand
            || c.length != config.length || c.style != config.style || c.hairline != config.hairline || c.texture != config.texture
        config = c
        if topologyChanged { buildStrands(); initialized = false }
    }

    // MARK: Strand generation

    private func buildStrands() {
        var rng = SplitMix(seed: config.seed)
        strands.removeAll()
        let n = config.particlesPerStrand
        let candidates = 1600
        var roots: [SIMD3<Float>] = []
        let golden = Float.pi * (3 - sqrt(5))
        for i in 0..<candidates {
            let y = 1 - (Float(i) / Float(candidates - 1)) * 2
            let r = sqrt(max(0, 1 - y * y))
            let th = golden * Float(i)
            let d = SIMD3<Float>(cos(th) * r, y, sin(th) * r)
            if HairSimulator.isScalp(d, hairline: config.hairline, style: config.style) { roots.append(d) }
        }
        // Even subsample to the requested strand count.
        let stride = max(1, roots.count / max(1, config.strandCount))
        var chosen: [SIMD3<Float>] = []
        var idx = 0
        while idx < roots.count && chosen.count < config.strandCount { chosen.append(roots[idx]); idx += stride }

        let tie = SIMD3<Float>(0, 0.05, -0.13)
        for dir in chosen {
            let root = HairSimulator.skullCenter + dir * (HairSimulator.skullRadius + 0.002)
            var len = config.length * (0.88 + 0.24 * rng.nextFloat())
            var rest: [SIMD3<Float>] = [root]
            var p = root
            let ponytail = config.style == .ponytail
            if ponytail { len = max(len, 0.25) }
            let seg = len / Float(n - 1)
            for i in 1..<n {
                let t = Float(i) / Float(n - 1)
                var target: SIMD3<Float>
                if ponytail && t < 0.35 {
                    target = simd_normalize(tie - p + SIMD3<Float>(0, 0.001, 0))
                } else {
                    var down = SIMD3<Float>(0, -1, -0.18)
                    switch config.style {
                    case .sidePart: down += SIMD3<Float>(dir.x > -0.2 ? 0.25 : 0.05, 0, 0)
                    case .overShoulder: if dir.x > 0 { down += SIMD3<Float>(0.15, 0, 0.75) }
                    case .tuckedBehindEar: if dir.x < 0 && dir.z > -0.4 { down += SIMD3<Float>(0, 0, -0.7) }
                    default: break
                    }
                    let out = ponytail ? SIMD3<Float>(0, -0.3, -1) : dir
                    target = simd_normalize(simd_mix(out, simd_normalize(down), SIMD3<Float>(repeating: min(1, t * 2.2 + 0.25))))
                }
                p = p + target * seg
                p = HairSimulator.pushOutOfSkull(p, margin: 0.008)
                rest.append(p)
            }
            strands.append(Strand(rootLocal: root, restLocal: rest, segment: seg, random: rng.nextFloat()))
        }
        positions = strands.map { $0.restLocal }
        previous = positions
    }

    static func isScalp(_ d: SIMD3<Float>, hairline: Float, style: HairStyle) -> Bool {
        let hl = 0.35 + 0.3 * hairline
        if d.z > 0.35 { return d.y > hl }                       // forehead hairline
        if abs(d.x) > 0.6 && d.z > -0.3 { return d.y > 0.05 }   // temples / above the ears
        if d.z <= -0.3 { return d.y > -0.45 }                   // back of head down to the nape
        return d.y > 0.1
    }

    static func pushOutOfSkull(_ p: SIMD3<Float>, margin: Float) -> SIMD3<Float> {
        let v = p - skullCenter
        let d = simd_length(v)
        let r = skullRadius + margin
        if d < r && d > 1e-5 { return skullCenter + v / d * r }
        return p
    }

    // MARK: Simulation

    /// Advances the simulation. `head` maps head space to world space.
    func step(dt rawDT: Float, head: simd_float4x4, colliders: [SphereCollider], grabPoint: SIMD3<Float>? = nil) {
        let dt = min(max(rawDT, 1.0 / 240.0), 1.0 / 20.0)
        time += dt
        if !initialized {
            for s in strands.indices {
                positions[s] = strands[s].restLocal.map { head.transformPoint($0) }
                previous[s] = positions[s]
            }
            initialized = true
        }
        let g = SIMD3<Float>(0, -9.81 * config.gravity, 0)
        let skullWorld = head.transformPoint(HairSimulator.skullCenter)
        let headCollider = SphereCollider(center: skullWorld, radius: HairSimulator.skullRadius + 0.004)
        let all = [headCollider] + colliders
        let damping = max(0, min(0.9, config.damping))
        let wind = windStrength > 0 ? simd_normalize(windDirection) * windStrength : .zero

        updateGrab(grabPoint)

        for s in strands.indices {
            let strand = strands[s]
            let n = strand.restLocal.count
            let gust = 0.6 + 0.4 * sin(time * 2.3 + strand.random * 6.28)
            // Pinned root and the next particle follow the head (keeps the root direction).
            positions[s][0] = head.transformPoint(strand.rootLocal)
            previous[s][0] = positions[s][0]
            for i in 1..<n {
                let p = positions[s][i]
                let v = (p - previous[s][i]) * (1 - damping)
                previous[s][i] = p
                var a = g + wind * gust
                if i == 1 { a = .zero }
                positions[s][i] = p + v + a * dt * dt
            }
            // Shape memory: strongest near the root.
            for i in 1..<n {
                let restWorld = head.transformPoint(strand.restLocal[i])
                let t = Float(i) / Float(n - 1)
                let k = i == 1 ? 1.0 : config.stiffness * (1 - 0.75 * t) * 0.5
                positions[s][i] += (restWorld - positions[s][i]) * k
            }
        }

        for item in grabbed {
            if let gp = grabPoint { positions[item.strand][item.particle] = gp + item.offset }
        }

        for _ in 0..<max(1, config.iterations) {
            for s in strands.indices {
                let seg = strands[s].segment
                let n = positions[s].count
                for i in 1..<n {
                    let a = positions[s][i - 1], b = positions[s][i]
                    let delta = b - a
                    let d = max(simd_length(delta), 1e-6)
                    let corr = delta * ((d - seg) / d)
                    if i == 1 { positions[s][i] -= corr } else {
                        positions[s][i - 1] += corr * 0.5
                        positions[s][i] -= corr * 0.5
                    }
                }
                // Keep particle 1 locked after relaxation; particle 0 is the root.
                positions[s][0] = head.transformPoint(strands[s].rootLocal)
                for i in 2..<n { collide(s, i, all) }
            }
        }
    }

    private func collide(_ s: Int, _ i: Int, _ colliders: [SphereCollider]) {
        for c in colliders {
            let v = positions[s][i] - c.center
            let d = simd_length(v)
            if d < c.radius && d > 1e-6 {
                let nrm = v / d
                positions[s][i] = c.center + nrm * c.radius
                // Restitution: reflect part of the normal velocity (hair bounce).
                let vel = positions[s][i] - previous[s][i]
                let vn = simd_dot(vel, nrm)
                if vn < 0 { previous[s][i] += nrm * vn * (1 + config.bounce * 0.5) * 0.5 }
            }
        }
    }

    private func updateGrab(_ point: SIMD3<Float>?) {
        guard let point else { grabbed.removeAll(); return }
        if !grabbed.isEmpty { return }
        // Grab every particle within 3 cm of the pinch point (experimental).
        for s in positions.indices {
            for i in 2..<positions[s].count where simd_distance(positions[s][i], point) < 0.03 {
                grabbed.append((s, i, positions[s][i] - point))
            }
        }
    }

    var grabbedCount: Int { grabbed.count }

    /// Resets the hair to its authored rest pose (used after tracking loss).
    func reset() { initialized = false; grabbed.removeAll() }
}

/// Deterministic RNG so hair layouts are stable across sessions.
struct SplitMix {
    private var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }
    mutating func nextFloat() -> Float { Float(next() >> 40) / Float(1 << 24) }
}

extension simd_float4x4 {
    func transformPoint(_ p: SIMD3<Float>) -> SIMD3<Float> {
        let r = self * SIMD4<Float>(p.x, p.y, p.z, 1)
        return SIMD3<Float>(r.x, r.y, r.z)
    }
    func transformVector(_ v: SIMD3<Float>) -> SIMD3<Float> {
        let r = self * SIMD4<Float>(v.x, v.y, v.z, 0)
        return SIMD3<Float>(r.x, r.y, r.z)
    }
    var translation: SIMD3<Float> { SIMD3<Float>(columns.3.x, columns.3.y, columns.3.z) }

    static func translation(_ t: SIMD3<Float>) -> simd_float4x4 {
        var m = matrix_identity_float4x4
        m.columns.3 = SIMD4<Float>(t.x, t.y, t.z, 1)
        return m
    }
    static func rotation(angle: Float, axis: SIMD3<Float>) -> simd_float4x4 {
        simd_float4x4(simd_quatf(angle: angle, axis: simd_normalize(axis)))
    }
}
