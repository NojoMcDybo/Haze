import Foundation
import SwiftUI
import WebKit

// Garmin Connect über ein eigenes Web-Fenster, wie am Desktop (desktop/garmin-connect.cjs): Die Anmeldung macht der Mensch
// selbst auf Garmins Seite (auch Zwei-Faktor, auch „Mit Apple anmelden“); Haze liest und speichert kein Passwort, nur WebKit
// behält Garmins Sitzung. Abgerufen wird im Seitenkontext der Web-App, mit deren Cookies und den Headern, die sie selbst
// sendet (ein Skript merkt sie sich beim Laden der Seite, nur im Speicher der Seite).
@MainActor
final class GarminClient: NSObject, WKNavigationDelegate {
    enum Failure: LocalizedError {
        case auth, rate, http(Int)
        var errorDescription: String? {
            switch self {
            case .auth: "Nicht bei Garmin angemeldet. In den Einstellungen neu anmelden."
            case .rate: "Garmin bremst Abrufe (429). Später erneut."
            case .http(let s): "Garmin antwortet mit HTTP \(s)."
            }
        }
    }

    static let home = URL(string: "https://connect.garmin.com/app/")!
    // Hauptfenster nur bei Garmin und den Anmeldediensten, die Garmin anbietet.
    private static let hosts = ["garmin.com", "appleid.apple.com", "apple.com", "accounts.google.com", "google.com"]
    private static let prefixes = ["https://connect.garmin.com/gc-api/", "https://connect.garmin.com/modern/proxy/"]
    private static let capture = #"""
    (() => {
      const H = window.__haze = { headers: null, prefixes: [] };
      const keep = (u, h) => { try {
        u = new URL(String(u), location.href).href;
        const m = u.match(/^(https:\/\/[^?]+?\/)[a-z0-9-]+-service\//); if (!m) return;
        if (!H.prefixes.includes(m[1])) H.prefixes.push(m[1]);
        if (h instanceof Headers) h = Object.fromEntries(h.entries());
        const o = {}; for (const [k, v] of Object.entries(h || {})) if (!/^(cookie|host|content-length|user-agent|accept-encoding|accept-language|referer|origin)$/i.test(k)) o[k] = v;
        if (Object.keys(o).length) H.headers = o;
      } catch {} };
      const f = window.fetch;
      window.fetch = function (i, init) { keep(typeof i === 'string' ? i : i && i.url, (init && init.headers) || (i instanceof Request ? i.headers : null)); return f.apply(this, arguments); };
      const open = XMLHttpRequest.prototype.open, set = XMLHttpRequest.prototype.setRequestHeader, send = XMLHttpRequest.prototype.send;
      XMLHttpRequest.prototype.open = function (m, u) { this.__u = u; this.__h = {}; return open.apply(this, arguments); };
      XMLHttpRequest.prototype.setRequestHeader = function (k, v) { if (this.__h) this.__h[k] = v; return set.apply(this, arguments); };
      XMLHttpRequest.prototype.send = function () { keep(this.__u, this.__h); return send.apply(this, arguments); };
    })();
    """#

    let web: WKWebView
    private var arrived: Date?
    private var prefix: String?

    override init() {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        config.userContentController.addUserScript(WKUserScript(source: Self.capture, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        web = WKWebView(frame: .zero, configuration: config)
        super.init()
        web.navigationDelegate = self
    }

    func open() { if web.url == nil || web.url?.scheme == "about" { web.load(URLRequest(url: Self.home)) } }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        guard let url = action.request.url else { return .cancel }
        if url.scheme == "about" { return .allow }
        guard url.scheme == "https", let host = url.host() else { return .cancel }
        // Eingebettete Rahmen (z. B. Captcha) dürfen https; das Hauptfenster bleibt bei Garmin und der Anmeldung.
        if action.targetFrame?.isMainFrame == false { return .allow }
        return Self.hosts.contains { host == $0 || host.hasSuffix("." + $0) } ? .allow : .cancel
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        if webView.url?.absoluteString.hasPrefix(Self.home.absoluteString) == true { if arrived == nil { arrived = .now } } else { arrived = nil }
    }

    // Angemeldet = Web-App geladen und das Profil lesbar. Gibt Garmins Anzeigenamen zurück (für die Pfade der Tageswerte).
    func ready(timeout: Double = 40) async -> String? {
        if arrived == nil, !web.isLoading { web.load(URLRequest(url: Self.home)) }
        let end = Date.now.addingTimeInterval(timeout)
        while Date.now < end, !(arrived.map { Date.now.timeIntervalSince($0) > 4 } ?? false) { try? await Task.sleep(for: .milliseconds(500)) }
        guard arrived != nil else { return nil }
        let seen = (try? await web.callAsyncJavaScript("return (window.__haze && window.__haze.prefixes) || []", contentWorld: .page)) as? [String] ?? []
        for p in seen + Self.prefixes where p.hasPrefix("https://connect.garmin.com/") {
            prefix = p
            if let text = try? await get("userprofile-service/socialProfile"),
               let profile = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any],
               let name = profile["displayName"] as? String { return name }
        }
        prefix = nil
        return nil
    }

    // Text der Antwort; nil bei 204 (keine Daten für den Tag).
    func get(_ path: String) async throws -> String? {
        guard let prefix else { throw Failure.auth }
        let r = try await web.callAsyncJavaScript("""
            try {
              const r = await fetch(url, { credentials: 'include', headers: (window.__haze && window.__haze.headers) || {} });
              return [r.status, await r.text()];
            } catch (e) { return [0, String(e)]; }
            """, arguments: ["url": prefix + path], contentWorld: .page) as? [Any]
        let status = (r?.first as? NSNumber)?.intValue ?? 0
        switch status {
        case 200: return r?.last as? String
        case 204: return nil
        case 401, 403: arrived = nil; self.prefix = nil; throw Failure.auth
        case 429: throw Failure.rate
        default: throw Failure.http(status)
        }
    }

    // Abmelden: Garmins Sitzung aus WebKit löschen (die App nutzt WebKit nur hierfür).
    func signOut() async {
        arrived = nil
        prefix = nil
        await WKWebsiteDataStore.default().removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast)
        web.load(URLRequest(url: URL(string: "about:blank")!))
    }
}

// Garmin-Tage auf dem iPhone: Rohantworten je Art (für spätere Neuaufbereitung), Abrufzeit je Art, aufbereitete Zeilen.
struct GarminDay: Codable {
    var raw: [String: String] = [:]
    var fetched: [String: Double] = [:]
    var rows: String?
    var series: String?
}

enum GarminStore {
    static var folder: URL { URL.applicationSupportDirectory.appending(path: "garmin", directoryHint: .isDirectory) }
    private static func file(_ date: String) -> URL { folder.appending(path: "\(date).json") }

    // Im Speicher ohne Rohantworten, die bleiben auf der Platte.
    static func all() -> [String: GarminDay] {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        var out: [String: GarminDay] = [:]
        for f in files where f.pathExtension == "json" {
            guard var d = read(f.deletingPathExtension().lastPathComponent) else { continue }
            d.raw = [:]
            out[f.deletingPathExtension().lastPathComponent] = d
        }
        return out
    }

    static func read(_ date: String) -> GarminDay? {
        (try? Data(contentsOf: file(date))).flatMap { try? JSONDecoder().decode(GarminDay.self, from: $0) }
    }

    static func write(_ day: GarminDay, _ date: String) {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? JSONEncoder().encode(day).write(to: file(date), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    static func clear() { try? FileManager.default.removeItem(at: folder) }
}

struct GarminLoginView: View {
    @Environment(Model.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var checking = false

    var body: some View {
        NavigationStack {
            WebFrame(web: model.garmin.web)
                .ignoresSafeArea(edges: .bottom)
                .navigationTitle("Bei Garmin anmelden")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Abbrechen") { dismiss() } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button(checking ? "Prüfe …" : "Fertig") {
                            checking = true
                            Task {
                                await model.connectGarmin()
                                checking = false
                                if model.garminName != nil { dismiss() }
                            }
                        }
                        .disabled(checking)
                    }
                }
                .safeAreaInset(edge: .bottom) {
                    if let e = model.garminError, !checking {
                        Text(e).font(.footnote).padding(10).frame(maxWidth: .infinity).background(.thinMaterial)
                    }
                }
                .onAppear { model.garmin.open() }
        }
    }
}

private struct WebFrame: UIViewRepresentable {
    let web: WKWebView
    func makeUIView(context: Context) -> WKWebView { web }
    func updateUIView(_ view: WKWebView, context: Context) {}
}
