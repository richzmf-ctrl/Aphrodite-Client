import Foundation

/// Extracts a one-time verification code from an SMS body so the user can copy it manually.
enum CodeExtractor {
    static func extract(_ body: String) -> String? {
        let text = body
        // Prefixed forms such as "G-123456".
        if let m = firstMatch(#"\b[A-Z]-(\d{4,8})\b"#, in: text) { return m }
        let lower = text.lowercased()
        let keywords = ["code", "otp", "passcode", "verification", "verify", "pin", "one-time", "login", "security"]
        let hasKeyword = keywords.contains { lower.contains($0) }
        // Digits possibly split by a space or dash ("123 456", "123-456").
        if let m = firstMatch(#"(?<![\d])(\d{3})[ -](\d{3})(?![\d])"#, in: text, joinGroups: true), hasKeyword { return m }
        let candidates = allMatches(#"(?<![\d.,:/$])(\d{4,8})(?!\d|[.,:/]\d)"#, in: text)
        guard !candidates.isEmpty else { return nil }
        if hasKeyword {
            // Prefer the number closest after a keyword.
            for k in keywords {
                if let r = lower.range(of: k) {
                    let after = String(text[r.upperBound...])
                    if let m = firstMatch(#"(?<![\d.,:/$])(\d{4,8})(?!\d|[.,:/]\d)"#, in: after) { return m }
                }
            }
            return candidates.first
        }
        return candidates.count == 1 && candidates[0].count >= 5 ? candidates[0] : nil
    }

    private static func firstMatch(_ pattern: String, in s: String, joinGroups: Bool = false) -> String? {
        guard let re = try? NSRegularExpression(pattern: pattern) else { return nil }
        let ns = s as NSString
        guard let m = re.firstMatch(in: s, range: NSRange(location: 0, length: ns.length)) else { return nil }
        if joinGroups && m.numberOfRanges > 2 {
            return (1..<m.numberOfRanges).map { ns.substring(with: m.range(at: $0)) }.joined()
        }
        return ns.substring(with: m.range(at: 1))
    }

    private static func allMatches(_ pattern: String, in s: String) -> [String] {
        guard let re = try? NSRegularExpression(pattern: pattern) else { return [] }
        let ns = s as NSString
        return re.matches(in: s, range: NSRange(location: 0, length: ns.length)).map { ns.substring(with: $0.range(at: 1)) }
    }
}
