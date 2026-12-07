import SwiftUI
import WebKit
import Combine

struct WebContainer: UIViewRepresentable {
    @ObservedObject var tab: BrowserTab
    func makeUIView(context: Context) -> UIView { UIView() }
    func updateUIView(_ v: UIView, context: Context) {
        if tab.webView.superview !== v {
            v.subviews.forEach { $0.removeFromSuperview() }
            tab.webView.frame = v.bounds
            tab.webView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            v.addSubview(tab.webView)
        }
    }
}

/// APHRODITE MOBILE BROWSER
struct BrowserView: View {
    @EnvironmentObject var browser: BrowserModel
    @EnvironmentObject var settings: AppSettings
    @EnvironmentObject var router: AppRouter
    @State private var address = ""
    @FocusState private var addressFocused: Bool
    @State private var showTabs = false
    @State private var showMenu = false
    @State private var showJarvis = false
    @State private var fullScreen = false

    var body: some View {
        VStack(spacing: 0) {
            if !fullScreen { addressBar }
            if let tab = browser.current {
                TabContent(tab: tab, fullScreen: $fullScreen)
            }
            if !fullScreen { toolbar }
        }
        .background(AphroditeBackground())
        .onAppear { browser.offline = settings.strictOfflineMode; browser.searchEngine = settings.searchEngine }
        .onChange(of: settings.strictOfflineMode) { v in browser.offline = v }
        .sheet(isPresented: $showTabs) { TabsSheet() }
        .sheet(isPresented: $showMenu) { BrowserMenuSheet() }
        .sheet(isPresented: $showJarvis) {
            NavigationStack {
                JarvisChatView(department: .browser, pageContext: pageContextProvider)
                    .aphScreen("J.A.R.V.I.S. — Browser")
            }
            .presentationDetents([.medium, .large])
        }
        .alert("Browser", isPresented: Binding(get: { browser.message != nil }, set: { if !$0 { browser.message = nil } })) {
            Button("OK") { browser.message = nil }
        } message: { Text(browser.message ?? "") }
    }

    private var pageContextProvider: () async -> String? {
        { [weak tab = browser.current] in
            guard let tab, !tab.showsHome else { return nil }
            let text = try? await tab.webView.evaluateJavaScript("document.body ? document.body.innerText.slice(0, 6000) : ''") as? String
            return "Page title: \(tab.title)\nURL: \(tab.urlString)\n\n\(text ?? "")"
        }
    }

    private var addressBar: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                if browser.privateMode { Image(systemName: "eye.slash.fill").foregroundStyle(Theme.pink) }
                TextField("Search or enter website", text: $address)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.webSearch)
                    .submitLabel(.go)
                    .focused($addressFocused)
                    .onSubmit { browser.go(address); addressFocused = false }
                    .padding(.horizontal, 12).padding(.vertical, 9)
                    .background(Color.white.opacity(0.08), in: Capsule())
                if let t = browser.current, t.isLoading {
                    Button { t.webView.stopLoading() } label: { Image(systemName: "xmark") }
                } else {
                    Button { browser.current?.webView.reload() } label: { Image(systemName: "arrow.clockwise") }
                }
            }
            .padding(.horizontal, 12).padding(.vertical, 8)
            if let t = browser.current, t.isLoading {
                ProgressView(value: t.progress).tint(Theme.roseGold).frame(height: 2)
            }
        }
        .background(Theme.burgundyDeep.opacity(0.95))
        .onReceive(browser.current?.$urlString.eraseToAnyPublisher() ?? Empty().eraseToAnyPublisher()) { u in
            if !addressFocused { address = u }
        }
    }

    private var toolbar: some View {
        HStack {
            Button { browser.current?.webView.goBack() } label: { Image(systemName: "chevron.backward") }
                .disabled(!(browser.current?.canGoBack ?? false))
            Spacer()
            Button { browser.current?.webView.goForward() } label: { Image(systemName: "chevron.forward") }
                .disabled(!(browser.current?.canGoForward ?? false))
            Spacer()
            Button { browser.current?.showsHome = true; address = "" } label: { Image(systemName: "house") }
            Spacer()
            Button { router.showMirror = true } label: { MirrorIcon(size: 26) }
            Spacer()
            Button { router.tab = .connect } label: { Image(systemName: "phone.badge.waveform") }
            Spacer()
            Button { showJarvis = true } label: { Image(systemName: "sparkles") }
            Spacer()
            Button { showTabs = true } label: {
                Text("\(browser.tabs.count)").font(.caption.weight(.bold)).frame(width: 24, height: 24)
                    .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(lineWidth: 1.5))
            }
            Spacer()
            Button { showMenu = true } label: { Image(systemName: "ellipsis.circle") }
        }
        .font(.title3)
        .padding(.horizontal, 18).padding(.vertical, 10)
        .background(Theme.burgundyDeep.opacity(0.95))
        .foregroundStyle(Theme.roseGoldLight)
    }
}

