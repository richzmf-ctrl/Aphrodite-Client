import SwiftUI
import PhotosUI
import Vision
import UserNotifications

/// Local red-flag detector for scam awareness (unit-tested).
enum ScamDetector {
    struct Flag: Identifiable { let id = UUID(); let title: String; let detail: String }
    static func analyze(_ text: String) -> [Flag] {
        let t = text.lowercased()
        var flags: [Flag] = []
        func has(_ words: [String]) -> Bool { words.contains { t.contains($0) } }
        if has(["gift card", "itunes card", "steam card", "google play card"]) { flags.append(.init(title: "Gift card request", detail: "Requests for gift cards are a classic scam pattern.")) }
        if has(["bitcoin", "crypto", "usdt", "investment opportunity", "trading platform", "forex"]) { flags.append(.init(title: "Crypto / investment pitch", detail: "Romance-investment ('pig butchering') scams start with crypto or trading tips.")) }
        if has(["wire", "western union", "moneygram", "send money", "cash app", "venmo me", "zelle", "paypal me", "loan"]) { flags.append(.init(title: "Money request", detail: "Never send money to someone you haven't met in person.")) }
        if has(["verification code", "send me the code", "the code you got", "6-digit", "6 digit"]) { flags.append(.init(title: "Asks for a verification code", detail: "Sharing a code can let someone take over your accounts.")) }
        if has(["whatsapp", "telegram", "hangouts", "move to", "text me at", "kik"]) { flags.append(.init(title: "Moving off-platform quickly", detail: "Scammers move chats off the app to avoid moderation.")) }
        if has(["military", "deployed", "oil rig", "offshore", "un doctor", "peacekeeping"]) { flags.append(.init(title: "Unverifiable remote job story", detail: "Common cover stories for avoiding video calls and meetings.")) }
        if has(["emergency", "hospital", "customs", "stuck at the airport", "urgent"]) && has(["money", "pay", "fee", "$"]) { flags.append(.init(title: "Urgent financial emergency", detail: "Manufactured urgency + money is a strong warning sign.")) }
        if has(["verify you", "verification link", "click this link", "id check", "safety verification"]) { flags.append(.init(title: "Fake 'verification' link", detail: "Dating apps never ask you to verify via a stranger's link.")) }
        return flags
    }
}

struct DatingNote: Codable, Identifiable, Hashable {
    var id = UUID()
    var title: String
    var body: String
    var date = Date()
}

struct DatingAssistantView: View {
    @EnvironmentObject var jarvis: JarvisEngine
    @EnvironmentObject var router: AppRouter
    @EnvironmentObject var browser: BrowserModel
    @State private var tool = 0

    var body: some View {
        VStack(spacing: 0) {
            Picker("Tool", selection: $tool) {
                Text("Profile").tag(0); Text("Messages").tag(1); Text("Practice").tag(2)
                Text("Dates").tag(3); Text("Safety").tag(4)
            }
            .pickerStyle(.segmented).padding()
            switch tool {
            case 0: ProfileCoach()
            case 1: MessageIdeas()
            case 2: JarvisChatView(department: .dating)
            case 3: DatePlanner()
            default: SafetyCheck()
            }
        }
        .aphScreen("Dating Assistant")
        .toolbar {
            Button {
                browser.open("https://tinder.com"); router.tab = .browser
            } label: { Label("Tinder", systemImage: "flame.fill") }
        }
    }
}

private struct GeneratedBox: View {
    let text: String
    var body: some View {
        if !text.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text(text).textSelection(.enabled).font(.callout)
                HStack {
                    Button("Copy") { UIPasteboard.general.string = text }
                    Spacer()
                    Text("You decide what to send.").font(.caption2).foregroundStyle(.secondary)
                }
            }
            .aphCard()
        }
    }
}

