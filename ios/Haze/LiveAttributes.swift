import ActivityKit
import Foundation

// Eine einzige Live-Aktivität; die Ansicht wechselt über `mode` (docs/design/widget-vorschau.html, Reiter Einstellungen).
// Neu starten geht ohne Server nur im Vordergrund, den Inhalt wechseln darf Haze auch im Hintergrund (Live.swift).
// Zeigt nur Daten und Auswertungen, keine Ratschläge. Der Zustand bleibt deutlich unter den 4 KB, die iOS erlaubt.
struct HazeLive: ActivityAttributes {
    enum Mode: String, Codable, Hashable, CaseIterable, Identifiable {
        case training, ketone, basal, nacht, glukose
        var id: String { rawValue }
    }
    enum Size: String, Codable, Hashable, CaseIterable { case klein, mittel, gross }
    enum Left: String, Codable, Hashable, CaseIterable { case wert, wertPfeil }
    enum Right: String, Codable, Hashable, CaseIterable { case aenderung, pfeil, puls, laufzeit, keton, basal }

    struct KetonePoint: Codable, Hashable { var time: Date, value: Double }
    // Unterste Zeile der Basal-Ansicht, je nach Lage: Puls gegen Ruhe oder HRV im eigenen Bereich.
    struct Context: Codable, Hashable { var kind: String, label: String, value: String, alert: Bool }

    struct ContentState: Codable, Hashable {
        var mode: Mode
        var size: Size
        var left: Left
        var right: Right
        var value: Double
        var time: Date
        var arrow: String?
        var delta: String?
        var hour: [Double]          // letzte Stunde im 5-min-Takt
        var long: [Double]          // letzte 3 Stunden im 5-min-Takt
        var iob: Double?
        var bpm: Int?
        var hard: Bool              // Puls in der Zone „hart“ (ab 130, shared/analysis/effort.mjs)
        var start: Date?            // Training seit
        var after: Bool             // Training vorbei, bis 2 h danach
        var ketone: Double?
        var ketoneAt: Date?
        var ketones: [KetonePoint]
        var highSince: Date?        // über 250 seit (oder „Krank“ seit)
        var basalNow: Double?
        var basalProfile: Double?
        var basalNeed: Double?      // Prozent gegen das Profil, aus der Basal-Analyse
        var basalBars: [Double]     // abgegeben, 15-min-Mittel der letzten 6 h
        var context: Context?
    }
}
