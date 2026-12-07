import Foundation
import simd

/// CLOTH-X: a small Verlet cloth grid. The top row is pinned to anchor points
/// supplied every frame (tracked shoulders / mannequin), the rest drapes with
/// gravity, inertia and collisions.
final class ClothSimulator {
    let columns: Int
    let rows: Int
    private(set) var positions: [SIMD3<Float>]
    private var previous: [SIMD3<Float>]
    private var restX: Float
    private var restY: Float
    var stiffness: Float = 0.35
    var damping: Float = 0.04
    var gravity: Float = 1.0
    var iterations = 3
    private var initialized = false

    init(columns: Int = 9, rows: Int = 12, width: Float = 0.4, height: Float = 0.5) {
        self.columns = columns; self.rows = rows
        restX = width / Float(columns - 1)
        restY = height / Float(rows - 1)
        positions = Array(repeating: .zero, count: columns * rows)
        previous = positions
    }

    func index(_ c: Int, _ r: Int) -> Int { r * columns + c }

    func resize(width: Float, height: Float) {
        restX = width / Float(columns - 1)
        restY = height / Float(rows - 1)
    }

    /// `top(c)` returns the pinned world position of the column `c` of the first row.
    /// `down` is the garment's hanging direction when at rest.
    func step(dt rawDT: Float, top: (Int) -> SIMD3<Float>, down: SIMD3<Float>, colliders: [SphereCollider]) {
        let dt = min(max(rawDT, 1.0 / 240.0), 1.0 / 20.0)
        let dn = simd_normalize(down)
        if !initialized {
            for r in 0..<rows { for c in 0..<columns {
                positions[index(c, r)] = top(c) + dn * restY * Float(r)
            } }
            previous = positions
            initialized = true
        }
        let g = SIMD3<Float>(0, -9.81 * gravity, 0)
        for r in 0..<rows {
            for c in 0..<columns {
                let i = index(c, r)
                if r == 0 { positions[i] = top(c); previous[i] = positions[i]; continue }
                let p = positions[i]
                let v = (p - previous[i]) * (1 - damping)
                previous[i] = p
                positions[i] = p + v + g * dt * dt
                // Shape memory toward the hanging rest pose.
                let rest = top(c) + dn * restY * Float(r)
                positions[i] += (rest - positions[i]) * stiffness * 0.08
            }
        }
        for _ in 0..<iterations {
            for r in 0..<rows {
                for c in 0..<columns {
                    if c + 1 < columns { satisfy(index(c, r), index(c + 1, r), restX, pinA: r == 0, pinB: r == 0) }
                    if r + 1 < rows { satisfy(index(c, r), index(c, r + 1), restY, pinA: r == 0, pinB: false) }
                }
            }
            for i in columns..<positions.count {
                for col in colliders {
                    let v = positions[i] - col.center
                    let d = simd_length(v)
                    if d < col.radius && d > 1e-6 { positions[i] = col.center + v / d * col.radius }
                }
            }
        }
    }

    private func satisfy(_ a: Int, _ b: Int, _ rest: Float, pinA: Bool, pinB: Bool) {
        let delta = positions[b] - positions[a]
        let d = max(simd_length(delta), 1e-6)
        let corr = delta * ((d - rest) / d)
        switch (pinA, pinB) {
        case (true, true): return
        case (true, false): positions[b] -= corr
        case (false, true): positions[a] += corr
        case (false, false): positions[a] += corr * 0.5; positions[b] -= corr * 0.5
        }
    }

    func reset() { initialized = false }
}
