import Foundation
import UserNotifications
import UIKit

/// APHRODITE CONNECT — secondary phone numbers through an authorised provider.
/// Mode A (implemented): foreground inbox polling via the provider's documented REST API.
/// Mode B (requires external infrastructure): push via your own webhook server + APNs.
@MainActor
final class ConnectStore: ObservableObject {
    @Published private(set) var connected = false
    @Published private(set) var accountName = ""
    @Published private(set) var accountStatus = ""
    @Published private(set) var numbers: [ProviderNumber] = []
    @Published private(set) var messages: [String: [SMSMessage]] = [:]   // keyed by phone number
    @Published var selectedNumber: String?
    @Published private(set) var lastRefresh: Date?
    @Published var error: String?
    @Published private(set) var refreshing = false
    @Published var offline = false { didSet { if offline { stopPolling() } } }
    @Published var developerTestMode = false

    private var timer: Timer?
    private let cacheURL = Storage.connect.appendingPathComponent("inbox.json")
    private let numbersURL = Storage.connect.appendingPathComponent("numbers.json")
    private var seenIDs = Set<String>()
    var showPreviews = false
    var showCodesOnLockScreen = false

    static let pollInterval: TimeInterval = 20

    init() {
        messages = Storage.load([String: [SMSMessage]].self, from: cacheURL) ?? [:]
        numbers = Storage.load([ProviderNumber].self, from: numbersURL) ?? []
        seenIDs = Set(messages.values.flatMap { $0.map(\.id) })
        connected = client != nil
        selectedNumber = numbers.first?.phoneNumber
    }

    var client: TwilioClient? {
        guard let a = Keychain.get("twilio.accountSID"), let k = Keychain.get("twilio.keySID"), let s = Keychain.get("twilio.keySecret"),
              !a.isEmpty, !k.isEmpty, !s.isEmpty else { return nil }
        return TwilioClient(accountSID: a, keySID: k, keySecret: s)
    }

    var unreadCount: Int { messages.values.flatMap { $0 }.filter { !$0.read }.count }

    func inbox(for number: String?) -> [SMSMessage] {
        guard let number else { return [] }
        return (messages[number] ?? []).sorted { $0.date > $1.date }
    }

    // MARK: Account

    func connect(accountSID: String, keySID: String, keySecret: String) async {
        guard !offline else { error = ProviderError.offline.localizedDescription; return }
        let trial = TwilioClient(accountSID: accountSID.trimmingCharacters(in: .whitespaces),
                                 keySID: keySID.trimmingCharacters(in: .whitespaces),
                                 keySecret: keySecret.trimmingCharacters(in: .whitespaces))
        do {
            let st = try await trial.accountStatus()
            Keychain.set(trial.accountSID, for: "twilio.accountSID")
            Keychain.set(trial.keySID, for: "twilio.keySID")
            Keychain.set(trial.keySecret, for: "twilio.keySecret")
            accountName = st.name; accountStatus = st.status
            connected = true
            error = nil
            await refresh()
            startPolling()
        } catch {
            self.error = error.localizedDescription
        }
    }

    func disconnect() {
        stopPolling()
        ["twilio.accountSID", "twilio.keySID", "twilio.keySecret"].forEach { Keychain.delete($0) }
        connected = false
        numbers = []; messages = messages.filter { $0.value.contains { $0.isTest } }
        accountName = ""; accountStatus = ""
        try? FileManager.default.removeItem(at: cacheURL)
        try? FileManager.default.removeItem(at: numbersURL)
    }

    // MARK: Inbox (Mode A)

    func startPolling() {
        stopPolling()
        guard connected, !offline else { return }
        timer = Timer.scheduledTimer(withTimeInterval: ConnectStore.pollInterval, repeats: true) { [weak self] _ in
            Task { @MainActor in await self?.refresh() }
        }
    }

    func stopPolling() { timer?.invalidate(); timer = nil }

