import SwiftUI

struct ConnectView: View {
    @EnvironmentObject var connect: ConnectStore
    @EnvironmentObject var settings: AppSettings
    @State private var query = ""
    @State private var showSetup = false
    @State private var showManage = false

    var body: some View {
        List {
            if settings.strictOfflineMode {
                Section {
                    Label("Strict offline mode is on. Virtual numbers and SMS are disabled — nothing is simulated.", systemImage: "wifi.slash")
                        .foregroundStyle(Theme.warning)
                }
                .listRowBackground(Color.black.opacity(0.3))
            }
            statusSection
            if connect.connected || !connect.messages.isEmpty { inboxSection }
            infoSection
        }
        .searchable(text: $query, prompt: "Search messages")
        .refreshable { await connect.refresh() }
        .aphScreen("Aphrodite Connect")
        .toolbar {
            if connect.connected {
                Button { showManage = true } label: { Image(systemName: "number.square") }
            }
        }
        .sheet(isPresented: $showSetup) { ProviderSetupView() }
        .sheet(isPresented: $showManage) { NumberManagementView() }
        .onAppear {
            connect.offline = settings.strictOfflineMode
            connect.developerTestMode = settings.developerTestMode
            connect.showPreviews = settings.showSMSPreviews
            connect.showCodesOnLockScreen = settings.showCodesOnLockScreen
            if connect.connected { Task { await connect.refresh() }; connect.startPolling() }
        }
        .onDisappear { connect.stopPolling() }
        .onChange(of: settings.strictOfflineMode) { v in connect.offline = v }
    }

    private var statusSection: some View {
        Section("Provider") {
            if connect.connected {
                HStack {
                    VStack(alignment: .leading) {
                        Text("Twilio — \(connect.accountName.isEmpty ? "connected" : connect.accountName)").font(.headline)
                        Text("Account status: \(connect.accountStatus.isEmpty ? "—" : connect.accountStatus)").font(.caption).foregroundStyle(.secondary)
                        if let d = connect.lastRefresh { Text("Inbox refreshed \(d.formatted(date: .omitted, time: .standard)) • every \(Int(ConnectStore.pollInterval))s while open").font(.caption2).foregroundStyle(.secondary) }
                    }
                    Spacer()
                    if connect.refreshing { ProgressView() } else { StatusPill(text: "MODE A", kind: .ok) }
                }
                if connect.numbers.isEmpty {
                    Text("No numbers on this account yet. Use Manage numbers (top right) to view prices and provision one.").font(.caption)
                }
                ForEach(connect.numbers) { n in
                    Button { connect.selectedNumber = n.phoneNumber } label: {
                        HStack {
                            Image(systemName: n.phoneNumber == connect.selectedNumber ? "largecircle.fill.circle" : "circle")
                            VStack(alignment: .leading) {
                                Text(n.phoneNumber).font(.body.monospacedDigit())
                                Text("\(n.friendlyName) • owned • \(n.status) • SMS \(n.sms ? "yes" : "no")").font(.caption2).foregroundStyle(.secondary)
                            }
                            Spacer()
                            let unread = connect.inbox(for: n.phoneNumber).filter { !$0.read }.count
                            if unread > 0 { Text("\(unread)").font(.caption.bold()).padding(6).background(Theme.danger, in: Circle()) }
                        }
                    }
                    .foregroundStyle(.white)
                }
                Button("Disconnect account", role: .destructive) { connect.disconnect() }
            } else {
                Text("Connect an existing account with a legitimately provisioned number. Aphrodite never fabricates numbers or messages.")
                    .font(.callout)
                Button("Connect Twilio account") { showSetup = true }
                    .buttonStyle(RoseButtonStyle())
                    .disabled(settings.strictOfflineMode)
            }
            if let e = connect.error { Text(e).font(.caption).foregroundStyle(Theme.danger) }
            if settings.developerTestMode {
                Button("Add labelled TEST message") { connect.addTestMessage() }
            }
        }
        .listRowBackground(Color.black.opacity(0.3))
    }

