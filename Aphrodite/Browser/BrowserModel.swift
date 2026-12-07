import Foundation
import UIKit
import WebKit
import Combine

struct Bookmark: Codable, Identifiable, Hashable {
    var id = UUID()
    var title: String
    var url: String
}

struct HistoryItem: Codable, Identifiable, Hashable {
    var id = UUID()
    var title: String
    var url: String
    var date: Date
}

struct DownloadItem: Identifiable {
    let id = UUID()
    var fileName: String
    var progress: Double = 0
    var destination: URL?
    var finished = false
    var error: String?
}

enum SitePermission: String, Codable, CaseIterable, Identifiable {
    case ask, allow, deny
    var id: String { rawValue }
    var title: String { rawValue.capitalized }
}

/// Separate website-data stores so legitimate creator accounts stay signed in independently.
struct BrowserProfile: Codable, Identifiable, Hashable {
    var id = UUID()
    var name: String
}

struct SiteShortcut: Identifiable {
    let id = UUID()
    let name: String
    let url: String
    let symbol: String
    static let all: [SiteShortcut] = [
        .init(name: "Tinder", url: "https://tinder.com", symbol: "flame.fill"),
        .init(name: "Instagram", url: "https://www.instagram.com", symbol: "camera.circle.fill"),
        .init(name: "TikTok", url: "https://www.tiktok.com", symbol: "music.note"),
        .init(name: "YouTube", url: "https://m.youtube.com", symbol: "play.rectangle.fill"),
        .init(name: "Twitch", url: "https://m.twitch.tv", symbol: "tv.fill"),
        .init(name: "Bumble", url: "https://bumble.com", symbol: "hexagon.fill"),
        .init(name: "Hinge", url: "https://hinge.co", symbol: "heart.circle.fill"),
        .init(name: "Wikipedia", url: "https://en.m.wikipedia.org", symbol: "book.fill")
    ]
}

/// One browser tab. No native bridge or script message handlers are exposed to
/// websites: pages can never reach Aphrodite's native functions.
final class BrowserTab: NSObject, ObservableObject, Identifiable, WKNavigationDelegate, WKUIDelegate, WKDownloadDelegate {
    let id = UUID()
    let isPrivate: Bool
    let profileID: UUID?
    let webView: WKWebView
    @Published var title = "New Tab"
    @Published var urlString = ""
    @Published var canGoBack = false
    @Published var canGoForward = false
    @Published var progress: Double = 0
    @Published var isLoading = false
    @Published var showsHome = true
    weak var model: BrowserModel?
    private var observers: [NSKeyValueObservation] = []

    init(isPrivate: Bool, profileID: UUID?, model: BrowserModel) {
        self.isPrivate = isPrivate
        self.profileID = profileID
        self.model = model
        let config = WKWebViewConfiguration()
        if isPrivate {
            config.websiteDataStore = .nonPersistent()
        } else if let profileID {
            config.websiteDataStore = WKWebsiteDataStore(forIdentifier: profileID)
        } else {
            config.websiteDataStore = .default()
        }
        config.allowsInlineMediaPlayback = true
        config.defaultWebpagePreferences.preferredContentMode = .mobile
        config.preferences.javaScriptCanOpenWindowsAutomatically = false
        webView = WKWebView(frame: .zero, configuration: config)
        super.init()
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.allowsBackForwardNavigationGestures = true
        webView.isInspectable = false
        observers = [
            webView.observe(\.title) { [weak self] wv, _ in DispatchQueue.main.async { self?.title = (wv.title?.isEmpty == false ? wv.title! : self?.title) ?? "" } },
            webView.observe(\.url) { [weak self] wv, _ in DispatchQueue.main.async { self?.urlString = wv.url?.absoluteString ?? "" } },
            webView.observe(\.canGoBack) { [weak self] wv, _ in DispatchQueue.main.async { self?.canGoBack = wv.canGoBack } },
            webView.observe(\.canGoForward) { [weak self] wv, _ in DispatchQueue.main.async { self?.canGoForward = wv.canGoForward } },
            webView.observe(\.estimatedProgress) { [weak self] wv, _ in DispatchQueue.main.async { self?.progress = wv.estimatedProgress } },
            webView.observe(\.isLoading) { [weak self] wv, _ in DispatchQueue.main.async { self?.isLoading = wv.isLoading } }
        ]
    }

    func load(_ url: URL) {
        showsHome = false
        webView.load(URLRequest(url: url))
    }

