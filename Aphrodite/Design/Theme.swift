import SwiftUI

/// APHRODITE design language: rose gold, dark burgundy, black and soft pink.
enum Theme {
    static let roseGold = Color(red: 0.91, green: 0.70, blue: 0.62)
    static let roseGoldLight = Color(red: 0.97, green: 0.80, blue: 0.75)
    static let roseGoldDeep = Color(red: 0.72, green: 0.47, blue: 0.40)
    static let burgundy = Color(red: 0.30, green: 0.05, blue: 0.11)
    static let burgundyDeep = Color(red: 0.16, green: 0.02, blue: 0.06)
    static let ink = Color(red: 0.04, green: 0.02, blue: 0.03)
    static let pink = Color(red: 1.0, green: 0.76, blue: 0.83)
    static let danger = Color(red: 0.95, green: 0.30, blue: 0.35)
    static let success = Color(red: 0.45, green: 0.85, blue: 0.60)
    static let warning = Color(red: 1.0, green: 0.78, blue: 0.35)

    static let roseGradient = LinearGradient(colors: [roseGoldLight, roseGold, roseGoldDeep],
                                             startPoint: .topLeading, endPoint: .bottomTrailing)
    static let backgroundGradient = LinearGradient(colors: [ink, burgundyDeep, burgundy.opacity(0.85)],
                                                   startPoint: .top, endPoint: .bottom)

    static func title(_ size: CGFloat = 28) -> Font { .system(size: size, weight: .semibold, design: .serif) }
    static func label(_ size: CGFloat = 15) -> Font { .system(size: size, weight: .medium, design: .rounded) }
}

struct AphroditeBackground: View {
    var body: some View {
        ZStack {
            Theme.backgroundGradient
            RadialGradient(colors: [Theme.roseGold.opacity(0.14), .clear], center: .top, startRadius: 10, endRadius: 420)
        }
        .ignoresSafeArea()
    }
}

struct AphCard: ViewModifier {
    var padding: CGFloat = 16
    func body(content: Content) -> some View {
        content
            .padding(padding)
            .background(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .fill(Color.black.opacity(0.35))
                    .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .strokeBorder(Theme.roseGold.opacity(0.28), lineWidth: 1))
            )
    }
}

extension View {
    func aphCard(padding: CGFloat = 16) -> some View { modifier(AphCard(padding: padding)) }

    /// Standard screen chrome used by every section.
    func aphScreen(_ title: String) -> some View {
        self
            .scrollContentBackground(.hidden)
            .background(AphroditeBackground())
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(Theme.burgundyDeep.opacity(0.9), for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbarColorScheme(.dark, for: .navigationBar)
    }
}

struct RoseButtonStyle: ButtonStyle {
    var prominent = true
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Theme.label(15).weight(.semibold))
            .padding(.horizontal, 18).padding(.vertical, 11)
            .foregroundStyle(prominent ? Theme.ink : Theme.roseGoldLight)
            .background(
                Capsule().fill(prominent ? AnyShapeStyle(Theme.roseGradient) : AnyShapeStyle(Color.white.opacity(0.08)))
            )
            .overlay(Capsule().strokeBorder(Theme.roseGold.opacity(prominent ? 0 : 0.5), lineWidth: 1))
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

/// Aphrodite's Mirror: the Venus mirror symbol in rose gold.
struct MirrorIcon: View {
    var size: CGFloat = 28
    var body: some View {
        Canvas { ctx, sz in
            let w = sz.width, lw = w * 0.11
            let r = w * 0.27
            let c = CGPoint(x: w / 2, y: w * 0.36)
            var ring = Path(); ring.addEllipse(in: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r))
            var handle = Path()
            handle.move(to: CGPoint(x: w / 2, y: c.y + r)); handle.addLine(to: CGPoint(x: w / 2, y: w * 0.95))
            handle.move(to: CGPoint(x: w * 0.33, y: w * 0.78)); handle.addLine(to: CGPoint(x: w * 0.67, y: w * 0.78))
            let shading = GraphicsContext.Shading.linearGradient(
                Gradient(colors: [Theme.roseGoldLight, Theme.roseGold, Theme.roseGoldDeep]),
                startPoint: .zero, endPoint: CGPoint(x: w, y: w))
            ctx.fill(Path(ellipseIn: CGRect(x: c.x - r * 0.8, y: c.y - r * 0.8, width: r * 1.6, height: r * 1.6)),
                     with: .color(Theme.pink.opacity(0.18)))
            ctx.stroke(ring, with: shading, style: StrokeStyle(lineWidth: lw, lineCap: .round))
            ctx.stroke(handle, with: shading, style: StrokeStyle(lineWidth: lw, lineCap: .round))
        }
        .frame(width: size, height: size)
        .accessibilityLabel("Aphrodite's Mirror")
    }
}

struct StatusPill: View {
    enum Kind { case ok, warn, bad, info }
    let text: String
    var kind: Kind = .info
    var body: some View {
        Text(text)
            .font(.caption2.weight(.bold))
            .padding(.horizontal, 8).padding(.vertical, 4)
            .background(Capsule().fill(color.opacity(0.2)))
            .overlay(Capsule().strokeBorder(color.opacity(0.6), lineWidth: 1))
            .foregroundStyle(color)
    }
    private var color: Color {
        switch kind {
        case .ok: return Theme.success
        case .warn: return Theme.warning
        case .bad: return Theme.danger
        case .info: return Theme.roseGold
        }
    }
}

/// Feature maturity label used across the app so nothing over-claims.
enum FeatureStatus: String, Codable, CaseIterable {
    case implemented = "Implemented"
    case experimental = "Experimental"
    case blocked = "Blocked"
    case planned = "Planned"

    var pill: StatusPill {
        switch self {
        case .implemented: return StatusPill(text: rawValue.uppercased(), kind: .ok)
        case .experimental: return StatusPill(text: rawValue.uppercased(), kind: .warn)
        case .blocked: return StatusPill(text: rawValue.uppercased(), kind: .bad)
        case .planned: return StatusPill(text: rawValue.uppercased(), kind: .info)
        }
    }
}

struct SectionTitle: View {
    let text: String
    var body: some View {
        Text(text.uppercased())
            .font(.caption.weight(.bold))
            .tracking(1.6)
            .foregroundStyle(Theme.roseGold)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct LabeledSlider: View {
    let title: String
    @Binding var value: Double
    var range: ClosedRange<Double> = 0...1
    var format: String = "%.2f"
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(title).font(.subheadline)
                Spacer()
                Text(String(format: format, value)).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            }
            Slider(value: $value, in: range).tint(Theme.roseGold)
        }
    }
}