    private var inboxSection: some View {
        Section("Inbox \(connect.selectedNumber ?? "")") {
            let list = connect.inbox(for: connect.selectedNumber).filter { query.isEmpty || $0.body.localizedCaseInsensitiveContains(query) || $0.from.contains(query) }
            if list.isEmpty { Text("No messages").foregroundStyle(.secondary) }
            ForEach(list) { m in
                NavigationLink { MessageDetail(message: m) } label: { MessageRow(message: m) }
                    .swipeActions {
                        Button("Delete", role: .destructive) { Task { await connect.delete(m) } }
                    }
            }
        }
        .listRowBackground(Color.black.opacity(0.3))
    }

    private var infoSection: some View {
        Section("How notifications work") {
            VStack(alignment: .leading, spacing: 8) {
                Label("Mode A — Foreground inbox (implemented): messages are fetched from the provider's API while Aphrodite is open, with local notifications.", systemImage: "checkmark.circle")
                Label("Mode B — Remote push (requires your infrastructure): a webhook server receiving provider callbacks and sending Apple Push Notifications, plus a push-capable signing certificate. Not active in this build.", systemImage: "server.rack")
                Label("Verification codes are hidden on the lock screen by default. SMS content is never sent to any AI service.", systemImage: "lock")
                Label("Use your number only with services that permit it. Disposable-number rotation and verification bypassing are not supported.", systemImage: "hand.raised")
            }
            .font(.caption)
            NavigationLink("Provider compatibility & costs") { ProviderInfoView() }
        }
        .listRowBackground(Color.black.opacity(0.3))
    }
}

private struct MessageRow: View {
    let message: SMSMessage
    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                if !message.read { Circle().fill(Theme.pink).frame(width: 8, height: 8) }
                Text(message.from).font(.subheadline.weight(.semibold))
                Spacer()
                Text(message.date.formatted(date: .abbreviated, time: .shortened)).font(.caption2).foregroundStyle(.secondary)
            }
            if message.isTest { StatusPill(text: "TEST — NOT A REAL SMS", kind: .warn) }
            Text(message.body).font(.caption).lineLimit(2).foregroundStyle(.secondary)
        }
    }
}

private struct MessageDetail: View {
    @EnvironmentObject var connect: ConnectStore
    let message: SMSMessage
    @State private var copied: String?
    var body: some View {
        List {
            if message.isTest { StatusPill(text: "DEVELOPMENT TEST MESSAGE — NOT A REAL SMS", kind: .warn) }
            LabeledContent("From", value: message.from)
            LabeledContent("To", value: message.to)
            LabeledContent("Received", value: message.date.formatted())
            Text(message.body).textSelection(.enabled)
            if let code = CodeExtractor.extract(message.body) {
                Button { connect.copy(code); copied = "Code copied (clears in 2 min)" } label: {
                    Label("Copy code \(code)", systemImage: "doc.on.doc")
                }
            }
            Button { connect.copy(message.body); copied = "Message copied" } label: { Label("Copy message", systemImage: "text.quote") }
            if let copied { Text(copied).font(.caption).foregroundStyle(Theme.success) }
        }
        .aphScreen("Message")
        .onAppear { connect.markRead(message) }
    }
}

struct ProviderSetupView: View {
    @EnvironmentObject var connect: ConnectStore
    @Environment(\.dismiss) var dismiss
    @State private var account = ""
    @State private var key = ""
    @State private var secret = ""
    @State private var working = false

    var body: some View {
        NavigationStack {
            Form {
                Section("Twilio API Key (scoped)") {
                    TextField("Account SID (AC…)", text: $account).textInputAutocapitalization(.never).autocorrectionDisabled()
                    TextField("API Key SID (SK…)", text: $key).textInputAutocapitalization(.never).autocorrectionDisabled()
                    SecureField("API Key Secret", text: $secret)
                }
                Section {
                    Text("Create a Standard API Key in the Twilio Console (Account › API keys & tokens). Do not use your master Auth Token. Credentials are stored only in this iPhone's Keychain (this device only) and sent only to api.twilio.com.")
                        .font(.caption)
                }
                Section {
                    Button {
                        working = true
                        Task { await connect.connect(accountSID: account, keySID: key, keySecret: secret); working = false; if connect.connected { dismiss() } }
                    } label: { if working { ProgressView() } else { Text("Verify & connect") } }
                    .disabled(account.isEmpty || key.isEmpty || secret.isEmpty || working)
                    if let e = connect.error { Text(e).font(.caption).foregroundStyle(Theme.danger) }
                }
            }
            .navigationTitle("Connect Provider")
            .toolbar { Button("Cancel") { dismiss() } }
        }
    }
}