    func refresh() async {
        guard !offline else { error = ProviderError.offline.localizedDescription; return }
        guard let client, !refreshing else { return }
        refreshing = true
        defer { refreshing = false }
        do {
            if accountName.isEmpty, let st = try? await client.accountStatus() { accountName = st.name; accountStatus = st.status }
            numbers = try await client.numbers()
            try? Storage.save(numbers, to: numbersURL)
            if selectedNumber == nil || !numbers.contains(where: { $0.phoneNumber == selectedNumber }) { selectedNumber = numbers.first?.phoneNumber }
            var newOnes: [SMSMessage] = []
            for n in numbers where n.sms {
                let fetched = try await client.messages(to: n.phoneNumber)
                var existing = messages[n.phoneNumber] ?? []
                let readIDs = Set(existing.filter(\.read).map(\.id))
                let tests = existing.filter(\.isTest)
                existing = fetched.map { var m = $0; m.read = readIDs.contains(m.id); return m } + tests
                for m in fetched where !seenIDs.contains(m.id) { newOnes.append(m); seenIDs.insert(m.id) }
                messages[n.phoneNumber] = existing
            }
            lastRefresh = Date()
            error = nil
            persist()
            if !newOnes.isEmpty && lastRefreshHadData { notify(newOnes) }
            lastRefreshHadData = true
        } catch {
            self.error = error.localizedDescription
        }
    }
    private var lastRefreshHadData = false

    private func persist() { try? Storage.save(messages, to: cacheURL) }

    func markRead(_ m: SMSMessage) {
        guard var list = messages[m.to], let i = list.firstIndex(where: { $0.id == m.id }) else { return }
        list[i].read = true; messages[m.to] = list; persist()
    }

    func delete(_ m: SMSMessage) async {
        if !m.isTest {
            guard let client else { return }
            do { try await client.deleteMessage(m.id) } catch { self.error = error.localizedDescription; return }
        }
        messages[m.to]?.removeAll { $0.id == m.id }
        persist()
    }

    /// Copies a code with a 2-minute expiry, local-only (no Universal Clipboard).
    func copy(_ text: String) {
        UIPasteboard.general.setItems([["public.utf8-plain-text": text]],
                                      options: [.expirationDate: Date().addingTimeInterval(120), .localOnly: true])
    }

    // MARK: Number management

    func search(country: String, areaCode: String) async -> [AvailableNumber] {
        guard let client, !offline else { return [] }
        do { return try await client.searchAvailable(country: country, areaCode: areaCode) }
        catch { self.error = error.localizedDescription; return [] }
    }

    func price(country: String) async -> [NumberPrice] {
        guard let client, !offline else { return [] }
        do { return try await client.pricing(country: country) }
        catch { self.error = error.localizedDescription; return [] }
    }

    func purchase(_ n: AvailableNumber) async -> Bool {
        guard let client, !offline else { return false }
        do { _ = try await client.purchase(n.phoneNumber); await refresh(); return true }
        catch { self.error = error.localizedDescription; return false }
    }

    func release(_ n: ProviderNumber) async {
        guard let client, !offline else { return }
        do { try await client.release(n.id); messages[n.phoneNumber] = nil; await refresh() }
        catch { self.error = error.localizedDescription }
    }

    // MARK: Development test messages (clearly labelled, never presented as real SMS)

    func addTestMessage() {
        let to = selectedNumber ?? "TEST-NUMBER"
        let code = String(format: "%06d", Int.random(in: 0...999_999))
        let m = SMSMessage(id: "TEST-\(UUID().uuidString)", from: "APHRODITE TEST", to: to,
                           body: "[TEST MESSAGE — NOT A REAL SMS] Your Aphrodite test code is \(code).",
                           date: Date(), direction: "inbound", status: "test", isTest: true)
        messages[to, default: []].append(m)
        if selectedNumber == nil { selectedNumber = to }
        persist()
        notify([m])
    }

    // MARK: Notifications

    static func requestNotificationPermission() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .badge, .sound]) { _, _ in }
    }

    /// Verification codes are hidden from lock-screen notifications by default.
    private func notify(_ list: [SMSMessage]) {
        for m in list.prefix(3) {
            let c = UNMutableNotificationContent()
            c.title = m.isTest ? "TEST message (not real SMS)" : "New SMS to \(m.to)"
            if showPreviews {
                var body = m.body
                if !showCodesOnLockScreen, let code = CodeExtractor.extract(body) { body = body.replacingOccurrences(of: code, with: "••••••") }
                c.body = "From \(m.from): \(body)"
            } else {
                c.body = "Open Aphrodite to read it."
            }
            c.threadIdentifier = "sms-\(m.to)"
            c.sound = .default
            UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: m.id, content: c, trigger: nil))
        }
    }
}
