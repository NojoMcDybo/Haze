import AVFoundation
import Observation
import AppIntents
import SwiftUI

// Haze spricht selbst, ohne Mitteilung und ohne Vibration: nur über Kopfhörer, AirPods oder CarPlay, mischt sich in andere
// Wiedergabe und macht sie kurz leiser. Regelmäßig (jeder, jeder 2., jeder 3. Wert, alle 15 min) und sofort bei schneller Änderung.
@MainActor @Observable
final class Speaker {
    enum Every: String, CaseIterable { case jeden, zweiter, dritter, viertelstunde, aus
        var title: String { ["jeden": "jeden", "zweiter": "jeden 2.", "dritter": "jeden 3.", "viertelstunde": "alle 15′", "aus": "aus"][rawValue] ?? rawValue }
    }
    enum Say: String, CaseIterable { case wert, aenderung, richtung
        var title: String { ["wert": "Wert", "aenderung": "+ Änderung", "richtung": "+ Richtung"][rawValue] ?? rawValue }
    }

    @ObservationIgnored @AppStorage("speakOn") var on = false
    @ObservationIgnored @AppStorage("speakTraining") var onlyTraining = true
    @ObservationIgnored @AppStorage("speakEvery") var every = Every.zweiter
    @ObservationIgnored @AppStorage("speakChange") var onChange = true
    @ObservationIgnored @AppStorage("speakThreshold") var threshold = 7
    @ObservationIgnored @AppStorage("speakSay") var say = Say.aenderung
    @ObservationIgnored @AppStorage("speakHeadphones") var headphones = true
    @ObservationIgnored @AppStorage("speakCar") var car = true

    @ObservationIgnored private let synth = AVSpeechSynthesizer()
    @ObservationIgnored private var count = 0
    @ObservationIgnored private var lastTime: Date?
    @ObservationIgnored private var spokenAt: Date?

    // Ausgabe passt? Nur Kopfhörer/AirPods und CarPlay, nie der Lautsprecher des iPhones.
    var routeOK: Bool {
        let ports = AVAudioSession.sharedInstance().currentRoute.outputs.map(\.portType)
        let phones: [AVAudioSession.Port] = [.headphones, .bluetoothA2DP, .bluetoothHFP, .bluetoothLE]
        return ports.contains { (headphones && phones.contains($0)) || (car && $0 == .carAudio) }
    }

    // Neuer Messwert (einmal je Wert). `change` = Änderung zum vorherigen Wert, nur wenn höchstens 5 min dazwischen liegen.
    func newValue(_ value: Double, time: Date, change: Double?, arrow: String?, training: Bool) {
        guard on, time != lastTime else { return }
        lastTime = time
        count += 1
        guard !onlyTraining || training, routeOK else { return }
        let fast = onChange && abs(change ?? 0) >= Double(threshold)
        let regular: Bool = switch every {
        case .jeden: true
        case .zweiter: count % 2 == 0
        case .dritter: count % 3 == 0
        case .viertelstunde: spokenAt.map { time.timeIntervalSince($0) >= 15 * 60 - 30 } ?? true
        case .aus: false
        }
        if fast || regular { speak(value, change: change, arrow: arrow, at: time) }
    }

    func speak(_ value: Double, change: Double?, arrow: String?, at time: Date = .now) {
        var text = "\(Int(value))"
        switch say {
        case .wert: break
        case .aenderung: if let c = change, c != 0 { text += ", \(c > 0 ? "plus" : "minus") \(Int(abs(c).rounded()))" }
        case .richtung: if let a = arrow.flatMap(Self.words) { text += ", \(a)" }
        }
        let s = AVAudioSession.sharedInstance()
        try? s.setCategory(.playback, mode: .voicePrompt, options: [.mixWithOthers, .duckOthers])
        try? s.setActive(true)
        let u = AVSpeechUtterance(string: text)
        u.voice = AVSpeechSynthesisVoice(language: "de-DE")
        synth.speak(u)
        spokenAt = time
        // Andere Wiedergabe nach der Ansage wieder laut.
        Task {
            try? await Task.sleep(for: .seconds(4))
            if !synth.isSpeaking { try? s.setActive(false, options: .notifyOthersOnDeactivation) }
        }
    }

    static func words(_ arrow: String) -> String? {
        ["⇈": "steigt stark", "↑": "steigt", "↗": "steigt leicht", "→": "gleichbleibend", "↘": "fällt leicht", "↓": "fällt", "⇊": "fällt stark"][arrow]
    }
}

struct SpeakSettings: View {
    @Environment(Model.self) private var model
    let back: () -> Void
    @AppStorage("speakOn") private var on = false
    @AppStorage("speakTraining") private var onlyTraining = true
    @AppStorage("speakEvery") private var every = Speaker.Every.zweiter
    @AppStorage("speakChange") private var onChange = true
    @AppStorage("speakThreshold") private var threshold = 7
    @AppStorage("speakSay") private var say = Speaker.Say.aenderung
    @AppStorage("speakHeadphones") private var headphones = true
    @AppStorage("speakCar") private var car = true

