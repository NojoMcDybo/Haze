import CryptoKit
import Foundation

// Tandem Source direkt vom iPhone: Anmeldung (OIDC mit PKCE) und Pumpenereignisse, wie tconnectsync 3.0.3 (api/tandemsource.py).
// Inoffizielle Schnittstelle: Ändert Tandem sie, bricht nur diese Datei. Nur HTTPS zu Tandem, Zugangsdaten nur im Schlüsselbund.
enum TandemRegion: String, CaseIterable, Codable, Identifiable {
    case eu, us
    var id: String { rawValue }
    var label: String { self == .eu ? "Europa" : "USA" }
    var accounts: String { self == .eu ? "https://tdcservices.eu.tandemdiabetes.com/accounts/api" : "https://tdcservices.tandemdiabetes.com/accounts/api" }
    var clientId: String { self == .eu ? "1519e414-eeec-492e-8c5e-97bea4815a10" : "0oa4wnbvtladeyVZX4h7" }
    var source: String { self == .eu ? "https://source.eu.tandemdiabetes.com/" : "https://source.tandemdiabetes.com/" }
    var redirect: String { self == .eu ? "https://source.eu.tandemdiabetes.com/authorize/callback" : "https://sso.tandemdiabetes.com/auth/callback" }
}

struct TandemCredentials: Codable, Equatable {
    var email: String
    var password: String
    var region: TandemRegion
}

