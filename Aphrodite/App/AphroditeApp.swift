import SwiftUI

final class AppRouter: ObservableObject {
    enum Tab: Hashable { case home, browser, library, jarvis, connect }
    @Published var tab: Tab = .home
    @Published var showMirror = false
}

@main
struct AphroditeApp: App {
    @StateObject private var settings = AppSettings()
    @StateObject private var router = AppRouter()
    @StateObject private var library = MorphLibrary()
    @StateObject private var media = MediaLibrary()
    @StateObject private var browser = BrowserModel()
    @StateObject private var voice = VoiceEngine()
    @StateObject private var monitor = DeviceMonitor()
    @StateObject private var benchmarks = BenchmarkStore()
    @StateObject private var jarvis = JarvisEngine()
    @StateObject private var connect = ConnectStore()
    @StateObject private var models = ModelManager()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(settings).environmentObject(router).environmentObject(library)
                .environmentObject(media).environmentObject(browser).environmentObject(voice)
                .environmentObject(monitor).environmentObject(benchmarks).environmentObject(jarvis)
                .environmentObject(connect).environmentObject(models)
                .preferredColorScheme(.dark)
                .tint(Theme.roseGold)
        }
    }
}

struct RootView: View {
    @EnvironmentObject var settings: AppSettings
    @EnvironmentObject var router: AppRouter
    @EnvironmentObject var connect: ConnectStore
    @Environment(\.scenePhase) private var phase
    @State private var locked = false
    @State private var obscured = false

    var body: some View {
        ZStack {
            TabView(selection: $router.tab) {
                NavigationStack { HomeView() }
                    .tabItem { Label("Home", systemImage: "sparkles") }.tag(AppRouter.Tab.home)
                BrowserView()
                    .tabItem { Label("Browser", systemImage: "safari") }.tag(AppRouter.Tab.browser)
                NavigationStack { MorphLibraryView() }
                    .tabItem { Label("Morphs", systemImage: "theatermasks") }.tag(AppRouter.Tab.library)
                NavigationStack { JarvisHomeView() }
                    .tabItem { Label("J.A.R.V.I.S.", systemImage: "cpu") }.tag(AppRouter.Tab.jarvis)
                NavigationStack { ConnectView() }
                    .tabItem { Label("Connect", systemImage: "phone.badge.waveform") }.tag(AppRouter.Tab.connect)
                    .badge(connect.unreadCount)
            }
            // The permanent rose-gold Mirror icon.
            if router.tab != .browser {
                VStack {
                    Spacer()
                    HStack {
                        Spacer()
                        Button { router.showMirror = true } label: {
                            MirrorIcon(size: 34).frame(width: 60, height: 60)
                                .background(Circle().fill(Theme.burgundyDeep).shadow(color: Theme.roseGold.opacity(0.6), radius: 10))
                                .overlay(Circle().strokeBorder(Theme.roseGradient, lineWidth: 2))
                        }
                        .accessibilityLabel("Open Aphrodite's Mirror")
                        .padding(.trailing, 18).padding(.bottom, 64)
                    }
                }
            }
            if locked || obscured { LockScreen(locked: locked) { unlock() } }
        }
        .fullScreenCover(isPresented: $router.showMirror) { MirrorStudioView() }
        .onAppear { if settings.faceIDLock { locked = true; unlock() } }
        .onChange(of: phase) { p in
            switch p {
            case .background: if settings.faceIDLock { locked = true }
            case .inactive: obscured = true
            case .active: obscured = false; if locked { unlock() }
            @unknown default: break
            }
        }
    }

    private func unlock() {
        AppLock.authenticate(reason: "Unlock Aphrodite") { ok in if ok { locked = false } }
    }
}

struct LockScreen: View {
    let locked: Bool
    let unlock: () -> Void
    var body: some View {
        ZStack {
            AphroditeBackground()
            VStack(spacing: 18) {
                MirrorIcon(size: 80)
                Text("APHRODITE").font(Theme.title(30)).tracking(6).foregroundStyle(Theme.roseGoldLight)
                if locked { Button("Unlock", action: unlock).buttonStyle(RoseButtonStyle()) }
            }
        }
    }
}