    // MARK: Navigation

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        if model?.offline == true, let scheme = navigationAction.request.url?.scheme, scheme.hasPrefix("http") {
            decisionHandler(.cancel)
            DispatchQueue.main.async { self.model?.message = "Strict offline mode is on — browsing is disabled." }
            return
        }
        if navigationAction.shouldPerformDownload { decisionHandler(.download); return }
        // Open external app links (tel:, mailto:, app stores) through iOS so the user decides.
        if let url = navigationAction.request.url, let scheme = url.scheme?.lowercased(),
           !["http", "https", "about", "blob", "data", "file"].contains(scheme) {
            decisionHandler(.cancel)
            UIApplication.shared.open(url)
            return
        }
        decisionHandler(.allow)
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationResponse: WKNavigationResponse,
                 decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void) {
        if !navigationResponse.canShowMIMEType { decisionHandler(.download) } else { decisionHandler(.allow) }
    }

    func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) { download.delegate = self }
    func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) { download.delegate = self }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard !isPrivate, let url = webView.url?.absoluteString else { return }
        model?.recordHistory(title: webView.title ?? url, url: url)
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        DispatchQueue.main.async { self.model?.message = error.localizedDescription }
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        let ns = error as NSError
        if ns.code == NSURLErrorCancelled { return }
        DispatchQueue.main.async { self.model?.message = error.localizedDescription }
    }

    // target=_blank → open in the same tab
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if navigationAction.targetFrame == nil { webView.load(navigationAction.request) }
        return nil
    }

    // Website camera/microphone permission per site.
    func webView(_ webView: WKWebView, requestMediaCapturePermissionFor origin: WKSecurityOrigin, initiatedByFrame frame: WKFrameInfo,
                 type: WKMediaCaptureType, decisionHandler: @escaping (WKPermissionDecision) -> Void) {
        switch model?.permission(for: origin.host) ?? .ask {
        case .ask: decisionHandler(.prompt)
        case .allow: decisionHandler(.grant)
        case .deny: decisionHandler(.deny)
        }
    }

    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo,
                 completionHandler: @escaping () -> Void) {
        DispatchQueue.main.async { self.model?.message = message }
        completionHandler()
    }

    // MARK: Downloads

    func download(_ download: WKDownload, decideDestinationUsing response: URLResponse, suggestedFilename: String,
                  completionHandler: @escaping (URL?) -> Void) {
        var dest = Storage.downloads.appendingPathComponent(suggestedFilename)
        var n = 1
        while FileManager.default.fileExists(atPath: dest.path) {
            let base = (suggestedFilename as NSString).deletingPathExtension, ext = (suggestedFilename as NSString).pathExtension
            dest = Storage.downloads.appendingPathComponent("\(base)-\(n)" + (ext.isEmpty ? "" : ".\(ext)")); n += 1
        }
        let item = DownloadItem(fileName: dest.lastPathComponent, destination: dest)
        DispatchQueue.main.async {
            self.model?.downloads.insert(item, at: 0)
            self.model?.track(download, id: item.id)
        }
        completionHandler(dest)
    }

    func downloadDidFinish(_ download: WKDownload) { model?.finish(download, error: nil) }
    func download(_ download: WKDownload, didFailWithError error: Error, resumeData: Data?) { model?.finish(download, error: error.localizedDescription) }
}

final class BrowserModel: ObservableObject {
    @Published var tabs: [BrowserTab] = []
    @Published var selectedID: UUID?
    @Published var bookmarks: [Bookmark] = []
    @Published var history: [HistoryItem] = []
    @Published var downloads: [DownloadItem] = []
    @Published var permissions: [String: SitePermission] = [:]
    @Published var profiles: [BrowserProfile] = []
    @Published var activeProfileID: UUID?
    @Published var privateMode = false
    @Published var message: String?
    var offline = false
    var searchEngine = "https://duckduckgo.com/?q="

    private var downloadMap: [ObjectIdentifier: UUID] = [:]
    private var progressObs: [ObjectIdentifier: NSKeyValueObservation] = [:]
    private let dir = Storage.browser

    init() {
        bookmarks = Storage.load([Bookmark].self, from: dir.appendingPathComponent("bookmarks.json"))
            ?? SiteShortcut.all.prefix(4).map { Bookmark(title: $0.name, url: $0.url) }
        history = Storage.load([HistoryItem].self, from: dir.appendingPathComponent("history.json")) ?? []
        permissions = Storage.load([String: SitePermission].self, from: dir.appendingPathComponent("permissions.json")) ?? [:]
        profiles = Storage.load([BrowserProfile].self, from: dir.appendingPathComponent("profiles.json")) ?? []
        newTab()
    }

    var current: BrowserTab? { tabs.first { $0.id == selectedID } ?? tabs.first }

    @discardableResult
    func newTab(url: URL? = nil) -> BrowserTab {
        let t = BrowserTab(isPrivate: privateMode, profileID: privateMode ? nil : activeProfileID, model: self)
        tabs.append(t)
        selectedID = t.id
        if let url { t.load(url) }
        return t
    }

