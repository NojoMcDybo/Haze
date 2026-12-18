import Foundation

// Was die App fürs Widget in die App Group legt: letzter Wert, 3 h Verlauf, Prognose und Belastung zum selben Zeitpunkt.
struct Snapshot: Codable {
    struct Point: Codable { var time: Date, value: Double, lo: Double? = nil, hi: Double? = nil }
    var time: Date, value: Double, arrow: String?, delta: String?, source: String
    var recent: [Point]
    var forecast: [Point]?
    var effort: String?
    // Für Sperrbild-Felder, Erholung, Schlaf + Glukose und StandBy (alle optional, ältere Momentaufnahmen bleiben lesbar).
    struct Stage: Codable { var start: Date, end: Date, stage: String }
    struct Night: Codable { var start: Date, end: Date, stages: [Stage], glucose: [Point] }
    var iob: Double?
    var basalNeed: Double?
    var hrv: Double?, hrvBase: Double?
    var rhr: Double?, rhrBase: Double?
    var night: Night?
    var day: [Point]?

    static let group = "group.de.nojo.haze"
    static func load() -> Snapshot? {
        UserDefaults(suiteName: group)?.data(forKey: "snapshot").flatMap { try? JSONDecoder().decode(Snapshot.self, from: $0) }
    }
    func save() { if let d = try? JSONEncoder().encode(self) { UserDefaults(suiteName: Self.group)?.set(d, forKey: "snapshot") } }

    // Prognosewert etwa `minutes` nach dem Messwert.
    func ahead(_ minutes: Double) -> Point? {
        forecast?.min { abs($0.time.timeIntervalSince(time) - minutes * 60) < abs($1.time.timeIntervalSince(time) - minutes * 60) }
    }
}

// Neuester Wert aus der Share-Rohantwort, für das Widget (die App wertet über shared/sync/dexcom-share.mjs aus).
enum ShareLatest {
    private static let trends = ["DoubleUp": "⇈", "SingleUp": "↑", "FortyFiveUp": "↗", "Flat": "→", "FortyFiveDown": "↘", "SingleDown": "↓", "DoubleDown": "⇊"]
    private static let byNumber = [nil, "DoubleUp", "SingleUp", "FortyFiveUp", "Flat", "FortyFiveDown", "SingleDown", "DoubleDown"]

    static func parse(_ raw: Any) -> (time: Date, value: Double, arrow: String?)? {
        let rows = (raw as? [[String: Any]] ?? []).compactMap { r -> (Date, Double, String?)? in
            guard let wt = r["WT"] as? String, let ms = wt.split(whereSeparator: { !$0.isNumber }).first.flatMap({ Double($0) }),
                  let v = r["Value"] as? Double, (39...401).contains(v) else { return nil }
            let name = (r["Trend"] as? String) ?? (r["Trend"] as? Int).flatMap { byNumber.indices.contains($0) ? byNumber[$0] : nil }
            return (Date(timeIntervalSince1970: ms / 1000), v, name.flatMap { trends[$0] })
        }
        return rows.max { $0.0 < $1.0 }
    }
}
