import Foundation
import Security

// Dexcom Share: der aktuelle Wert ohne die 3 h Verzug von Apple Health. Nur HTTPS zu Dexcom, Zugangsdaten nur im Schlüsselbund.
enum ShareRegion: String, CaseIterable, Codable, Identifiable {
    case eu, us, jp
    var id: String { rawValue }
    var label: String { switch self { case .eu: "Europa"; case .us: "USA"; case .jp: "Japan" } }
    var host: String { switch self { case .eu: "shareous1.dexcom.com"; case .us: "share2.dexcom.com"; case .jp: "share.dexcom.jp" } }
    // Feste Kennungen der Dexcom-Share-App, wie sie alle Share-Clients verwenden.
    var applicationId: String { self == .jp ? "d8665ade-9673-4e27-9ff6-92db4ce13d13" : "d89443d2-327c-4a6f-89e5-496bbb0317db" }
}

struct ShareCredentials: Codable, Equatable {
    var user: String
    var password: String
    var region: ShareRegion
}

// Zugangsdaten als JSON im Schlüsselbund, nur auf diesem Gerät und erst nach dem ersten Entsperren lesbar.
struct Keychain {
    let service: String, account: String
    static let share = Keychain(service: "de.nojo.haze.dexcom-share", account: "share")
    static let tandem = Keychain(service: "de.nojo.haze.tandem", account: "tandem")

    private var base: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: account]
    }

    func load<T: Decodable>(_ type: T.Type) -> T? {
        var query = base
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess, let data = item as? Data else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }

    func save<T: Encodable>(_ value: T) throws {
        delete()
        var query = base
        query[kSecValueData as String] = try JSONEncoder().encode(value)
        query[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        // In der App Group, damit das Widget denselben Eintrag lesen kann.
        query[kSecAttrAccessGroup as String] = "group.de.nojo.haze"
        let status = SecItemAdd(query as CFDictionary, nil)
        guard status == errSecSuccess else { throw Problem("Schlüsselbund: Fehler \(status)") }
    }

    func delete() { SecItemDelete(base as CFDictionary) }
}

struct Problem: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

enum ShareError: LocalizedError {
    case dexcom(String)
    var errorDescription: String? { if case .dexcom(let m) = self { return m }; return nil }
}

actor ShareClient {
    private var session: String?
    private var sessionFor: ShareCredentials?

    // Rohantwort (JSON-Liste), die shared/sync/dexcom-share.mjs auswertet. Eine abgelaufene Sitzung wird einmal erneuert.
    func readings(_ c: ShareCredentials) async throws -> Any {
        if sessionFor != c { session = nil }
        for attempt in 0..<2 {
            if session == nil { session = try await login(c); sessionFor = c }
            do {
                let data = try await post(c, "Publisher/ReadPublisherLatestGlucoseValues",
                                          query: [URLQueryItem(name: "sessionId", value: session), URLQueryItem(name: "minutes", value: "1440"),
                                                  URLQueryItem(name: "maxCount", value: "288")], body: nil)
                return try JSONSerialization.jsonObject(with: data)
            } catch ShareError.dexcom(let code) where attempt == 0 && code.contains("Session") {
                session = nil
            }
        }
        throw ShareError.dexcom("Dexcom-Sitzung ließ sich nicht erneuern.")
    }

    func reset() { session = nil; sessionFor = nil }

    private func login(_ c: ShareCredentials) async throws -> String {
        let account = try await string(post(c, "General/AuthenticatePublisherAccount", body: [
            "accountName": c.user, "password": c.password, "applicationId": c.region.applicationId]))
        let id = try await string(post(c, "General/LoginPublisherAccountById", body: [
            "accountId": account, "password": c.password, "applicationId": c.region.applicationId]))
        guard id != "00000000-0000-0000-0000-000000000000" else { throw ShareError.dexcom("Anmeldung bei Dexcom abgelehnt.") }
        return id
    }

    private func string(_ data: Data) throws -> String {
        guard let s = try JSONSerialization.jsonObject(with: data, options: .fragmentsAllowed) as? String else {
            throw ShareError.dexcom("Unerwartete Antwort von Dexcom.")
        }
        return s
    }

    private func post(_ c: ShareCredentials, _ path: String, query: [URLQueryItem] = [], body: [String: String]?) async throws -> Data {
        var url = URLComponents()
        url.scheme = "https"
        url.host = c.region.host
        url.path = "/ShareWebServices/Services/\(path)"
        if !query.isEmpty { url.queryItems = query }
        var request = URLRequest(url: url.url!, timeoutInterval: 20)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.httpBody = try body.map { try JSONSerialization.data(withJSONObject: $0) }
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else {
            // Dexcom antwortet mit {"Code": "...", "Message": "..."}; das Passwort steht nie darin.
            let info = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
            let code = info?["Code"] as? String ?? "HTTP \((response as? HTTPURLResponse)?.statusCode ?? 0)"
            throw ShareError.dexcom(code == "AccountPasswordInvalid" ? "Benutzername oder Passwort stimmt nicht." : code)
        }
        return data
    }
}
