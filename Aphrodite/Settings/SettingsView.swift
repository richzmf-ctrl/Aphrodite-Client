import SwiftUI
import LocalAuthentication
import WebKit

struct SettingsView: View {
    @EnvironmentObject var settings: AppSettings
    @EnvironmentObject var library: MorphLibrary
    @EnvironmentObject var browser: BrowserModel
    @EnvironmentObject var connect: ConnectStore
    @State private var confirmErase = false
    @State private var exportURL: URL?
    @State private var message: String?

    var body: some View {
        List {
            Section("Security") {
                Toggle("Face ID app lock", isOn: Binding(get: { settings.faceIDLock }, set: { on in
                    if on {
                        AppLock.authenticate(reason: "Enable Face ID lock for Aphrodite") { ok in settings.faceIDLock = ok; if !ok { message = "Authentication failed" } }
                    } else { settings.faceIDLock = false }
                }))
                Text(AppLock.biometryDescription).font(.caption).foregroundStyle(.secondary)
            }
            Section {
                Toggle("Strict offline mode", isOn: $settings.strictOfflineMode)
                NavigationLink("Network permission transparency") { NetworkTransparencyView() }
            } header: { Text("Offline & network") } footer: {
                Text("Strict offline mode disables browsing, model downloads and telecommunications. All AI features already run on-device in every mode.")
            }
            Section("Communications") {
                Toggle("Show SMS previews in notifications", isOn: $settings.showSMSPreviews)
                Toggle("Show verification codes on lock screen", isOn: $settings.showCodesOnLockScreen)
                    .disabled(!settings.showSMSPreviews)
                Button("Allow notifications") { ConnectStore.requestNotificationPermission() }
                Toggle("Developer test mode (labelled test messages)", isOn: $settings.developerTestMode)
            }
            Section("Browser") {
                Picker("Search engine", selection: $settings.searchEngine) {
                    Text("DuckDuckGo").tag("https://duckduckgo.com/?q=")
                    Text("Google").tag("https://www.google.com/search?q=")
                    Text("Bing").tag("https://www.bing.com/search?q=")
                    Text("Brave").tag("https://search.brave.com/search?q=")
                }
            }
            Section("Creator content") {
                Toggle("Automatic AI disclosure", isOn: $settings.autoDisclosure)
                Toggle("Save captures to Apple Photos", isOn: $settings.saveCapturesToPhotos)
            }
            Section("Your data") {
                Button("Export all morphs (local backup)") {
                    do { exportURL = try library.backup(); message = "Backup created in Files › Aphrodite › Exports" } catch { message = error.localizedDescription }
                }
                if let exportURL { ShareLink(item: exportURL) { Label("Share backup", systemImage: "square.and.arrow.up") } }
                NavigationLink("Privacy & security details") { PrivacyDetailsView() }
                NavigationLink("Feature implementation report") { FeatureReportView() }
                Button("Erase all Aphrodite data…", role: .destructive) { confirmErase = true }
            }
            Section("About") {
                LabeledContent("Version", value: "APHRODITE CLIENT V0.1.6 — WAN X")
                LabeledContent("Build", value: Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "?")
                LabeledContent("Telemetry", value: "None")
            }
            if let message { Section { Text(message).font(.caption) } }
        }
        .aphScreen("Settings")
        .confirmationDialog("Permanently erase everything?", isPresented: $confirmErase, titleVisibility: .visible) {
            Button("Erase all data", role: .destructive) { eraseAll() }
        } message: {
            Text("Deletes all morphs, reference photos, media, voice recordings, J.A.R.V.I.S. memory, SMS cache, browser data, models and Keychain credentials from this iPhone. This cannot be undone.")
        }
    }

    private func eraseAll() {
        connect.disconnect()
        Keychain.deleteAll()
        browser.clearAllWebsiteData()
        Storage.eraseEverything()
        settings.resetAll()
        message = "All data erased. Please restart the app."
    }
}

enum AppLock {
    static var biometryDescription: String {
        let c = LAContext()
        var e: NSError?
        guard c.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &e) else { return "Biometrics unavailable — device passcode will be used." }
        switch c.biometryType {
        case .faceID: return "Face ID available"
        case .touchID: return "Touch ID available"
        case .opticID: return "Optic ID available"
        default: return "Passcode"
        }
    }

    static func authenticate(reason: String, _ done: @escaping (Bool) -> Void) {
        let c = LAContext()
        c.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason) { ok, _ in DispatchQueue.main.async { done(ok) } }
    }
}