    var body: some View {
        Fitting {
            VStack(alignment: .leading, spacing: 0) {
                Button(action: back) {
                    Label("Einstellungen", systemImage: "chevron.left").font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.ink2)
                }
                .buttonStyle(Press())
                Text("Siri und AirPods").font(.system(size: 22, weight: .heavy)).kerning(-0.6).padding(.top, 10)
                head("SIRI")
                group {
                    ForEach(["Hey Siri, Haze-Wert", "Hey Siri, wie ist mein Haze-Wert", "Hey Siri, Haze Zucker"], id: \.self) { p in
                        row(p, icon: p == "Hey Siri, Haze-Wert" ? .drop : nil) { EmptyView() }
                        if p != "Hey Siri, Haze Zucker" { Divider() }
                    }
                }
                cap("Siri sagt Wert, Pfeil und Änderung und zeigt die letzte Stunde. Geht auch gesperrt und mit AirPods. Ob Siri die Sätze auf Deutsch erkennt, ist noch nicht geprüft.")
                ShortcutsLink().shortcutsLinkStyle(.automaticOutline).padding(.top, 12)
                head("VORLESEN ÜBER AIRPODS")
                group {
                    row("Werte vorlesen") { Toggle("Werte vorlesen", isOn: $on).labelsHidden() }
                    Divider()
                    row("Wann") { Seg(options: [("im Training", true), ("immer", false)], value: $onlyTraining) }
                }
                cap("Haze spricht selbst. Es kommt keine Mitteilung, und das iPhone vibriert nicht.")
                head("REGELMÄSSIG")
                Seg(options: Speaker.Every.allCases.map { ($0.title, $0) }, value: $every)
                cap("„jeden 2.“ heißt alle 10 Minuten.")
                head("BEI ÄNDERUNG")
                group {
                    row("Sofort ansagen") { Toggle("Sofort ansagen", isOn: $onChange).labelsHidden() }
                    Divider()
                    row("ab einer Änderung von") {
                        Stepper("Schwelle", value: $threshold, in: 3...30).labelsHidden()
                            .sensoryFeedback(.selection, trigger: threshold)
                        Text("\(threshold)").font(.system(size: 17, weight: .bold)).monospacedDigit().frame(minWidth: 26)
                    }
                }
                cap("mg/dl in 5 Minuten. Mit „aus“ oben kommt nur diese Ansage.")
                head("ANSAGE")
                Seg(options: Speaker.Say.allCases.map { ($0.title, $0) }, value: $say)
                cap(say == .wert ? "„65“" : say == .aenderung ? "„65, minus 8“" : "„65, fällt“")
                head("AUSGABE")
                group {
                    row("AirPods und Kopfhörer", icon: .head) { Toggle("AirPods und Kopfhörer", isOn: $headphones).labelsHidden() }
                    Divider()
                    row("CarPlay") { Toggle("CarPlay", isOn: $car).labelsHidden() }
                }
                cap("Über den Lautsprecher des iPhones sagt Haze nichts an. Ob iOS Haze im Hintergrund oft genug weckt, hängt vom Puls der Uhr ab und ist nicht geprüft.")
                Button { model.speakNow() } label: {
                    Text("Jetzt probehören").font(.system(size: 15, weight: .bold)).frame(maxWidth: .infinity, minHeight: 46)
                        .background(Theme.card, in: .rect(cornerRadius: 15))
                }
                .buttonStyle(Press(feel: .primary)).foregroundStyle(Theme.ink).padding(.top, 14)
            }
            .padding(.horizontal, 20)
            .sensoryFeedback(.selection, trigger: on)
            .sensoryFeedback(.selection, trigger: onChange)
        }
    }

    private func group<C: View>(@ViewBuilder _ c: () -> C) -> some View {
        VStack(spacing: 0) { c() }.padding(.horizontal, 15).background(Theme.card, in: .rect(cornerRadius: 15)).padding(.top, 14)
    }
    private func row<C: View>(_ title: String, icon: Folio? = nil, @ViewBuilder _ c: () -> C) -> some View {
        HStack(spacing: 10) {
            if let icon { FolioIcon(icon: icon, size: 20, color: Theme.ink2) }
            Text(title).font(.system(size: 15))
            Spacer(minLength: 8)
            c()
        }
        .padding(.vertical, 9)
    }
    private func head(_ s: String) -> some View {
        Text(s).font(Theme.mono(10)).tracking(1.6).foregroundStyle(Theme.ink3).padding(.top, 18).padding(.bottom, 8)
    }
    private func cap(_ s: String) -> some View { Text(s).font(.caption).foregroundStyle(Theme.ink3).padding(.top, 8) }
}