private struct TabContent: View {
    @ObservedObject var tab: BrowserTab
    @Binding var fullScreen: Bool
    var body: some View {
        ZStack(alignment: .topTrailing) {
            if tab.showsHome {
                BrowserHome(tab: tab)
            } else {
                WebContainer(tab: tab)
                    .ignoresSafeArea(edges: fullScreen ? .all : [])
            }
            if !tab.showsHome {
                Button { withAnimation { fullScreen.toggle() } } label: {
                    Image(systemName: fullScreen ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
                        .padding(8).background(.ultraThinMaterial, in: Circle())
                }
                .padding(10)
            }
        }
    }
}

private struct BrowserHome: View {
    @EnvironmentObject var browser: BrowserModel
    let tab: BrowserTab
    private let columns = [GridItem(.adaptive(minimum: 76), spacing: 14)]
    var body: some View {
        ScrollView {
            VStack(spacing: 22) {
                VStack(spacing: 6) {
                    MirrorIcon(size: 54)
                    Text("Aphrodite Browser").font(Theme.title(24)).foregroundStyle(Theme.roseGoldLight)
                    Text(browser.privateMode ? "Private tab — nothing is stored" : "Normal website functionality. No native bridge is exposed to websites.")
                        .font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
                }
                .padding(.top, 20)
                SectionTitle(text: "Shortcuts")
                LazyVGrid(columns: columns, spacing: 16) {
                    ForEach(SiteShortcut.all) { s in
                        Button { if let u = URL(string: s.url) { tab.load(u) } } label: {
                            VStack(spacing: 6) {
                                Image(systemName: s.symbol).font(.title2).frame(width: 54, height: 54)
                                    .background(Theme.roseGradient.opacity(0.9), in: RoundedRectangle(cornerRadius: 16))
                                    .foregroundStyle(Theme.burgundyDeep)
                                Text(s.name).font(.caption).foregroundStyle(.white)
                            }
                        }
                    }
                }
                if !browser.bookmarks.isEmpty {
                    SectionTitle(text: "Bookmarks")
                    ForEach(browser.bookmarks) { b in
                        Button { if let u = URL(string: b.url) { tab.load(u) } } label: {
                            HStack { Image(systemName: "bookmark.fill").foregroundStyle(Theme.roseGold); Text(b.title); Spacer() }
                                .foregroundStyle(.white)
                        }
                        .aphCard(padding: 12)
                    }
                }
            }
            .padding()
        }
    }
}

private struct TabsSheet: View {
    @EnvironmentObject var browser: BrowserModel
    @Environment(\.dismiss) var dismiss
    var body: some View {
        NavigationStack {
            List {
                ForEach(browser.tabs) { t in
                    HStack {
                        Image(systemName: t.isPrivate ? "eye.slash" : "globe")
                        VStack(alignment: .leading) {
                            Text(t.showsHome ? "Home" : t.title).lineLimit(1)
                            Text(t.urlString).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                        }
                        Spacer()
                        if t.id == browser.selectedID { Image(systemName: "checkmark").foregroundStyle(Theme.roseGold) }
                    }
                    .contentShape(Rectangle())
                    .onTapGesture { browser.selectedID = t.id; dismiss() }
                    .swipeActions { Button("Close", role: .destructive) { browser.close(t) } }
                }
            }
            .navigationTitle("Tabs")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Toggle(isOn: $browser.privateMode) { Label("Private", systemImage: "eye.slash") }.toggleStyle(.button)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button { browser.newTab(); dismiss() } label: { Image(systemName: "plus") }
                }
            }
        }
    }
}

private struct BrowserMenuSheet: View {
    @EnvironmentObject var browser: BrowserModel
    @Environment(\.dismiss) var dismiss
    @State private var cookies: [HTTPCookie] = []
    @State private var newProfile = ""

