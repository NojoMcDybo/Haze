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
                    pump
                    controlIQ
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
