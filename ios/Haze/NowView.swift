import Charts
import SwiftUI

struct NowView: View {
    @Environment(Model.self) private var model
    @State private var hours = 6

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    if let error = model.error { Card { Label(error, systemImage: "exclamationmark.triangle").font(.footnote) } }
                    value
                    effort
                    recovery
                    pump
                    controlIQ
                    basal
                    history
                }
                .padding(.horizontal)
                .padding(.bottom, 24)
            }
            .refreshable { await model.refresh(health: true) }
            .background(Backdrop())
            .navigationTitle("Haze")
        }
    }

    @ViewBuilder private var value: some View {
        if let c = model.current {
            Card {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(c.value.whole)
                        .font(.system(size: 84, weight: .semibold, design: .rounded))
                        .foregroundStyle(Ink.glucose(c.value))
                        .contentTransition(.numericText(value: c.value))
                    if let arrow = c.arrow { Text(arrow).font(.system(size: 44, weight: .medium)) }
                    Spacer()
                    Text("mg/dL").font(.subheadline).foregroundStyle(.secondary)
                }
                .accessibilityElement(children: .combine)
                Text(c.status).font(.headline)
                Text([c.delta, c.age].compactMap { $0 }.joined(separator: " · "))
                    .font(.subheadline).foregroundStyle(c.stale ? Ink.high : .secondary)
                Label(c.source == "simulation" ? "Simulierte Daten (Entwicklermodus)" : c.source == "share" ? "Live über Dexcom Share" : "Aus Apple Health (bis 3 Stunden verzögert)",
                      systemImage: c.source == "simulation" ? "wand.and.stars" : c.source == "share" ? "dot.radiowaves.left.and.right" : "heart.text.square")
                    .font(.footnote).foregroundStyle(.secondary)
                if let e = model.shareError { Text("Dexcom Share: \(e)").font(.footnote).foregroundStyle(Ink.high) }
            }
            .animation(.smooth, value: c.value)
        } else if model.loading {
            Card { ProgressView("Lese Apple Health …").frame(maxWidth: .infinity) }
        } else {
            Card(title: "Noch keine Werte") {
                Text("Haze liest Glukose aus Apple Health (Dexcom G7 schreibt dort mit etwa 3 Stunden Verzug). Für den aktuellen Wert trägst du unter Einstellungen Dexcom Share ein.")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
        }
    }

    private var effort: some View {
        Card(title: "Belastung") {
            switch model.heart.state {
            case .off:
                Button("Puls der Uhr verbinden", systemImage: "heart") { model.heart.start() }
                Text("Am Forerunner „Herzfrequenz übertragen“ einschalten. Haze zeigt dann, was dein Zucker bei so einem Puls und so einem Startwert bisher meist getan hat.")
                    .font(.footnote).foregroundStyle(.secondary)
            case .searching:
                HStack { ProgressView(); Text("Suche Pulssender …").foregroundStyle(.secondary); Spacer(); Button("Stopp") { model.heart.stop() } }
            case .unavailable(let message):
                Text(message).font(.subheadline).foregroundStyle(Ink.high)
                Button("Erneut versuchen") { model.heart.start() }
            case .connected(let name):
                HStack(alignment: .firstTextBaseline) {
                    Text(model.heart.bpm.map { "\($0)" } ?? "–").font(.system(size: 40, weight: .semibold, design: .rounded))
                    Text("bpm").foregroundStyle(.secondary)
                    Spacer()
                    if let o = model.outlook { Text(o.zone).font(.headline) }
                }
                if let o = model.outlook { horizons(o) } else {
                    Text(model.current == nil ? "Kein aktueller Zuckerwert." : "Sammle 3 Minuten Puls …").font(.subheadline).foregroundStyle(.secondary)
                }
                HStack {
                    Text(name).font(.footnote).foregroundStyle(.secondary)
                    Spacer()
                    Button("Trennen") { model.heart.stop() }.font(.footnote)
                }
            }
        }
    }

    @ViewBuilder private func horizons(_ o: Outlook) -> some View {
        let start = "\(o.band.from.whole)" + (o.band.to.map { "–\($0.whole)" } ?? "+")
        Text("Früher bei diesem Puls und Start \(start) mg/dL, ohne Bolus oder Essen davor:").font(.footnote).foregroundStyle(.secondary)
        ForEach(o.horizons) { h in
            HStack(alignment: .firstTextBaseline) {
                Text("in \(h.minutes) min").frame(width: 72, alignment: .leading)
                if let v = h.value, let c = h.change {
                    Text(v.whole).font(.headline).foregroundStyle(Ink.glucose(v))
                    Text("\(c.signedWhole) (\((h.low ?? c).signedWhole) bis \((h.high ?? c).signedWhole))").font(.subheadline).foregroundStyle(.secondary)
                } else {
                    Text("zu wenige Fälle (\(h.n))").font(.subheadline).foregroundStyle(.secondary)
                }
                Spacer()
                if let r = h.rest { Text("Ruhe \(r.signedWhole)").font(.caption).foregroundStyle(.secondary) }
            }
        }
        if let c = o.horizons.first(where: { $0.minutes == 30 })?.check, c.n > 0, let m = c.model, let same = c.same, let trend = c.trend {
            Text(c.better
                 ? "Rückwärts geprüft (\(c.n) Fälle, 30 min): trifft im Mittel auf \(m.whole) mg/dL, „bleibt gleich“ auf \(same.whole), „Trend läuft weiter“ auf \(trend.whole)."
                 : "Rückwärts geprüft: nicht besser als einfaches Fortschreiben (\(m.whole) gegen \(min(same, trend).whole) mg/dL). Nur als Einordnung lesen.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private var controlIQ: some View {
        if let ciq = model.controlIQ, ciq.check.n > 0 {
            let c = ciq.check, share = Int(((c.agreement ?? 0) * 100).rounded())
            Card(title: "Control-IQ (vermutlich)") {
                if c.shown, let e = ciq.estimate {
                    Text(e.text).font(.headline)
                    Text("Vorhersage in 30 min: \(e.predicted.whole) mg/dL (aus dem Trend). Ziel \(e.range.low.oneDecimal)–\(e.range.high.whole), Stopp unter \(e.range.stop.whole) · \(e.modeLabel)")
                        .font(.subheadline).foregroundStyle(.secondary)
                    if let a = e.autoText { Text(a.prefix(1).uppercased() + a.dropFirst()).font(.subheadline) }
                    Text("Rückwärts an \(c.n) Basal-Entscheidungen deiner Pumpe geprüft: trifft zu \(share) %. Nach Tandems veröffentlichten Regeln, Tandems eigene Vorhersage mit aktivem Insulin ist nicht öffentlich.")
                        .font(.caption).foregroundStyle(.secondary)
                } else {
                    Text("Die Schätzung trifft deine Pumpe rückwärts nur zu \(share) % (\(c.n) Entscheidungen), deshalb ausgeblendet. Was die Pumpe zuletzt wirklich tat, steht unter „Pumpe“.")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
            }
        }
    }

    // Erholung aus Garmin: HRV der letzten Nacht gegen das eigene Mittel, dazu die letzten Tageswerte.
    @ViewBuilder private var recovery: some View {
        if let b = model.body {
            Card(title: "Erholung (Garmin)") {
                if let h = b.hrv {
                    LabeledContent("HRV letzte Nacht", value: "\(h.value.whole) ms" + (h.base.map { " · Mittel \($0.whole)" } ?? ""))
                    if let base = h.base, h.value <= base * 0.85 {
                        Text("Deutlich unter deinem Mittel der 4 Wochen davor. Wie viel Basal solche Tage brauchten, steht unter „Basalbedarf“.")
                            .font(.caption).foregroundStyle(Ink.high)
                    }
                }
                if let v = b.bodyBattery { LabeledContent("Body Battery", value: "\(v.value.whole) · \(v.time.clock)") }
                if let v = b.stress { LabeledContent("Stress", value: "\(v.value.whole) · \(v.time.clock)") }
                if let v = b.readiness { LabeledContent("Trainingsbereitschaft", value: v.value.whole) }
                if let v = b.sleepScore { LabeledContent("Schlafwert", value: v.value.whole) }
                Text("Aus Garmin Connect, so aktuell wie die letzte Synchronisierung der Uhr mit der Garmin-App.").font(.footnote).foregroundStyle(.secondary)
            }
        }
    }

    // Basalbedarf je Tagesart: wie viel Control-IQ gegenüber dem Profil gegeben hat. Beschreibt, empfiehlt nichts.
    @ViewBuilder private var basal: some View {
        if let b = model.basalNeed {
            let tint: [String: Color] = ["rhr": Ink.high, "hrv": .purple, "sport": Ink.low, "after": .teal, "normal": .secondary]
            let recent = b.days.suffix(42).filter { $0.ratio != nil }
            Card(title: "Basalbedarf") {
                if let t = b.today {
                    Text("Heute: \(t.label)" + (t.ratio.map { " · bisher \(($0).signedWhole) % zum Profil" } ?? "")).font(.headline)
                    if let k = b.types.first(where: { $0.key == t.type }), let m = k.median {
                        Text("An solchen Tagen gab Control-IQ meist \((m).signedWhole) % (\((k.low ?? m).signedWhole) bis \((k.high ?? m).signedWhole) %, \(k.n) Tage).")
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                }
                Chart(recent, id: \.date) { d in
                    BarMark(x: .value("Tag", d.date), y: .value("Prozent", d.ratio ?? 0))
                        .foregroundStyle(tint[d.type] ?? .secondary)
                }
                .chartXAxis(.hidden)
                .chartYAxis { AxisMarks { v in AxisGridLine(); AxisValueLabel { if let p = v.as(Double.self) { Text("\((p).signedWhole) %") } } } }
                .frame(height: 110)
                ForEach(b.types, id: \.key) { k in
                    HStack(alignment: .firstTextBaseline) {
                        Circle().fill(tint[k.key] ?? .secondary).frame(width: 8, height: 8)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(k.label).font(.subheadline)
                            if let w = k.window, let d = k.diff {
                                Text("\(d > 0 ? "mehr" : "weniger") vor allem \(w.from)–\(w.to) Uhr").font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        Spacer()
                        if let m = k.median {
                            Text("\((m).signedWhole) %").font(.subheadline.monospacedDigit())
                            if let d = k.diff { Text("(\((d).signedWhole))").font(.caption.monospacedDigit()).foregroundStyle(.secondary) }
                        } else {
                            Text("\(k.n) Tage, zu wenig").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                if !b.switches.isEmpty {
                    Divider()
                    Text("Wechsel").font(.subheadline.weight(.semibold))
                    ForEach(b.switches.suffix(3).reversed(), id: \.start) { s in
                        let main = s.types.max { $0.value < $1.value }.flatMap { m in b.types.first { $0.key == m.key }?.label }
                        Text("\(day(s.start))–\(day(s.end)): \(s.direction == "up" ? "mehr" : "weniger") (\((s.median ?? 0).signedWhole) % statt \((s.base ?? 0).signedWhole) %)" + (main.map { ", meist \($0)" } ?? ""))
                            .font(.caption)
                    }
                }
                Text("Abgegebenes Basal gegen dein Profil je Tag, Klammer = Unterschied zu normalen Tagen. Ruhepuls erhöht = mindestens 4 über deinem Mittel der 28 Tage davor (Infekt, schlechte Erholung), HRV niedrig = Nacht davor höchstens 85 % deines Mittels (Garmin). Beschreibt nur, keine Empfehlung fürs Profil.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func day(_ key: String) -> String {
        let p = key.split(separator: "-")
        return p.count == 3 ? "\(Int(p[2]) ?? 0).\(Int(p[1]) ?? 0)." : key
    }

    @ViewBuilder private var pump: some View {
        if let p = model.pump {
            Card(title: "Pumpe") {
                if let b = p.basal, let rate = b.rate {
                    LabeledContent("Basal", value: "\(rate.units) E/h" + (b.source.map { " · \($0)" } ?? ""))
                    if let profile = b.profile, abs(profile - rate) >= 0.01 { LabeledContent("Laut Profil", value: "\(profile.units) E/h") }
                }
                if let m = p.mode, let text = m.text, text != "Normal" { LabeledContent("Modus", value: "\(text) seit \(m.since.clock)") }
                if let i = p.iob, let v = i.value { LabeledContent("Aktives Insulin", value: "\(v.units) E (\(i.time.clock))") }
                if p.closedLoop == false { Text("Control-IQ ist aus.").font(.subheadline).foregroundStyle(Ink.high) }
                Text("Stand der Pumpe: \(p.time.clock) · Tandem lädt etwa stündlich hoch").font(.footnote).foregroundStyle(.secondary)
                if let e = model.tandemError { Text("Tandem: \(e)").font(.footnote).foregroundStyle(Ink.high) }
            }
        } else if let e = model.tandemError {
            Card { Label("Tandem: \(e)", systemImage: "exclamationmark.triangle").font(.footnote) }
        }
    }

    private var history: some View {
        let now = Date.now, from = now.addingTimeInterval(-Double(hours) * 3600)
        let ahead = (model.forecast?.points ?? []).map { Snapshot.Point(time: Date(timeIntervalSince1970: $0.time / 1000), value: $0.value, lo: $0.lo, hi: $0.hi) }.filter { $0.time > now }
        let to = ahead.last?.time ?? now
        let points = model.recent.filter { $0.date >= from }
        let top = max(250, (points.map(\.value).max() ?? 0) + 20)
        return Card(title: "Verlauf") {
            Picker("Zeitraum", selection: $hours) {
                ForEach([3, 6, 12, 24], id: \.self) { Text("\($0) Std").tag($0) }
            }
            .pickerStyle(.segmented)
            if points.isEmpty {
                Text("Keine Werte in den letzten \(hours) Stunden.").font(.subheadline).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 120)
            } else {
                Chart {
                    RuleMark(y: .value("Grenze", 70.0)).foregroundStyle(Ink.low.opacity(0.5)).lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
                    RuleMark(y: .value("Grenze", 180.0)).foregroundStyle(Ink.high.opacity(0.5)).lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
                    ForEach(ahead, id: \.time) { p in
                        AreaMark(x: .value("Zeit", p.time), yStart: .value("unten", p.lo ?? p.value), yEnd: .value("oben", p.hi ?? p.value))
                            .foregroundStyle(.secondary.opacity(0.18))
                        LineMark(x: .value("Zeit", p.time), y: .value("Prognose", p.value))
                            .foregroundStyle(.secondary).lineStyle(StrokeStyle(lineWidth: 1.5, dash: [3, 3]))
                    }
                    ForEach(points) { p in
                        PointMark(x: .value("Zeit", p.date), y: .value("mg/dL", p.value))
                            .symbolSize(hours > 6 ? 10 : 22)
                            .foregroundStyle(Ink.glucose(p.value))
                    }
                }
                .chartXScale(domain: from...to)
                .chartYScale(domain: 40...top)
                .chartYAxis { AxisMarks(values: [70.0, 180, 250]) }
                .frame(height: 220)
                .animation(.smooth, value: hours)
                if let f = model.forecast, !ahead.isEmpty {
                    Text("Gestrichelt: Prognose bis 60 min (\(f.label), rückwärts \(Int(f.gain * 100)) % besser als Fortschreiben). Kennt weder Insulin noch Essen, nicht belastbar.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }
}

private extension Double {
    var signedWhole: String { (self > 0 ? "+" : self < 0 ? "−" : "±") + abs(self).whole }
    var units: String { formatted(.number.precision(.fractionLength(2))) }
    // Zeit in ms seit 1970 als Uhrzeit.
    var clock: String { Date(timeIntervalSince1970: self / 1000).formatted(date: .omitted, time: .shortened) }
}
