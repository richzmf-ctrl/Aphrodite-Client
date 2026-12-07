import SwiftUI
import UniformTypeIdentifiers

struct ModelManagerView: View {
    @EnvironmentObject var models: ModelManager
    @EnvironmentObject var monitor: DeviceMonitor
    @EnvironmentObject var jarvis: JarvisEngine
    @EnvironmentObject var settings: AppSettings
    @State private var showImporter = false
    @State private var importCategory: ModelCategory = .cinema
    @State private var customURL = ""
    @State private var customName = ""
    @State private var customSHA = ""
    @State private var customCategory: ModelCategory = .cinema
    @State private var licenseAck = false

    var body: some View {
        List {
            Section("Device compatibility") {
                LabeledContent("Device", value: monitor.deviceName)
                LabeledContent("iOS", value: monitor.systemVersion)
                LabeledContent("Physical memory", value: Storage.byteString(monitor.physicalMemory))
                LabeledContent("Available to app now", value: Storage.byteString(monitor.availableMemory))
                LabeledContent("Free storage", value: Storage.byteString(monitor.freeStorage))
                LabeledContent("Memory warnings", value: "\(monitor.memoryWarnings)")
                if !monitor.isTargetDevice { Text("Optimised for iPhone 16 Pro; other devices may run with reduced quality.").font(.caption).foregroundStyle(.secondary) }
            }
            Section("J.A.R.V.I.S. language model") {
                HStack {
                    Image(systemName: jarvis.availability.ready ? "checkmark.seal.fill" : "exclamationmark.triangle")
                        .foregroundStyle(jarvis.availability.ready ? Theme.success : Theme.warning)
                    Text(jarvis.availability.detail).font(.caption)
                }
                Text("The language model is Apple's on-device foundation model, installed and updated by iOS (not downloaded by Aphrodite). It is never replaced by a cloud service.")
                    .font(.caption2).foregroundStyle(.secondary)
            }
            if let s = models.status { Section { Text(s).font(.callout) } }
            if let p = models.downloadProgress {
                Section("Downloading \(models.downloadName ?? "")") {
                    ProgressView(value: p).tint(Theme.roseGold)
                    Button("Cancel download", role: .destructive) { models.cancelDownload() }
                }
            }
            Section("Installed models (\(models.models.count))") {
                if models.models.isEmpty { Text("No Core ML models installed. Features that need them show an installation requirement.").font(.caption).foregroundStyle(.secondary) }
                ForEach(models.models) { m in
                    NavigationLink { ModelDetail(model: m) } label: {
                        VStack(alignment: .leading) {
                            Text(m.name).font(.headline)
                            Text("\(m.category.title) • \(Storage.byteString(m.sizeBytes)) • \(m.loadVerified ? "offline ready" : "not loadable")")
                                .font(.caption2).foregroundStyle(.secondary)
                        }
                    }
                }
                .onDelete { idx in idx.map { models.models[$0] }.forEach(models.delete) }
            }
            Section("Import from Files") {
                Picker("Category", selection: $importCategory) { ForEach(ModelCategory.allCases.filter { $0 != .language }) { Text($0.title).tag($0) } }
                Button("Choose .mlmodel / .mlpackage / .mlmodelc") { showImporter = true }.disabled(models.busy)
            }
            Section("Download (HTTPS, after install)") {
                ForEach(CatalogEntry.all) { e in
                    VStack(alignment: .leading, spacing: 4) {
                        Text("\(e.name) — \(e.approxSize)").font(.subheadline.weight(.semibold))
                        Text(e.note).font(.caption)
                        Text("License: \(e.license)").font(.caption2).foregroundStyle(.secondary)
                        Button("Download") {
                            Task { await models.download(e.url, name: e.name, category: e.category, license: e.license, expectedSHA: nil) }
                        }
                        .disabled(models.busy || settings.strictOfflineMode || !licenseAck)
                    }
                }
                TextField("Model URL (https://…)", text: $customURL).textInputAutocapitalization(.never).autocorrectionDisabled()
                TextField("Display name", text: $customName)
                TextField("Published SHA-256 (optional)", text: $customSHA).textInputAutocapitalization(.never).autocorrectionDisabled()
                Picker("Category", selection: $customCategory) { ForEach(ModelCategory.allCases.filter { $0 != .language }) { Text($0.title).tag($0) } }
                Toggle("I have reviewed the model's license", isOn: $licenseAck)
                Button("Download custom model") {
                    Task { await models.download(customURL, name: customName.isEmpty ? "Custom model" : customName, category: customCategory,
                                                 license: "User-reviewed", expectedSHA: customSHA.isEmpty ? nil : customSHA) }
                }
                .disabled(customURL.isEmpty || models.busy || settings.strictOfflineMode || !licenseAck)
            }
        }
        .aphScreen("Model Manager")
        .onAppear { models.offline = settings.strictOfflineMode }
        .fileImporter(isPresented: $showImporter, allowedContentTypes: [.item, .package, .folder], allowsMultipleSelection: false) { r in
            if case .success(let urls) = r, let u = urls.first {
                Task { await models.importFromFiles(u, category: importCategory, license: "User-supplied", expectedSHA: nil) }
            }
        }
    }
}

private struct ModelDetail: View {
    @EnvironmentObject var models: ModelManager
    let model: InstalledModel
    var body: some View {
        List {
            Section("Model") {
                LabeledContent("Name", value: model.name)
                LabeledContent("Category", value: model.category.title)
                LabeledContent("Version", value: model.version)
                LabeledContent("Size", value: Storage.byteString(model.sizeBytes))
                LabeledContent("Installed", value: model.installedAt.formatted())
                LabeledContent("Source", value: model.source)
                LabeledContent("License", value: model.license)
            }
            Section("Integrity") {
                Text("SHA-256: \(model.sha256)").font(.caption.monospaced()).textSelection(.enabled)
                Text(model.integrity).font(.caption)
                Button("Re-verify loading") { models.reverify(model) }
            }
            Section("Optimisation") {
                Picker("Compute units", selection: Binding(get: { model.compute }, set: { models.setCompute($0, for: model) })) {
                    ForEach(ComputePreference.allCases) { Text($0.title).tag($0) }
                }
            }
            Section("Inputs") { ForEach(model.inputs, id: \.self) { Text($0).font(.caption.monospaced()) } }
            Section("Outputs") { ForEach(model.outputs, id: \.self) { Text($0).font(.caption.monospaced()) } }
        }
        .aphScreen(model.name)
    }
}