private struct ProfileCoach: View {
    @EnvironmentObject var jarvis: JarvisEngine
    @State private var about = ""
    @State private var vibe = "Warm & witty"
    @State private var output = ""
    @State private var working = false
    @State private var picks: [PhotosPickerItem] = []
    @State private var ranked: [(UIImage, Float, String)] = []

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                SectionTitle(text: "Bio writer (authentic you)")
                TextField("A few true facts about you, interests, what you're looking for…", text: $about, axis: .vertical)
                    .lineLimit(3...6).padding(10).background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 12))
                Picker("Tone", selection: $vibe) { ForEach(["Warm & witty", "Confident", "Playful", "Thoughtful", "Minimal"], id: \.self) { Text($0) } }
                Button(working ? "Writing…" : "Write 3 bio options") {
                    working = true
                    Task {
                        output = await jarvis.generate("Write three short, honest dating-profile bios (each under 300 characters) in a \(vibe) tone, based only on these true facts: \(about). Don't invent facts.", department: .dating)
                        working = false
                    }
                }
                .buttonStyle(RoseButtonStyle()).disabled(about.isEmpty || working)
                GeneratedBox(text: output)

                SectionTitle(text: "Photo selection (on-device)")
                PhotosPicker(selection: $picks, maxSelectionCount: 12, matching: .images) { Label("Choose photos to rank", systemImage: "photo.stack") }
                ForEach(Array(ranked.enumerated()), id: \.offset) { i, r in
                    HStack {
                        Image(uiImage: r.0).resizable().scaledToFill().frame(width: 70, height: 90).clipShape(RoundedRectangle(cornerRadius: 10))
                        VStack(alignment: .leading) {
                            Text("#\(i + 1) • score \(Int(r.1 * 100))").font(.headline)
                            Text(r.2).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                Text("Ranking uses Vision face capture quality, face count and exposure. Photos never leave your iPhone.").font(.caption2).foregroundStyle(.secondary)
            }
            .padding()
        }
        .onChange(of: picks) { items in
            Task {
                var out: [(UIImage, Float, String)] = []
                for it in items {
                    if let d = try? await it.loadTransferable(type: Data.self), let img = UIImage(data: d)?.resized(maxDimension: 1200) {
                        let (score, note) = PhotoRanker.score(img)
                        out.append((img, score, note))
                    }
                }
                ranked = out.sorted { $0.1 > $1.1 }
            }
        }
    }
}

enum PhotoRanker {
    static func score(_ img: UIImage) -> (Float, String) {
        guard let cg = img.normalizedUp().cgImage else { return (0, "Unreadable") }
        let faces = VNDetectFaceCaptureQualityRequest()
        try? VNImageRequestHandler(cgImage: cg, options: [:]).perform([faces])
        let results = faces.results ?? []
        let quality = results.compactMap { $0.faceCaptureQuality }.max() ?? 0
        var score = quality
        var notes: [String] = []
        switch results.count {
        case 0: score *= 0.3; notes.append("no clear face")
        case 1: score += 0.15; notes.append("solo shot")
        default: score -= 0.1; notes.append("\(results.count) faces — group photos make you harder to identify")
        }
        let lum = averageLuminance(cg)
        if lum < 0.25 { score -= 0.1; notes.append("dark") } else if lum > 0.85 { score -= 0.05; notes.append("overexposed") } else { notes.append("good exposure") }
        notes.append(String(format: "face quality %.2f", quality))
        return (max(0, min(1, score)), notes.joined(separator: " • "))
    }

    static func averageLuminance(_ cg: CGImage) -> Float {
        let ci = CIImage(cgImage: cg)
        let f = CIFilter(name: "CIAreaAverage", parameters: [kCIInputImageKey: ci, kCIInputExtentKey: CIVector(cgRect: ci.extent)])
        guard let out = f?.outputImage else { return 0.5 }
        var px = [UInt8](repeating: 0, count: 4)
        CIContext().render(out, toBitmap: &px, rowBytes: 4, bounds: CGRect(x: 0, y: 0, width: 1, height: 1), format: .RGBA8, colorSpace: nil)
        return (0.299 * Float(px[0]) + 0.587 * Float(px[1]) + 0.114 * Float(px[2])) / 255
    }
}

private struct MessageIdeas: View {
    @EnvironmentObject var jarvis: JarvisEngine
    @State private var theirProfile = ""
    @State private var conversation = ""
    @State private var output = ""
    @State private var working = false
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                SectionTitle(text: "Openers & replies")
                TextField("What's on their profile? (interests, prompts)", text: $theirProfile, axis: .vertical)
                    .lineLimit(2...5).padding(10).background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 12))
                TextField("Paste the conversation so far (optional)", text: $conversation, axis: .vertical)
                    .lineLimit(2...8).padding(10).background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 12))
                HStack {
                    Button("Suggest openers") { run("Suggest 4 friendly, specific, respectful dating-app openers referencing: \(theirProfile). Keep each under 140 characters.") }
                    Button("Suggest replies") { run("Here is a dating-app conversation:\n\(conversation)\nSuggest 3 natural, respectful next replies with light flirting where appropriate. Don't pressure.") }
                        .disabled(conversation.isEmpty)
                }
                .buttonStyle(RoseButtonStyle(prominent: false)).disabled(working)
                if working { ProgressView() }
                GeneratedBox(text: output)
            }
            .padding()
        }
    }
    private func run(_ prompt: String) { working = true; Task { output = await jarvis.generate(prompt, department: .dating); working = false } }
}