struct NetworkTransparencyView: View {
    private let rows: [(String, String, String)] = [
        ("Browser", "Websites you visit", "Only when you browse"),
        ("Aphrodite Connect", "api.twilio.com, pricing.twilio.com", "Only after you connect an account"),
        ("Model Manager", "The HTTPS URL you choose", "Only when you tap Download"),
        ("Share Sheet / Photos", "Apps you choose", "Only when you share"),
        ("J.A.R.V.I.S.", "None — on-device model", "Never"),
        ("WAN X Live & Cinema", "None — on-device", "Never"),
        ("Vox-X", "None — on-device", "Never"),
        ("Telemetry / analytics", "None", "Never")
    ]
    var body: some View {
        List(rows, id: \.0) { r in
            VStack(alignment: .leading, spacing: 3) {
                Text(r.0).font(.headline)
                Text("Contacts: \(r.1)").font(.caption)
                Text("When: \(r.2)").font(.caption2).foregroundStyle(.secondary)
            }
        }
        .aphScreen("Network Transparency")
    }
}

struct PrivacyDetailsView: View {
    var body: some View {
        List {
            Section("On-device by design") {
                Text("Camera frames, microphone audio, voice recordings, photos, videos and SMS content are processed on your iPhone and never sent to AI providers.")
                Text("No remote AI inference, no Claude/OpenAI or other paid AI APIs at runtime, no telemetry.")
            }
            Section("Encryption") {
                Text("Profiles, media, SMS cache and notes use iOS Data Protection (complete protection: encrypted while the device is locked).")
                Text("Provider credentials are stored in the Keychain, this-device-only, never in the IPA.")
            }
            Section("Permissions") {
                Text("Camera — Mirror tracking. Microphone — Vox-X. Photos — import and export (add-only for saving). Face ID — app lock. Notifications — SMS and reminders. Each is requested only when first needed.")
            }
            Section("Responsible use") {
                Text("Morphs must be original characters, yourself, or people/characters you are authorised to portray. Transformed media carries an AI disclosure by default. Aphrodite does not bypass identity verification, website security or account limits, and does not create fake dating profiles.")
            }
        }
        .font(.callout)
        .aphScreen("Privacy & Security")
    }
}

struct FeatureReportView: View {
    static let report: [(String, [(String, FeatureStatus)])] = [
        ("WAN X Live", [("ARKit face tracking, expressions, blinking, gaze, lip sync", .implemented), ("Morph face mesh + geometry deformation", .implemented),
                        ("Reference-photo face texture", .experimental), ("Environmental lighting estimation", .implemented),
                        ("Hand & finger tracking (Vision)", .implemented), ("Upper-body tracking (Vision)", .experimental),
                        ("Full-body tracking (rear camera)", .experimental), ("Neutral placeholder on tracking loss", .implemented),
                        ("Neural full-character replacement (Wan2.2-class)", .blocked)]),
        ("Hair-X / Touch-X / Cloth-X", [("Persistent guide-strand hair physics", .implemented), ("Shoulder & hand collisions", .implemented),
                                        ("Pinch-grab hair", .experimental), ("Cloth garment on shoulders", .experimental), ("Hats & clips", .planned)]),
        ("Vox-X", [("Real-time DSP pitch/formant/resonance/texture", .implemented), ("Noise reduction", .implemented),
                   ("Recording + A/V sync", .implemented), ("Synthetic voice-over & Personal Voice", .implemented), ("Neural speech-to-speech", .planned)]),
        ("Cinema & Social", [("Photo/video import, edit, captions, subtitles", .implemented), ("Person segmentation, background preservation", .implemented),
                             ("Imported Core ML image-to-image", .experimental), ("Share Sheet / Photos export", .implemented),
                             ("ReplayKit in-app LIVE broadcast", .experimental), ("System-wide virtual camera", .blocked)]),
        ("Platform", [("Morph Library + Windows exchange format", .implemented), ("Browser with tabs, downloads, profiles", .implemented),
                      ("J.A.R.V.I.S. on-device model (iOS 26 + Apple Intelligence)", .implemented), ("Model Manager", .implemented),
                      ("Twilio number + SMS inbox (foreground)", .implemented), ("Background SMS push (needs server)", .blocked),
                      ("Face ID lock, offline mode, erase", .implemented)])
    ]
    var body: some View {
        List {
            ForEach(FeatureReportView.report, id: \.0) { section in
                Section(section.0) {
                    ForEach(section.1, id: \.0) { row in HStack { Text(row.0).font(.callout); Spacer(); row.1.pill } }
                }
            }
        }
        .aphScreen("Feature Report")
    }
}