    func close(_ tab: BrowserTab) {
        tab.webView.stopLoading()
        tabs.removeAll { $0.id == tab.id }
        if tabs.isEmpty { newTab() }
        if selectedID == tab.id { selectedID = tabs.last?.id }
    }

    /// Turns address-bar input into a URL: full URLs, bare domains, or a search.
    static func resolve(_ input: String, searchEngine: String) -> URL? {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        if let u = URL(string: text), let scheme = u.scheme?.lowercased(), ["http", "https"].contains(scheme), u.host != nil { return u }
        let looksLikeDomain = !text.contains(" ") && text.contains(".") && !text.hasSuffix(".")
        if looksLikeDomain, let u = URL(string: "https://" + text), u.host != nil { return u }
        let q = text.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? text
        return URL(string: searchEngine + q)
    }

    func go(_ input: String) {
        guard let url = BrowserModel.resolve(input, searchEngine: searchEngine) else { return }
        (current ?? newTab()).load(url)
    }

    func open(_ urlString: String) {
        guard let u = URL(string: urlString) else { return }
        (current ?? newTab()).load(u)
    }

    // MARK: Persistence helpers

    func recordHistory(title: String, url: String) {
        DispatchQueue.main.async {
            if self.history.first?.url == url { return }
            self.history.insert(HistoryItem(title: title, url: url, date: Date()), at: 0)
            if self.history.count > 1000 { self.history.removeLast(self.history.count - 1000) }
            try? Storage.save(self.history, to: self.dir.appendingPathComponent("history.json"))
        }
    }
    func clearHistory() { history = []; try? Storage.save(history, to: dir.appendingPathComponent("history.json")) }

    func toggleBookmark(title: String, url: String) {
        if let i = bookmarks.firstIndex(where: { $0.url == url }) { bookmarks.remove(at: i) }
        else { bookmarks.append(Bookmark(title: title, url: url)) }
        saveBookmarks()
    }
    func saveBookmarks() { try? Storage.save(bookmarks, to: dir.appendingPathComponent("bookmarks.json")) }
    func isBookmarked(_ url: String) -> Bool { bookmarks.contains { $0.url == url } }

    func permission(for host: String) -> SitePermission { permissions[host] ?? .ask }
    func setPermission(_ p: SitePermission, for host: String) {
        permissions[host] = p
        try? Storage.save(permissions, to: dir.appendingPathComponent("permissions.json"))
    }

    func addProfile(_ name: String) {
        profiles.append(BrowserProfile(name: name))
        try? Storage.save(profiles, to: dir.appendingPathComponent("profiles.json"))
    }
    func removeProfile(_ p: BrowserProfile) {
        profiles.removeAll { $0.id == p.id }
        if activeProfileID == p.id { activeProfileID = nil }
        WKWebsiteDataStore.remove(forIdentifier: p.id) { _ in }
        try? Storage.save(profiles, to: dir.appendingPathComponent("profiles.json"))
    }

    // MARK: Downloads

    func track(_ d: WKDownload, id: UUID) {
        let key = ObjectIdentifier(d)
        downloadMap[key] = id
        progressObs[key] = d.progress.observe(\.fractionCompleted) { [weak self] p, _ in
            DispatchQueue.main.async {
                guard let self, let i = self.downloads.firstIndex(where: { $0.id == id }) else { return }
                self.downloads[i].progress = p.fractionCompleted
            }
        }
    }

    func finish(_ d: WKDownload, error: String?) {
        DispatchQueue.main.async {
            let key = ObjectIdentifier(d)
            guard let id = self.downloadMap[key], let i = self.downloads.firstIndex(where: { $0.id == id }) else { return }
            self.downloads[i].finished = error == nil
            self.downloads[i].error = error
            self.downloads[i].progress = 1
            self.progressObs[key] = nil
        }
    }

    // MARK: Cookies & website data

    func cookies(_ done: @escaping ([HTTPCookie]) -> Void) {
        WKWebsiteDataStore.default().httpCookieStore.getAllCookies { c in DispatchQueue.main.async { done(c) } }
    }

    func deleteCookies(domain: String) {
        let store = WKWebsiteDataStore.default()
        store.fetchDataRecords(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes()) { records in
            let matching = records.filter { domain.contains($0.displayName) || $0.displayName.contains(domain) }
            store.removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), for: matching) {}
        }
    }

    func clearAllWebsiteData() {
        WKWebsiteDataStore.default().removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast) {}
        for p in profiles { WKWebsiteDataStore.remove(forIdentifier: p.id) { _ in } }
    }
}