private struct DatePlanner: View {
    @EnvironmentObject var jarvis: JarvisEngine
    @State private var details = ""
    @State private var output = ""
    @State private var working = false
    @State private var notes: [DatingNote] = Storage.load([DatingNote].self, from: Storage.dir("Dating").appendingPathComponent("notes.json")) ?? []
    @State private var noteTitle = ""
    @State private var noteBody = ""
    @State private var reminderDate = Date().addingTimeInterval(3600 * 24)
    @State private var reminderText = ""
    @State private var reminderStatus: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                SectionTitle(text: "Date ideas")
                TextField("City, budget, shared interests, first or later date…", text: $details, axis: .vertical)
                    .lineLimit(2...4).padding(10).background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 12))
                Button("Plan a date") {
                    working = true
                    Task { output = await jarvis.generate("Suggest 3 safe, fun date plans (public places for early dates) given: \(details). Include a backup idea and a rough budget.", department: .dating); working = false }
                }.buttonStyle(RoseButtonStyle()).disabled(details.isEmpty || working)
                GeneratedBox(text: output)

                SectionTitle(text: "Local reminders")
                DatePicker("When", selection: $reminderDate).datePickerStyle(.compact)
                TextField("Reminder (e.g. Coffee with Sam at 6)", text: $reminderText)
                Button("Schedule reminder") { schedule() }.disabled(reminderText.isEmpty)
                if let reminderStatus { Text(reminderStatus).font(.caption) }

                SectionTitle(text: "Relationship notes (private, encrypted)")
                TextField("Title", text: $noteTitle)
                TextField("Note", text: $noteBody, axis: .vertical).lineLimit(2...5)
                Button("Save note") {
                    notes.insert(DatingNote(title: noteTitle, body: noteBody), at: 0); noteTitle = ""; noteBody = ""; saveNotes()
                }.disabled(noteTitle.isEmpty)
                ForEach(notes) { n in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack { Text(n.title).font(.headline); Spacer()
                            Button(role: .destructive) { notes.removeAll { $0.id == n.id }; saveNotes() } label: { Image(systemName: "trash") } }
                        Text(n.body).font(.callout)
                        Text(n.date.formatted(date: .abbreviated, time: .shortened)).font(.caption2).foregroundStyle(.secondary)
                    }
                    .aphCard(padding: 12)
                }
            }
            .padding()
        }
    }

    private func saveNotes() { try? Storage.save(notes, to: Storage.dir("Dating").appendingPathComponent("notes.json")) }

    private func schedule() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { ok, _ in
            guard ok else { DispatchQueue.main.async { reminderStatus = "Notifications not allowed" }; return }
            let c = UNMutableNotificationContent(); c.title = "Aphrodite reminder"; c.body = reminderText; c.sound = .default
            let comps = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: reminderDate)
            let req = UNNotificationRequest(identifier: UUID().uuidString, content: c, trigger: UNCalendarNotificationTrigger(dateMatching: comps, repeats: false))
            UNUserNotificationCenter.current().add(req) { err in
                DispatchQueue.main.async { reminderStatus = err?.localizedDescription ?? "Reminder scheduled (local only)"; reminderText = "" }
            }
        }
    }
}

private struct SafetyCheck: View {
    @EnvironmentObject var jarvis: JarvisEngine
    @State private var text = ""
    @State private var flags: [ScamDetector.Flag] = []
    @State private var checked = false
    @State private var advice = ""
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                SectionTitle(text: "Scam check")
                TextField("Paste a message you received", text: $text, axis: .vertical)
                    .lineLimit(3...8).padding(10).background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 12))
                HStack {
                    Button("Check locally") { flags = ScamDetector.analyze(text); checked = true }.buttonStyle(RoseButtonStyle())
                    Button("Ask J.A.R.V.I.S.") { Task { advice = await jarvis.generate("Assess this dating-app message for romance-scam warning signs and suggest a safe response:\n\(text)", department: .dating) } }
                        .buttonStyle(RoseButtonStyle(prominent: false))
                }
                .disabled(text.isEmpty)
                if checked && flags.isEmpty { Label("No common red flags found — stay alert anyway.", systemImage: "checkmark.shield").foregroundStyle(Theme.success) }
                ForEach(flags) { f in
                    VStack(alignment: .leading) { Label(f.title, systemImage: "exclamationmark.triangle.fill").foregroundStyle(Theme.warning); Text(f.detail).font(.caption) }
                        .aphCard(padding: 12)
                }
                GeneratedBox(text: advice)
                SectionTitle(text: "Ground rules")
                VStack(alignment: .leading, spacing: 6) {
                    Text("• Meet in public, tell a friend where you'll be.")
                    Text("• Video-call before meeting.")
                    Text("• Never send money, gift cards or verification codes.")
                    Text("• Fictional morph profiles stay in private practice — never on real dating accounts.")
                }
                .font(.callout)
            }
            .padding()
        }
    }
}
