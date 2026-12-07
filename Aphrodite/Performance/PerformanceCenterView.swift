import SwiftUI

struct PerformanceCenterView: View {
    @EnvironmentObject var settings: AppSettings
    @EnvironmentObject var monitor: DeviceMonitor
    @EnvironmentObject var benchmarks: BenchmarkStore

    private var effective: (mode: PerformanceMode, pause: Bool) {
        PerformanceGovernor.effectiveMode(requested: settings.performanceMode, thermal: PerformanceGovernor.thermal(monitor.thermalState),
                                          recentMemoryWarning: monitor.lastMemoryWarning.map { Date().timeIntervalSince($0) < 60 } ?? false,
                                          lowPower: monitor.lowPowerMode, adaptive: settings.adaptiveQuality)
    }

    var body: some View {
        List {
            Section("Mode") {
                ForEach(PerformanceMode.allCases) { m in
                    Button { settings.performanceMode = m } label: {
                        HStack(alignment: .top) {
                            Image(systemName: settings.performanceMode == m ? "largecircle.fill.circle" : "circle").foregroundStyle(Theme.roseGold)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(m.title).font(.headline)
                                Text(m.summary).font(.caption).foregroundStyle(.secondary)
                                let b = RenderBudget.forMode(m)
                                Text("\(b.hairStrands) strands • \(b.preferredFPS) fps target • hands \(b.handTrackingHz > 0 ? "\(Int(b.handTrackingHz)) Hz" : "off") • cloth \(b.clothEnabled ? "on" : "off")")
                                    .font(.caption2.monospaced()).foregroundStyle(Theme.roseGold)
                            }
                        }
                    }
                    .foregroundStyle(.white)
                }
                Toggle("Adaptive quality (thermal, memory, Low Power)", isOn: $settings.adaptiveQuality)
                LabeledContent("Effective now", value: effective.pause ? "Paused (critical temperature)" : effective.mode.title)
            }
            Section("Live device state") {
                LabeledContent("Device", value: "\(monitor.deviceName) (\(monitor.modelIdentifier))")
                LabeledContent("Thermal", value: monitor.thermalDescription)
                LabeledContent("Battery", value: monitor.batteryDescription)
                LabeledContent("Low Power Mode", value: monitor.lowPowerMode ? "On" : "Off")
                LabeledContent("Memory available to app", value: Storage.byteString(monitor.availableMemory))
                LabeledContent("Memory warnings", value: "\(monitor.memoryWarnings)")
            }
            Section("Measured benchmarks") {
                if benchmarks.samples.isEmpty {
                    Text("No measurements yet. Open the Mirror for at least a few seconds; the real frame rate is recorded when you close it. No FPS values are invented.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                ForEach(benchmarks.samples) { s in
                    VStack(alignment: .leading) {
                        Text(String(format: "%.1f avg fps • %.0f min • %.0fs", s.averageFPS, s.minFPS, s.seconds)).font(.callout.monospacedDigit())
                        Text("\(s.device) • \(s.mode) • thermal \(s.thermalAtEnd) • \(s.date.formatted(date: .abbreviated, time: .shortened))")
                            .font(.caption2).foregroundStyle(.secondary)
                    }
                }
                if !benchmarks.samples.isEmpty { Button("Clear", role: .destructive) { benchmarks.clear() } }
            }
        }
        .aphScreen("Performance Center")
    }
}
