import SwiftUI

struct HomeView: View {
    @EnvironmentObject var library: MorphLibrary
    @EnvironmentObject var router: AppRouter
    @EnvironmentObject var monitor: DeviceMonitor
    @EnvironmentObject var settings: AppSettings
    @EnvironmentObject var jarvis: JarvisEngine

    struct Tile: Identifiable { let id = UUID(); let title: String; let symbol: String; let destination: AnyView }
    private let columns = [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)]

    private var tiles: [Tile] {
        [
            Tile(title: "Aphrodite Swap", symbol: "person.2.crop.square.stack.fill", destination: AnyView(AphroditeSwapView())),
            Tile(title: "Morph Library", symbol: "theatermasks.fill", destination: AnyView(MorphLibraryView())),
            Tile(title: "Hair Studio", symbol: "wind", destination: AnyView(HairStudioView())),
            Tile(title: "Voice Studio", symbol: "waveform", destination: AnyView(VoiceStudioView())),
            Tile(title: "Body Studio", symbol: "figure.stand", destination: AnyView(BodyStudioView())),
            Tile(title: "Wardrobe", symbol: "tshirt.fill", destination: AnyView(WardrobeView())),
            Tile(title: "Photos & Videos", symbol: "photo.on.rectangle.angled", destination: AnyView(SocialStudioView())),
            Tile(title: "Dating Assistant", symbol: "heart.fill", destination: AnyView(DatingAssistantView())),
            Tile(title: "Model Manager", symbol: "shippingbox.fill", destination: AnyView(ModelManagerView())),
            Tile(title: "Performance", symbol: "speedometer", destination: AnyView(PerformanceCenterView())),
            Tile(title: "J.A.R.V.I.S.", symbol: "cpu", destination: AnyView(JarvisHomeView())),
            Tile(title: "Virtual Number", symbol: "phone.badge.waveform.fill", destination: AnyView(ConnectView())),
            Tile(title: "Settings", symbol: "gearshape.fill", destination: AnyView(SettingsView()))
        ]
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                hero
                HStack(spacing: 12) {
                    bigButton("Mirror", "Morph Studio", icon: AnyView(MirrorIcon(size: 30))) { router.showMirror = true }
                    bigButton("LIVE Studio", "Record • Go LIVE", icon: AnyView(Image(systemName: "dot.radiowaves.left.and.right").font(.title2))) { router.showMirror = true }
                }
                HStack(spacing: 12) {
                    bigButton("Browser", "Tabs • Tinder • Reels", icon: AnyView(Image(systemName: "safari.fill").font(.title2))) { router.tab = .browser }
                    bigButton("Connect", "SMS inbox", icon: AnyView(Image(systemName: "message.fill").font(.title2))) { router.tab = .connect }
                }
                LazyVGrid(columns: columns, spacing: 12) {
                    ForEach(tiles) { t in
                        NavigationLink { t.destination } label: {
                            VStack(spacing: 8) {
                                Image(systemName: t.symbol).font(.title2).foregroundStyle(Theme.roseGradient)
                                Text(t.title).font(.caption.weight(.semibold)).multilineTextAlignment(.center).foregroundStyle(.white)
                            }
                            .frame(maxWidth: .infinity, minHeight: 92)
                            .aphCard(padding: 10)
                        }
                    }
                }
                statusStrip
                Spacer(minLength: 80)
            }
            .padding()
        }
        .background(AphroditeBackground())
        .navigationBarHidden(true)
    }

    private var hero: some View {
        VStack(spacing: 6) {
            Text("APHRODITE").font(Theme.title(34)).tracking(8).foregroundStyle(Theme.roseGradient)
            Text("CLIENT V0.1.6 • WAN X — LIVING CHARACTER REPLACEMENT").font(.caption2.weight(.semibold)).tracking(1.2).foregroundStyle(Theme.pink.opacity(0.8))
            HStack(spacing: 8) {
                StatusPill(text: "ACTIVE: \(library.appearance.name.uppercased())")
                StatusPill(text: library.cloneMode.title.uppercased(), kind: .ok)
                if settings.strictOfflineMode { StatusPill(text: "OFFLINE", kind: .warn) }
            }
        }
        .padding(.top, 14)
    }

    private func bigButton(_ title: String, _ subtitle: String, icon: AnyView, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                icon.foregroundStyle(Theme.roseGold)
                VStack(alignment: .leading) {
                    Text(title).font(Theme.title(18)).foregroundStyle(.white)
                    Text(subtitle).font(.caption2).foregroundStyle(.secondary)
                }
                Spacer()
            }
            .frame(maxWidth: .infinity)
            .aphCard(padding: 14)
        }
    }

    private var statusStrip: some View {
        VStack(alignment: .leading, spacing: 6) {
            SectionTitle(text: "System")
            HStack { Text("Device"); Spacer(); Text(monitor.deviceName).foregroundStyle(.secondary) }
            HStack { Text("Thermal"); Spacer(); Text(monitor.thermalDescription).foregroundStyle(.secondary) }
            HStack { Text("Performance"); Spacer(); Text(settings.performanceMode.title).foregroundStyle(.secondary) }
            HStack { Text("Local AI"); Spacer(); Text(jarvis.availability.ready ? "On-device model ready" : "Model unavailable").foregroundStyle(jarvis.availability.ready ? Theme.success : Theme.warning) }
            HStack { Text("Face tracking"); Spacer(); Text(MirrorEngine.faceTrackingSupported ? "TrueDepth ready" : "Not supported").foregroundStyle(.secondary) }
        }
        .font(.callout)
        .aphCard()
    }
}
