import SwiftUI

// Schnellwahl (Vorlage, Aktionstaste Variante B): großer grüner Knopf „Training starten“ mit Sportart, darunter Basal, Krank,
// Nacht und Keton. Öffnet sich über haze://schnellwahl, das Steuerelement „Schnellwahl“ oder die Aktionstaste.
extension Model {
    var sick: Bool { UserDefaults.standard.bool(forKey: "sick") }

    // Eine Aktion aus Schnellwahl, Steuerelement oder Siri. Zeigt nur an und schaltet Ansichten, rechnet nichts um.
    func act(_ action: String, ui: UI) {
        switch action {
        case "training":
            if case .connected = heart.state {} else { heart.start() }
            live.force(.training, hours: 3)
            ui.say("Training · Live-Aktivität zeigt Puls und Laufzeit")
        case "trainingStop":
            heart.stop()
            live.force(nil)
            ui.say("Training beendet")
        case "basal":
            live.force(.basal, hours: 6)
            ui.say("Basal live auf dem Sperrbildschirm")
        case "krank":
            let on = !sick
            UserDefaults.standard.set(on, forKey: "sick")
            UserDefaults.standard.set(on ? Date.now : nil, forKey: "sickSince")
            Task { await live.refresh() }
            ui.say(on ? "Krank an · Glukose und Ketone" : "Krank aus")
        case "nacht":
            live.force(.nacht, hours: 12)
            ui.say("Nacht für 12 Stunden")
        case "keton": ui.open(.ketone)
        case "vorlesen": speakNow()
        case "schnellwahl": ui.open(.quick)
        default: break
        }
    }

    // Vom Steuerelement hinterlegte Aktion abholen (OpenHazeIntent).
    func takePending(ui: UI) {
        let g = UserDefaults(suiteName: Snapshot.group)
        guard let a = g?.string(forKey: OpenHazeIntent.key) else { return }
        g?.removeObject(forKey: OpenHazeIntent.key)
        act(a, ui: ui)
    }
}

struct QuickMenu: View {
    @Environment(Model.self) private var model
    @Environment(UI.self) private var ui
    @AppStorage("sport") private var sport = "offen"
    private static let sports = ["offen", "Kraft", "Akrobatik", "Lauf", "Rad"]

    var body: some View {
        let training: Bool = { if case .connected = model.heart.state { return true }; return false }()
        let ketone = KetoneLog.all().last { $0.kind == "blood" }
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                (Text("haze").foregroundStyle(Theme.ink) + Text(".").foregroundStyle(Tone.range)).font(.system(size: 17, weight: .heavy)).kerning(-0.5)
                Dots(values: Array(model.recent.suffix(12).map(\.value)), r: 2, fog: false).frame(height: 26)
                if let c = model.current {
                    Text("\(Int(c.value))").font(.system(size: 24, weight: .heavy)).kerning(-0.8).monospacedDigit().foregroundStyle(Ink.now(c.value))
                    Text(c.arrow ?? "").font(.system(size: 17, weight: .bold))
                }
            }
            .padding(.horizontal, 14).padding(.vertical, 10)
            .background(Theme.card, in: .rect(cornerRadius: 20))

