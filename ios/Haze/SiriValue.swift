import AppIntents
import SwiftUI

// „Hey Siri, Haze-Wert“: Wert, Pfeil und Änderung als Antwort, dazu die letzte Stunde als Punkte. Liest die Momentaufnahme
// der App (alle 5 min neu, solange Haze läuft); ist sie älter als 15 min, sagt Siri das dazu.
struct HazeValueIntent: AppIntent {
    static var title: LocalizedStringResource = "Haze-Wert"
    static var description = IntentDescription("Sagt den aktuellen Glukosewert mit Richtung und Änderung.")

    func perform() async throws -> some IntentResult & ProvidesDialog & ShowsSnippetView {
        // Ein Rückgabetyp für beide Fälle: ohne Momentaufnahme ein leerer Ausschnitt.
        let s = Snapshot.load() ?? Snapshot(time: .distantPast, value: 0, arrow: nil, delta: nil, source: "", recent: [])
        guard s.value > 0 else {
            return .result(dialog: "Haze hat noch keinen Wert.") { SiriSnippet(value: 0, arrow: nil, delta: nil, stale: true, hour: []) }
        }
        let prev = s.recent.dropLast().last { s.time.timeIntervalSince($0.time) > 0 }
        let change = prev.flatMap { s.time.timeIntervalSince($0.time) <= 1200 ? s.value - $0.value : nil }
        let age = Int(Date.now.timeIntervalSince(s.time) / 60)
        var text = "\(Int(s.value))"
        if let a = s.arrow.flatMap(Speaker.words) { text += ", \(a)" }
        if let c = change, c != 0 { text += ", \(c > 0 ? "plus" : "minus") \(Int(abs(c).rounded()))" }
        if age >= 15 { text += ". Veraltet, vor \(age) Minuten" }
        let delta = change.map { d in d == 0 ? "±0" : (d > 0 ? "+" : "−") + String(Int(abs(d).rounded())) }
        return .result(dialog: IntentDialog(stringLiteral: text)) {
            SiriSnippet(value: s.value, arrow: s.arrow, delta: delta, stale: age >= 15,
                        hour: s.recent.filter { $0.time > s.time.addingTimeInterval(-3600) }.map(\.value))
        }
    }
}

struct SiriSnippet: View {
    let value: Double, arrow: String?, delta: String?, stale: Bool, hour: [Double]
    var body: some View {
        HStack(spacing: 14) {
            HStack(spacing: 5) {
                Text("\(Int(value))").font(.system(size: 44, weight: .bold)).kerning(-1.6).monospacedDigit()
                    .strikethrough(stale).opacity(stale ? 0.45 : 1)
                Text(arrow ?? "").font(.system(size: 20, weight: .semibold))
                Text(stale ? "veraltet" : delta ?? "").font(.system(size: 14, design: .monospaced)).foregroundStyle(stale ? Tone.high : Tone.ink2)
            }
            .foregroundStyle(Tone.of(value))
            Dots(values: hour, r: 2.6).frame(height: 54)
        }
        .padding(16)
        .background(Tone.card)
    }
}

struct HazeShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: HazeValueIntent(), phrases: [
            "\(.applicationName)-Wert", "\(.applicationName) Wert", "Wie ist mein \(.applicationName)-Wert", "\(.applicationName) Zucker",
        ], shortTitle: "Haze-Wert", systemImageName: "drop")
    }
}