struct NumberManagementView: View {
    @EnvironmentObject var connect: ConnectStore
    @Environment(\.dismiss) var dismiss
    @State private var country = "US"
    @State private var areaCode = ""
    @State private var results: [AvailableNumber] = []
    @State private var prices: [NumberPrice] = []
    @State private var pending: AvailableNumber?
    @State private var releasing: ProviderNumber?
    @State private var busy = false

    var body: some View {
        NavigationStack {
            Form {
                Section("Owned numbers") {
                    ForEach(connect.numbers) { n in
                        HStack { Text(n.phoneNumber); Spacer(); Button("Release", role: .destructive) { releasing = n } }
                    }
                }
                Section("Find a number") {
                    TextField("Country (ISO, e.g. US)", text: $country).textInputAutocapitalization(.characters)
                    TextField("Area code (optional)", text: $areaCode).keyboardType(.numberPad)
                    Button("Search & show prices") {
                        busy = true
                        Task {
                            prices = await connect.price(country: country)
                            results = await connect.search(country: country, areaCode: areaCode)
                            busy = false
                        }
                    }
                    if busy { ProgressView() }
                }
                if !prices.isEmpty {
                    Section("Monthly price (from provider)") {
                        ForEach(prices, id: \.self) { p in
                            LabeledContent(p.numberType.capitalized, value: "\(p.currentPrice) \(p.unit)/month")
                        }
                    }
                }
                Section("Available") {
                    ForEach(results) { r in
                        Button { pending = r } label: {
                            VStack(alignment: .leading) { Text(r.friendlyName); Text("\(r.locality) \(r.region) • SMS \(r.sms ? "yes" : "no")").font(.caption2) }
                        }
                    }
                }
            }
            .navigationTitle("Manage Numbers")
            .toolbar { Button("Done") { dismiss() } }
            .alert("Purchase number?", isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } })) {
                Button("Buy — billed by provider", role: .destructive) {
                    if let p = pending { Task { _ = await connect.purchase(p) } }
                    pending = nil
                }
                Button("Cancel", role: .cancel) { pending = nil }
            } message: {
                let local = prices.first { $0.numberType == "local" }
                Text("\(pending?.phoneNumber ?? "") will be charged to your provider account\(local.map { " at \($0.currentPrice) \($0.unit)/month" } ?? "") plus per-message fees. This is a real billable service.")
            }
            .alert("Release number?", isPresented: Binding(get: { releasing != nil }, set: { if !$0 { releasing = nil } })) {
                Button("Release", role: .destructive) { if let r = releasing { Task { await connect.release(r) } }; releasing = nil }
                Button("Cancel", role: .cancel) { releasing = nil }
            } message: { Text("\(releasing?.phoneNumber ?? "") will be returned to the provider and its messages will stop arriving.") }
        }
    }
}

struct ProviderInfoView: View {
    var body: some View {
        List {
            Section("Supported") {
                LabeledContent("Twilio", value: "Implemented (REST API, API Keys)")
            }
            Section("Planned / not supported in 0.1.6") {
                Text("Other providers (e.g. Telnyx, Vonage, Plivo) — planned via the same provider interface.")
                Text("Background push (Mode B) — requires your own webhook + APNs server.")
            }
            Section("Costs") {
                Text("Number rental and per-message fees are charged by your provider, not by Aphrodite. Prices shown in Manage Numbers are fetched live from the provider's Pricing API before any purchase.")
            }
            Section("Acceptable use") {
                Text("Some services refuse virtual (VoIP) numbers for verification. Aphrodite does not attempt to bypass those policies.")
            }
        }
        .font(.callout)
        .aphScreen("Provider Info")
    }
}