            Button { model.act(training ? "trainingStop" : "training", ui: ui); ui.close() } label: {
                VStack(alignment: .leading, spacing: 16) {
                    HStack(spacing: 14) {
                        Circle().fill(training ? Tone.low : Tone.train).frame(width: 60, height: 60)
                            .overlay { FolioIcon(icon: training ? .stop : .bolt, size: 30, color: Color(red: 0.055, green: 0.165, blue: 0.11)) }
                            .shadow(color: (training ? Tone.low : Tone.train).opacity(0.45), radius: 12, y: 8)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(training ? "Training beenden" : "Training starten").font(.system(size: 23, weight: .heavy)).kerning(-0.5)
                            Text(training ? "Puls der Uhr trennen" : "Sportart optional").font(.system(size: 12.5)).foregroundStyle(Theme.ink2)
                        }
                        Spacer(minLength: 0)
                    }
                    if !training {
                        HStack(spacing: 6) {
                            ForEach(Self.sports, id: \.self) { s in
                                Button { sport = s } label: {
                                    Text(s).font(.system(size: 13, weight: .semibold)).padding(.horizontal, 12).padding(.vertical, 7)
                                        .foregroundStyle(sport == s ? Tone.train : Theme.ink)
                                        .background(sport == s ? Color(red: 0.055, green: 0.165, blue: 0.11) : Theme.ink.opacity(0.12), in: .rect(cornerRadius: 12))
                                }
                                .buttonStyle(Press(feel: .none))
                            }
                        }
                        .sensoryFeedback(.selection, trigger: sport)
                    }
                }
                .padding(18).frame(maxWidth: .infinity, alignment: .leading)
                .background(RadialGradient(colors: [Tone.train.opacity(0.33), Tone.train.opacity(0.07), Theme.card], center: .topLeading, startRadius: 0, endRadius: 360),
                            in: .rect(cornerRadius: 28))
                .overlay { RoundedRectangle(cornerRadius: 28).strokeBorder(Tone.train.opacity(0.5), lineWidth: 1.5) }
            }
            .buttonStyle(Press(feel: .primary))
            .foregroundStyle(Theme.ink)

            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible())], spacing: 10) {
                tile(.basal, "Basal", Tone.range, "live auf dem Sperrbildschirm") { model.act("basal", ui: ui); ui.close() }
                tile(.sick, model.sick ? "Krank · an" : "Krank", Tone.sick, "Glukose + Ketone") { model.act("krank", ui: ui) }
                tile(.moon, "Nacht", Tone.night, "bis 12 h") { model.act("nacht", ui: ui); ui.close() }
                tile(.ketone, "Keton", Tone.ket, ketone.map { "zuletzt \(num($0.value)) · \($0.time.formatted(.relative(presentation: .numeric)))" } ?? "eintragen") {
                    model.act("keton", ui: ui)
                }
            }
            Button { model.act("vorlesen", ui: ui) } label: {
                HStack(spacing: 12) {
                    FolioIcon(icon: .volume, size: 22, color: Theme.ink)
                    Text("Wert vorlesen").font(.system(size: 16, weight: .bold))
                    Spacer()
                    if let c = model.current { Text("\(Int(c.value)) \(c.arrow ?? "")").font(Theme.mono(13)).foregroundStyle(Theme.ink2) }
                }
                .padding(.horizontal, 16).frame(minHeight: 54).background(Theme.card, in: .rect(cornerRadius: 18))
            }
            .buttonStyle(Press(feel: .tap)).foregroundStyle(Theme.ink)
        }
        .padding(.horizontal, 16)
    }

    private func tile(_ icon: Folio, _ title: String, _ c: Color, _ sub: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 14) {
                Circle().fill(c).frame(width: 50, height: 50)
                    .overlay { FolioIcon(icon: icon, size: 25, color: Color(white: 0.06)) }
                    .shadow(color: c.opacity(0.35), radius: 9, y: 6)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.system(size: 17, weight: .heavy)).kerning(-0.3)
                    Text(sub).font(.system(size: 12)).foregroundStyle(Theme.ink2).lineLimit(1).minimumScaleFactor(0.8)
                }
            }
            .padding(16).frame(maxWidth: .infinity, minHeight: 118, alignment: .leading)
            .background(LinearGradient(colors: [c.opacity(0.18), c.opacity(0.05)], startPoint: .topLeading, endPoint: .bottomTrailing), in: .rect(cornerRadius: 24))
            .overlay { RoundedRectangle(cornerRadius: 24).strokeBorder(c.opacity(0.33), lineWidth: 1) }
        }
        .buttonStyle(Press(feel: .tap))
        .foregroundStyle(Theme.ink)
    }
}
