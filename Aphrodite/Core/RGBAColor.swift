import SwiftUI
import UIKit

/// Platform-neutral colour used in morph profiles (shared with the Windows edition).
struct RGBAColor: Codable, Hashable {
    var r: Double
    var g: Double
    var b: Double
    var a: Double = 1

    init(_ r: Double, _ g: Double, _ b: Double, _ a: Double = 1) {
        self.r = r; self.g = g; self.b = b; self.a = a
    }

    init(from decoder: Decoder) throws {
        // Accept either {"r":..} objects or "#RRGGBB" hex strings (Windows profiles use hex).
        if let single = try? decoder.singleValueContainer(), let hex = try? single.decode(String.self) {
            self = RGBAColor(hex: hex) ?? RGBAColor(0.5, 0.5, 0.5)
            return
        }
        let c = try decoder.container(keyedBy: CodingKeys.self)
        r = c.value(.r, 0.5); g = c.value(.g, 0.5); b = c.value(.b, 0.5); a = c.value(.a, 1)
    }

    init?(hex: String) {
        var s = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix("#") { s.removeFirst() }
        guard s.count == 6 || s.count == 8, let v = UInt64(s, radix: 16) else { return nil }
        if s.count == 6 {
            self.init(Double((v >> 16) & 0xff) / 255, Double((v >> 8) & 0xff) / 255, Double(v & 0xff) / 255)
        } else {
            self.init(Double((v >> 24) & 0xff) / 255, Double((v >> 16) & 0xff) / 255, Double((v >> 8) & 0xff) / 255, Double(v & 0xff) / 255)
        }
    }

    var hex: String {
        String(format: "#%02X%02X%02X", Int((r * 255).rounded()), Int((g * 255).rounded()), Int((b * 255).rounded()))
    }

    var color: Color { Color(red: r, green: g, blue: b, opacity: a) }
    var uiColor: UIColor { UIColor(red: r, green: g, blue: b, alpha: a) }

    init(_ color: Color) {
        let ui = UIColor(color)
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        ui.getRed(&r, green: &g, blue: &b, alpha: &a)
        self.init(Double(r), Double(g), Double(b), Double(a))
    }

    func mixed(with o: RGBAColor, _ t: Double) -> RGBAColor {
        RGBAColor(r + (o.r - r) * t, g + (o.g - g) * t, b + (o.b - b) * t, a + (o.a - a) * t)
    }
}

extension Binding where Value == RGBAColor {
    var swiftUIColor: Binding<Color> {
        Binding<Color>(get: { wrappedValue.color }, set: { wrappedValue = RGBAColor($0) })
    }
}
