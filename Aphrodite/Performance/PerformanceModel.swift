import Foundation

enum PerformanceMode: String, Codable, CaseIterable, Identifiable, Comparable {
    case lite, balanced, aaaLive, cinema
    var id: String { rawValue }
    var title: String {
        switch self {
        case .lite: return "LITE"
        case .balanced: return "BALANCED"
        case .aaaLive: return "AAA+ LIVE"
        case .cinema: return "CINEMA"
        }
    }
    var summary: String {
        switch self {
        case .lite: return "Reduced resolution, basic geometry, lightweight hair, low-power voice DSP."
        case .balanced: return "Improved quality, standard hair physics, expression tracking, real-time voice DSP."
        case .aaaLive: return "Highest sustainable live quality: advanced hair, PBR skin, hand interaction, cloth."
        case .cinema: return "Maximum offline quality for photo and video export. Live preview runs at AAA+ settings."
        }
    }
    private var rank: Int { [.lite: 0, .balanced: 1, .aaaLive: 2, .cinema: 3][self] ?? 1 }
    static func < (a: PerformanceMode, b: PerformanceMode) -> Bool { a.rank < b.rank }
}

/// Concrete engine parameters derived from a performance mode.
struct RenderBudget: Equatable {
    var hairStrands: Int
    var particlesPerStrand: Int
    var solverIterations: Int
    var preferredFPS: Int
    var antialiasing: Bool
    var handTrackingHz: Double
    var bodyTracking: Bool
    var clothEnabled: Bool
    var pbrSkin: Bool
    var timePitchOverlap: Float
    var cinemaVideoMaxDimension: Int

    static func forMode(_ m: PerformanceMode) -> RenderBudget {
        switch m {
        case .lite:
            return RenderBudget(hairStrands: 60, particlesPerStrand: 6, solverIterations: 2, preferredFPS: 30, antialiasing: false,
                                handTrackingHz: 0, bodyTracking: false, clothEnabled: false, pbrSkin: false,
                                timePitchOverlap: 4, cinemaVideoMaxDimension: 1280)
        case .balanced:
            return RenderBudget(hairStrands: 140, particlesPerStrand: 8, solverIterations: 3, preferredFPS: 60, antialiasing: false,
                                handTrackingHz: 10, bodyTracking: true, clothEnabled: true, pbrSkin: true,
                                timePitchOverlap: 8, cinemaVideoMaxDimension: 1920)
        case .aaaLive:
            return RenderBudget(hairStrands: 260, particlesPerStrand: 10, solverIterations: 4, preferredFPS: 60, antialiasing: true,
                                handTrackingHz: 20, bodyTracking: true, clothEnabled: true, pbrSkin: true,
                                timePitchOverlap: 16, cinemaVideoMaxDimension: 1920)
        case .cinema:
            return RenderBudget(hairStrands: 260, particlesPerStrand: 10, solverIterations: 4, preferredFPS: 60, antialiasing: true,
                                handTrackingHz: 20, bodyTracking: true, clothEnabled: true, pbrSkin: true,
                                timePitchOverlap: 32, cinemaVideoMaxDimension: 3840)
        }
    }
}

/// Pure decision logic for adaptive quality. Unit-tested.
enum PerformanceGovernor {
    enum Thermal: Int { case nominal, fair, serious, critical }

    /// Returns the effective mode (never higher than the user's choice) and whether
    /// live rendering must be paused entirely.
    static func effectiveMode(requested: PerformanceMode, thermal: Thermal, recentMemoryWarning: Bool,
                              lowPower: Bool, adaptive: Bool) -> (mode: PerformanceMode, pause: Bool) {
        guard adaptive else { return (requested, thermal == .critical) }
        var cap: PerformanceMode = .cinema
        switch thermal {
        case .nominal: break
        case .fair: cap = .aaaLive
        case .serious: cap = .lite
        case .critical: return (.lite, true)
        }
        if recentMemoryWarning { cap = min(cap, .lite) }
        if lowPower { cap = min(cap, .balanced) }
        return (min(requested, cap), false)
    }

    static func thermal(_ s: ProcessInfo.ThermalState) -> Thermal {
        switch s {
        case .nominal: return .nominal
        case .fair: return .fair
        case .serious: return .serious
        case .critical: return .critical
        @unknown default: return .fair
        }
    }
}

/// Records *measured* frame rates from the live renderer. Nothing is synthesised:
/// if no session has run, the benchmark list is empty.
final class BenchmarkStore: ObservableObject {
    struct Sample: Codable, Identifiable {
        var id = UUID()
        var date: Date
        var device: String
        var mode: String
        var averageFPS: Double
        var minFPS: Double
        var seconds: Double
        var thermalAtEnd: String
    }
    @Published private(set) var samples: [Sample] = []
    private let url = Storage.dir("Performance").appendingPathComponent("benchmarks.json")

    init() { samples = Storage.load([Sample].self, from: url) ?? [] }

    func add(_ s: Sample) {
        guard s.seconds >= 3 else { return }
        samples.insert(s, at: 0)
        if samples.count > 50 { samples.removeLast(samples.count - 50) }
        try? Storage.save(samples, to: url, sensitive: false)
    }

    func clear() { samples = []; try? Storage.save(samples, to: url, sensitive: false) }
}
