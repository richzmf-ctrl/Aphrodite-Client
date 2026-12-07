import Foundation

struct ProviderNumber: Codable, Identifiable, Hashable {
    var id: String            // provider SID
    var phoneNumber: String
    var friendlyName: String
    var sms: Bool
    var voice: Bool
    var status: String
    var dateCreated: Date?
}

struct SMSMessage: Codable, Identifiable, Hashable {
    var id: String
    var from: String
    var to: String
    var body: String
    var date: Date
    var direction: String
    var status: String
    var isTest: Bool = false
    var read: Bool = false
}

struct AvailableNumber: Identifiable, Hashable {
    var id: String { phoneNumber }
    var phoneNumber: String
    var friendlyName: String
    var locality: String
    var region: String
    var sms: Bool
}

struct NumberPrice: Hashable {
    var numberType: String
    var basePrice: String
    var currentPrice: String
    var unit: String
}

enum ProviderError: LocalizedError {
    case notConfigured, offline, http(Int, String), decoding(String)
    var errorDescription: String? {
        switch self {
        case .notConfigured: return "No provider account is connected."
        case .offline: return "Strict offline mode is on — telecommunications features are disabled."
        case .http(let code, let msg): return "Provider error \(code): \(msg)"
        case .decoding(let m): return "Unexpected provider response: \(m)"
        }
    }
}

/// Twilio REST client (documented public API, https://www.twilio.com/docs/usage/api).
/// Uses a scoped API Key (SID + secret) instead of the account's master Auth Token.
/// Credentials come from the Keychain; nothing is embedded in the IPA.
struct TwilioClient {
    var accountSID: String
    var keySID: String
    var keySecret: String
    var session: URLSession = .shared

    private var base: String { "https://api.twilio.com/2010-04-01/Accounts/\(accountSID)" }

    static let dateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "EEE, dd MMM yyyy HH:mm:ss Z"
        return f
    }()

    private func request(_ url: String, method: String = "GET", form: [String: String]? = nil) async throws -> Data {
        guard let u = URL(string: url) else { throw ProviderError.decoding("bad URL") }
        var req = URLRequest(url: u)
        req.httpMethod = method
        let token = Data("\(keySID):\(keySecret)".utf8).base64EncodedString()
        req.setValue("Basic \(token)", forHTTPHeaderField: "Authorization")
        req.setValue("Aphrodite-iOS/0.1.6", forHTTPHeaderField: "User-Agent")
        if let form {
            req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
            var comps = URLComponents()
            comps.queryItems = form.map { URLQueryItem(name: $0.key, value: $0.value) }
            req.httpBody = comps.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B").data(using: .utf8)
        }
        let (data, resp) = try await session.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(code) else {
            let msg = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["message"] as? String
            throw ProviderError.http(code, msg ?? HTTPURLResponse.localizedString(forStatusCode: code))
        }
        return data
    }

    func accountStatus() async throws -> (name: String, status: String) {
        let data = try await request(base + ".json")
        let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any] ?? [:]
        return (obj["friendly_name"] as? String ?? "Account", obj["status"] as? String ?? "unknown")
    }

    func numbers() async throws -> [ProviderNumber] {
        try TwilioClient.parseNumbers(try await request(base + "/IncomingPhoneNumbers.json?PageSize=100"))
    }

    func messages(to number: String, pageSize: Int = 50) async throws -> [SMSMessage] {
        let q = number.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? number
        return try TwilioClient.parseMessages(try await request(base + "/Messages.json?To=\(q)&PageSize=\(pageSize)"))
    }

    func deleteMessage(_ sid: String) async throws {
        _ = try await request(base + "/Messages/\(sid).json", method: "DELETE")
    }

    func searchAvailable(country: String, areaCode: String?) async throws -> [AvailableNumber] {
        var url = base + "/AvailablePhoneNumbers/\(country)/Local.json?SmsEnabled=true&PageSize=10"
        if let a = areaCode, !a.isEmpty { url += "&AreaCode=\(a)" }
        let data = try await request(url)
        let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any] ?? [:]
        let list = obj["available_phone_numbers"] as? [[String: Any]] ?? []
        return list.map { d in
            let caps = (d["capabilities"] as? [String: Any]) ?? [:]
            let sms = (caps["SMS"] as? Bool) ?? (caps["sms"] as? Bool) ?? false
            return AvailableNumber(phoneNumber: d["phone_number"] as? String ?? "", friendlyName: d["friendly_name"] as? String ?? "",
                                   locality: d["locality"] as? String ?? "", region: d["region"] as? String ?? "", sms: sms)
        }
    }

    func pricing(country: String) async throws -> [NumberPrice] {
        let data = try await request("https://pricing.twilio.com/v1/PhoneNumbers/Countries/\(country)")
        let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any] ?? [:]
        let unit = obj["price_unit"] as? String ?? "USD"
        let list = obj["phone_number_prices"] as? [[String: Any]] ?? []
        return list.map { NumberPrice(numberType: $0["number_type"] as? String ?? "?", basePrice: "\($0["base_price"] ?? "?")",
                                      currentPrice: "\($0["current_price"] ?? "?")", unit: unit) }
    }

    /// Purchases a number. Only called after explicit user confirmation of the displayed cost.
    func purchase(_ phoneNumber: String) async throws -> ProviderNumber {
        let data = try await request(base + "/IncomingPhoneNumbers.json", method: "POST", form: ["PhoneNumber": phoneNumber])
        guard let n = try TwilioClient.parseNumber(JSONSerialization.jsonObject(with: data) as? [String: Any] ?? [:]) else {
            throw ProviderError.decoding("purchase")
        }
        return n
    }

    func release(_ sid: String) async throws {
        _ = try await request(base + "/IncomingPhoneNumbers/\(sid).json", method: "DELETE")
    }

    // MARK: Parsing (unit-tested)

    static func parseNumber(_ d: [String: Any]) throws -> ProviderNumber? {
        guard let sid = d["sid"] as? String, let num = d["phone_number"] as? String else { return nil }
        let caps = d["capabilities"] as? [String: Any] ?? [:]
        return ProviderNumber(id: sid, phoneNumber: num, friendlyName: d["friendly_name"] as? String ?? num,
                              sms: (caps["sms"] as? Bool) ?? (caps["SMS"] as? Bool) ?? false,
                              voice: (caps["voice"] as? Bool) ?? false,
                              status: d["status"] as? String ?? "in-use",
                              dateCreated: (d["date_created"] as? String).flatMap { dateFormatter.date(from: $0) })
    }

    static func parseNumbers(_ data: Data) throws -> [ProviderNumber] {
        guard let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let list = obj["incoming_phone_numbers"] as? [[String: Any]] else { throw ProviderError.decoding("numbers") }
        return try list.compactMap { try parseNumber($0) }
    }

    static func parseMessages(_ data: Data) throws -> [SMSMessage] {
        guard let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let list = obj["messages"] as? [[String: Any]] else { throw ProviderError.decoding("messages") }
        return list.compactMap { d in
            guard let sid = d["sid"] as? String else { return nil }
            let dateStr = (d["date_sent"] as? String) ?? (d["date_created"] as? String) ?? ""
            return SMSMessage(id: sid, from: d["from"] as? String ?? "", to: d["to"] as? String ?? "",
                              body: d["body"] as? String ?? "", date: dateFormatter.date(from: dateStr) ?? Date.distantPast,
                              direction: d["direction"] as? String ?? "", status: d["status"] as? String ?? "")
        }
        .filter { $0.direction.hasPrefix("inbound") }
    }
}
