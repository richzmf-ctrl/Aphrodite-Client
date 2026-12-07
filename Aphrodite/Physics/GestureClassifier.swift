import Foundation
import simd

/// TOUCH-X: hand gesture recognition from 2D hand-pose joints (Vision).
struct HandSkeleton {
    var wrist: SIMD2<Float>
    var thumbTip: SIMD2<Float>
    var indexTip: SIMD2<Float>
    var middleTip: SIMD2<Float>
    var ringTip: SIMD2<Float>
    var littleTip: SIMD2<Float>
    var indexMCP: SIMD2<Float>
    var middleMCP: SIMD2<Float>
    var ringMCP: SIMD2<Float>
    var littleMCP: SIMD2<Float>
    var confidence: Float
}

enum HandGesture: String {
    case none = "—", openPalm = "Open palm", fist = "Fist", pinch = "Pinch", point = "Point", peace = "Peace"
}

enum GestureClassifier {
    static func classify(_ h: HandSkeleton) -> HandGesture {
        guard h.confidence > 0.3 else { return .none }
        let palm = max(simd_distance(h.wrist, h.middleMCP), 1e-4)
        func extended(_ tip: SIMD2<Float>, _ mcp: SIMD2<Float>) -> Bool {
            simd_distance(tip, h.wrist) > simd_distance(mcp, h.wrist) + palm * 0.55
        }
        let pinchDist = simd_distance(h.thumbTip, h.indexTip) / palm
        let idx = extended(h.indexTip, h.indexMCP)
        let mid = extended(h.middleTip, h.middleMCP)
        let ring = extended(h.ringTip, h.ringMCP)
        let lit = extended(h.littleTip, h.littleMCP)
        if pinchDist < 0.35 { return .pinch }
        let count = [idx, mid, ring, lit].filter { $0 }.count
        if count == 4 { return .openPalm }
        if count == 0 { return .fist }
        if idx && mid && !ring && !lit { return .peace }
        if idx && !mid && !ring && !lit { return .point }
        return .none
    }
}
