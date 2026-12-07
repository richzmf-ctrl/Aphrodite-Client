import Foundation
import UIKit
import os

/// Real device telemetry for the Performance Center. All values are read from
/// public iOS APIs; nothing is estimated or invented.
final class DeviceMonitor: ObservableObject {
    @Published private(set) var thermalState: ProcessInfo.ThermalState = ProcessInfo.processInfo.thermalState
    @Published private(set) var batteryLevel: Float = -1
    @Published private(set) var batteryState: UIDevice.BatteryState = .unknown
    @Published private(set) var lowPowerMode = ProcessInfo.processInfo.isLowPowerModeEnabled
    @Published private(set) var availableMemory: Int64 = 0
    @Published private(set) var memoryWarnings = 0
    @Published private(set) var lastMemoryWarning: Date?
    @Published private(set) var freeStorage: Int64 = 0
    @Published private(set) var totalStorage: Int64 = 0

    let modelIdentifier: String
    let physicalMemory = Int64(ProcessInfo.processInfo.physicalMemory)
    let systemVersion = UIDevice.current.systemVersion

    private var timer: Timer?

    init() {
        modelIdentifier = DeviceMonitor.currentIdentifier()
        UIDevice.current.isBatteryMonitoringEnabled = true
        let nc = NotificationCenter.default
        nc.addObserver(forName: ProcessInfo.thermalStateDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            self?.thermalState = ProcessInfo.processInfo.thermalState
        }
        nc.addObserver(forName: .NSProcessInfoPowerStateDidChange, object: nil, queue: .main) { [weak self] _ in
            self?.lowPowerMode = ProcessInfo.processInfo.isLowPowerModeEnabled
        }
        nc.addObserver(forName: UIApplication.didReceiveMemoryWarningNotification, object: nil, queue: .main) { [weak self] _ in
            self?.memoryWarnings += 1
            self?.lastMemoryWarning = Date()
        }
        refresh()
        timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in self?.refresh() }
    }

    func refresh() {
        thermalState = ProcessInfo.processInfo.thermalState
        batteryLevel = UIDevice.current.batteryLevel
        batteryState = UIDevice.current.batteryState
        availableMemory = Int64(os_proc_available_memory())
        if let v = try? URL(fileURLWithPath: NSHomeDirectory()).resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeTotalCapacityKey]) {
            freeStorage = v.volumeAvailableCapacityForImportantUsage ?? 0
            totalStorage = Int64(v.volumeTotalCapacity ?? 0)
        }
    }

    static func currentIdentifier() -> String {
        #if targetEnvironment(simulator)
        return ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"].map { "Simulator (\($0))" } ?? "Simulator"
        #else
        var u = utsname()
        uname(&u)
        return withUnsafePointer(to: &u.machine) {
            $0.withMemoryRebound(to: CChar.self, capacity: 1) { String(cString: $0) }
        }
        #endif
    }

    var deviceName: String { DeviceMonitor.name(for: modelIdentifier) }

    static func name(for modelIdentifier: String) -> String {
        switch modelIdentifier {
        case "iPhone17,1": return "iPhone 16 Pro"
        case "iPhone17,2": return "iPhone 16 Pro Max"
        case "iPhone17,3": return "iPhone 16"
        case "iPhone17,4": return "iPhone 16 Plus"
        case "iPhone17,5": return "iPhone 16e"
        case "iPhone16,1": return "iPhone 15 Pro"
        case "iPhone16,2": return "iPhone 15 Pro Max"
        case "arm64", "x86_64": return "Simulator"
        default:
            if modelIdentifier.hasPrefix("iPhone18") { return "iPhone 17 family" }
            return modelIdentifier
        }
    }

    var isTargetDevice: Bool { modelIdentifier == "iPhone17,1" || modelIdentifier == "iPhone17,2" }

    var thermalDescription: String {
        switch thermalState {
        case .nominal: return "Nominal"
        case .fair: return "Fair"
        case .serious: return "Serious — quality reduced"
        case .critical: return "Critical — rendering paused"
        @unknown default: return "Unknown"
        }
    }

    var batteryDescription: String {
        guard batteryLevel >= 0 else { return "Unavailable" }
        let state: String
        switch batteryState {
        case .charging: state = "charging"
        case .full: state = "full"
        case .unplugged: state = "on battery"
        default: state = "unknown"
        }
        return "\(Int(batteryLevel * 100))% (\(state))"
    }
}