actor TandemClient {
    private struct Login { let access: String, pumper: String, expires: Date, owner: TandemCredentials }
    private var login: Login?
    private var pump: String?
    private let sso = "https://sso.tandemdiabetes.com/"
    // Ereignisarten, die shared/sync/tandem-source.mjs auswertet.
    private let codes = "11,12,20,33,61,64,229,230,279,280"

    func reset() { login = nil; pump = nil }

    // Rohereignisse der letzten `days` Tage. Der Server liefert höchstens 28 Tage je Abfrage.
    func events(_ c: TandemCredentials, days: Int) async throws -> [[String: Any]] {
        let cal = Calendar.current, today = cal.startOfDay(for: .now)
        var day = cal.date(byAdding: .day, value: 1 - days, to: today)!, out: [[String: Any]] = []
        let pump = try await pumpId(c), pumper = try await session(c).pumper
        while day <= today {
            let end = min(cal.date(byAdding: .day, value: 27, to: day)!, today)
            let json = try await get(c, "api/reports/bff/pump-logs/\(pump)", query: [
                URLQueryItem(name: "pumperId", value: pumper),
                URLQueryItem(name: "startDate", value: "\(Self.ymd(day))T00:00:00Z"),
                URLQueryItem(name: "endDate", value: "\(Self.ymd(end))T23:59:59Z"),
                URLQueryItem(name: "eventCodes", value: codes)])
            out += (json as? [String: Any])?["events"] as? [[String: Any]] ?? []
            day = cal.date(byAdding: .day, value: 1, to: end)!
        }
        return out
    }

    private static func ymd(_ d: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: d)
    }

    // Die Pumpe mit dem jüngsten Upload im Konto.
    private func pumpId(_ c: TandemCredentials) async throws -> String {
        let s = try await session(c)
        if let pump { return pump }
        let info = try await get(c, "api/reports/bff/pumper/\(s.pumper)", query: [])
        let pumps = (info as? [String: Any])?["pumps"] as? [[String: Any]] ?? []
        guard let id = pumps.max(by: { ($0["lastUploadDate"] as? String ?? "") < ($1["lastUploadDate"] as? String ?? "") })?["assignmentId"] as? String
        else { throw Problem("Im Tandem-Konto ist keine Pumpe.") }
        pump = id
        return id
    }

    private func get(_ c: TandemCredentials, _ path: String, query: [URLQueryItem]) async throws -> Any {
        for attempt in 0..<2 {
            let s = try await session(c)
            var url = URLComponents(string: c.region.source + path)!
            if !query.isEmpty { url.queryItems = query }
            var r = URLRequest(url: url.url!, timeoutInterval: 30)
            r.setValue("Bearer \(s.access)", forHTTPHeaderField: "Authorization")
            r.setValue(String(c.region.source.dropLast()), forHTTPHeaderField: "Origin")
            r.setValue(c.region.source, forHTTPHeaderField: "Referer")
            let (data, response) = try await URLSession.shared.data(for: r)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            if status == 401, attempt == 0 { login = nil; continue }
            guard status == 200 else { throw Problem("Tandem Source: HTTP \(status)") }
            return try JSONSerialization.jsonObject(with: data)
        }
        throw Problem("Tandem-Anmeldung ließ sich nicht erneuern.")
    }

    private func session(_ c: TandemCredentials) async throws -> Login {
        if let login, login.owner == c, login.expires > .now.addingTimeInterval(300) { return login }
        if login?.owner != c { pump = nil }
        let fresh = try await signIn(c)
        login = fresh
        return fresh
    }

    private func signIn(_ c: TandemCredentials) async throws -> Login {
        let stop = RedirectStop(prefix: c.region.redirect)
        let http = URLSession(configuration: .ephemeral, delegate: stop, delegateQueue: nil)
        defer { http.finishTasksAndInvalidate() }
        _ = try? await http.data(from: URL(string: sso)!)

        var r = URLRequest(url: URL(string: c.region.accounts + "/login")!, timeoutInterval: 30)
        r.httpMethod = "POST"
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.setValue(sso, forHTTPHeaderField: "Referer")
        r.httpBody = try JSONSerialization.data(withJSONObject: ["username": c.email, "password": c.password])
        let (d1, x1) = try await http.data(for: r)
        let s1 = (x1 as? HTTPURLResponse)?.statusCode ?? 0
        guard s1 == 200, (try? JSONSerialization.jsonObject(with: d1) as? [String: Any])?["status"] as? String == "SUCCESS" else {
            throw Problem(s1 == 200 || s1 == 400 || s1 == 401 ? "E-Mail oder Passwort stimmt nicht." : "Tandem-Anmeldung: HTTP \(s1)")
        }

        let verifier = Data((0..<64).map { _ in UInt8.random(in: 0...255) }).base64URL
        let challenge = Data(SHA256.hash(data: Data(verifier.utf8))).base64URL
        var auth = URLComponents(string: c.region.accounts + "/connect/authorize")!
        auth.queryItems = [URLQueryItem(name: "client_id", value: c.region.clientId), URLQueryItem(name: "response_type", value: "code"),
                           URLQueryItem(name: "scope", value: "openid profile email"), URLQueryItem(name: "redirect_uri", value: c.region.redirect),
                           URLQueryItem(name: "code_challenge", value: challenge), URLQueryItem(name: "code_challenge_method", value: "S256")]
        var a = URLRequest(url: auth.url!, timeoutInterval: 30)
        a.setValue(sso, forHTTPHeaderField: "Referer")
        _ = try await http.data(for: a)
        guard let code = stop.code else { throw Problem("Tandem-Anmeldung: kein Code erhalten.") }

        var t = URLRequest(url: URL(string: c.region.accounts + "/connect/token")!, timeoutInterval: 30)
        t.httpMethod = "POST"
        t.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        var form = URLComponents()
        form.queryItems = [URLQueryItem(name: "grant_type", value: "authorization_code"), URLQueryItem(name: "client_id", value: c.region.clientId),
                           URLQueryItem(name: "code", value: code), URLQueryItem(name: "redirect_uri", value: c.region.redirect),
                           URLQueryItem(name: "code_verifier", value: verifier)]
        t.httpBody = Data((form.percentEncodedQuery ?? "").utf8)
        let (d3, x3) = try await http.data(for: t)
        guard (x3 as? HTTPURLResponse)?.statusCode == 200, let token = try JSONSerialization.jsonObject(with: d3) as? [String: Any],
              let access = token["access_token"] as? String, let id = token["id_token"] as? String,
              let pumper = Self.claims(id)?["pumperId"] as? String
        else { throw Problem("Tandem-Anmeldung: Token unvollständig.") }
        // shortcut: id_token-Signatur nicht geprüft; er kommt direkt per HTTPS vom Token-Endpunkt und liefert nur die pumperId.
        return Login(access: access, pumper: pumper, expires: .now.addingTimeInterval(token["expires_in"] as? Double ?? 3600), owner: c)
    }

    private static func claims(_ jwt: String) -> [String: Any]? {
        let parts = jwt.split(separator: ".")
        guard parts.count > 1 else { return nil }
        var b = parts[1].replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        b += String(repeating: "=", count: (4 - b.count % 4) % 4)
        return Data(base64Encoded: b).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
    }
}

// Hält die Weiterleitung zur Rückruf-Adresse an und merkt sich den Code daraus.
private final class RedirectStop: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    let prefix: String
    var code: String?
    init(prefix: String) { self.prefix = prefix }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest) async -> URLRequest? {
        guard let url = request.url, url.absoluteString.hasPrefix(prefix) else { return request }
        code = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "code" }?.value
        return nil
    }
}

private extension Data {
    var base64URL: String {
        base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }
}