    var body: some View {
        NavigationStack {
            List {
                if let t = browser.current, !t.showsHome {
                    Section("This page") {
                        Button(browser.isBookmarked(t.urlString) ? "Remove bookmark" : "Add bookmark") {
                            browser.toggleBookmark(title: t.title, url: t.urlString)
                        }
                        if let u = URL(string: t.urlString) { ShareLink("Share page", item: u) }
                        if let host = URL(string: t.urlString)?.host {
                            Picker("Camera & mic for \(host)", selection: Binding(get: { browser.permission(for: host) },
                                                                                set: { browser.setPermission($0, for: host) })) {
                                ForEach(SitePermission.allCases) { Text($0.title).tag($0) }
                            }
                        }
                    }
                }
                Section("Library") {
                    NavigationLink("Bookmarks") { BookmarksList() }
                    NavigationLink("History") { HistoryList() }
                    NavigationLink("Downloads (\(browser.downloads.count))") { DownloadsList() }
                }
                Section("Creator browser profiles") {
                    Text("Each profile has its own isolated cookies and website data, for legitimately operating separate accounts.")
                        .font(.caption).foregroundStyle(.secondary)
                    Picker("Active profile for new tabs", selection: $browser.activeProfileID) {
                        Text("Default").tag(UUID?.none)
                        ForEach(browser.profiles) { Text($0.name).tag(UUID?.some($0.id)) }
                    }
                    ForEach(browser.profiles) { p in
                        Text(p.name).swipeActions { Button("Delete", role: .destructive) { browser.removeProfile(p) } }
                    }
                    HStack {
                        TextField("New profile name", text: $newProfile)
                        Button("Add") { guard !newProfile.isEmpty else { return }; browser.addProfile(newProfile); newProfile = "" }
                    }
                }
                Section("Privacy") {
                    Toggle("Private browsing for new tabs", isOn: $browser.privateMode)
                    NavigationLink("Site permissions") { PermissionsList() }
                    NavigationLink("Cookies (\(cookies.count))") { CookieList(cookies: $cookies) }
                    Button("Clear history", role: .destructive) { browser.clearHistory() }
                    Button("Clear all website data", role: .destructive) { browser.clearAllWebsiteData(); cookies = [] }
                }
            }
            .navigationTitle("Browser")
            .toolbar { Button("Done") { dismiss() } }
            .onAppear { browser.cookies { cookies = $0 } }
        }
    }
}

private struct BookmarksList: View {
    @EnvironmentObject var browser: BrowserModel
    var body: some View {
        List {
            ForEach(browser.bookmarks) { b in
                Button { browser.open(b.url) } label: { VStack(alignment: .leading) { Text(b.title); Text(b.url).font(.caption2).foregroundStyle(.secondary) } }
            }
            .onDelete { browser.bookmarks.remove(atOffsets: $0); browser.saveBookmarks() }
            .onMove { browser.bookmarks.move(fromOffsets: $0, toOffset: $1); browser.saveBookmarks() }
        }
        .toolbar { EditButton() }
        .navigationTitle("Bookmarks")
    }
}

private struct HistoryList: View {
    @EnvironmentObject var browser: BrowserModel
    @State private var query = ""
    var body: some View {
        List(browser.history.filter { query.isEmpty || $0.title.localizedCaseInsensitiveContains(query) || $0.url.localizedCaseInsensitiveContains(query) }) { h in
            Button { browser.open(h.url) } label: {
                VStack(alignment: .leading) {
                    Text(h.title).lineLimit(1)
                    Text("\(h.url) • \(h.date.formatted(date: .abbreviated, time: .shortened))").font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                }
            }
        }
        .searchable(text: $query)
        .navigationTitle("History")
    }
}

private struct DownloadsList: View {
    @EnvironmentObject var browser: BrowserModel
    var body: some View {
        List(browser.downloads) { d in
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(d.fileName).lineLimit(1)
                    Spacer()
                    if d.finished, let u = d.destination { ShareLink(item: u) { Image(systemName: "square.and.arrow.up") } }
                }
                if let e = d.error { Text(e).font(.caption).foregroundStyle(Theme.danger) }
                else if !d.finished { ProgressView(value: d.progress).tint(Theme.roseGold) }
                else { Text("Saved to Files › Aphrodite › Downloads").font(.caption2).foregroundStyle(.secondary) }
            }
        }
        .overlay { if browser.downloads.isEmpty { Text("No downloads this session").foregroundStyle(.secondary) } }
        .navigationTitle("Downloads")
    }
}

private struct PermissionsList: View {
    @EnvironmentObject var browser: BrowserModel
    var body: some View {
        List {
            ForEach(browser.permissions.keys.sorted(), id: \.self) { host in
                Picker(host, selection: Binding(get: { browser.permission(for: host) }, set: { browser.setPermission($0, for: host) })) {
                    ForEach(SitePermission.allCases) { Text($0.title).tag($0) }
                }
            }
        }
        .overlay { if browser.permissions.isEmpty { Text("No site-specific permissions").foregroundStyle(.secondary) } }
        .navigationTitle("Site Permissions")
    }
}

private struct CookieList: View {
    @EnvironmentObject var browser: BrowserModel
    @Binding var cookies: [HTTPCookie]
    var body: some View {
        let domains = Dictionary(grouping: cookies, by: { $0.domain })
        List {
            ForEach(domains.keys.sorted(), id: \.self) { d in
                HStack { Text(d); Spacer(); Text("\(domains[d]?.count ?? 0)").foregroundStyle(.secondary) }
                    .swipeActions {
                        Button("Delete", role: .destructive) {
                            browser.deleteCookies(domain: d.trimmingCharacters(in: CharacterSet(charactersIn: ".")))
                            cookies.removeAll { $0.domain == d }
                        }
                    }
            }
        }
        .navigationTitle("Cookies")
    }
}
