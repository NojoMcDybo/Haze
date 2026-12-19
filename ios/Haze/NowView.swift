import Charts
import SwiftUI

// Jetzt: Wert und Verlauf wie Nebel, darunter, was Haze dazu weiß, als Zeilen oder Kacheln.
struct NowPage: View {
    @Environment(Model.self) private var model
    @Environment(UI.self) private var ui
    @AppStorage("nowView") private var view = "rows"
    @AppStorage("forecast") private var forecastOn = false
    @State private var hours = 3
    @State private var pick: Model.Point?
    let inset: EdgeInsets

    var body: some View {
        let ahead = forecastOn ? (model.forecast?.points ?? []) : []
        PageScroll(inset: inset, reportsScroll: true, refresh: {
            await model.refresh(health: true)
            if let c = model.current { ui.say("Neu geladen · \(c.value.whole) mg/dL") }
        }) {
            PageTitle(text: "haze.")
            readout
            GlucoseChart(hours: Double(hours), ahead: ahead.isEmpty ? 15 : 60, points: model.recent, forecast: ahead, now: .now, pick: $pick)
                .padding(.horizontal, 8).padding(.top, 12).padding(.bottom, 4)
                .sensoryFeedback(.selection, trigger: pick?.date)
                .task(id: pick?.date) {
                    guard pick != nil else { return }
                    try? await Task.sleep(for: .seconds(6))
                    if !Task.isCancelled { withAnimation(.easeOut(duration: 0.25)) { pick = nil } }
                }
                .onChange(of: hours) { pick = nil }
                .background(Theme.card, in: .rect(cornerRadius: 22))
                .animation(.spring(duration: 0.62, bounce: 0), value: hours)
                .animation(.spring(duration: 0.62, bounce: 0), value: ahead.isEmpty)
            Seg(options: [("3 Std", 3), ("6", 6), ("12", 12), ("24", 24)], value: $hours)
                .frame(maxWidth: .infinity)
                .padding(.top, 11)
            MealRows()
            Head(label: "Dazu") { ViewSwitch(value: $view) }
            Facts(items: facts, tiles: view == "tiles") { ui.open(.detail($0)) }
            // Platz für den Aufnahmeknopf im Glas (MealRecorder)
            Color.clear.frame(height: 110)
        }
    }

    @ViewBuilder private var readout: some View {
        if let c = model.current {
            let tone = Ink.now(c.value)
            VStack(spacing: 0) {
                HStack(alignment: .center, spacing: 12) {
                    Color.clear.frame(maxWidth: .infinity, maxHeight: 1)
                    Text(c.value.whole)
                        .font(.system(size: 88, weight: .heavy)).kerning(-5).monospacedDigit()
                        .foregroundStyle(tone)
                        .contentTransition(.numericText(value: c.value))
                        .lineLimit(1).fixedSize()
                    HStack(spacing: 12) {
                        if let t = Trend(c.arrow) { arrow(t, tone) }
                        if let d = delta { Text(d).font(Theme.mono(17, .medium)).foregroundStyle(Theme.ink2).padding(.leading, -4) }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                Text("mg/dL · \(source(c.source))".uppercased())
                    .font(Theme.mono(10)).tracking(2).foregroundStyle(Theme.ink3)
                    .padding(.top, 13)
            }
            .padding(.top, 22).padding(.bottom, 8)
            .animation(.smooth(duration: 1.2), value: c.value)
            .accessibilityElement(children: .combine)
            TimelineView(.periodic(from: .now, by: 30)) { tl in
                Text(behind(c.date, tl.date)).font(.system(size: 12.5)).foregroundStyle(c.stale ? Theme.high : Theme.ink3)
                    .frame(maxWidth: .infinity)
            }
            .padding(.bottom, 10)
        } else if model.loading {
            ProgressView("Lese Apple Health …").frame(maxWidth: .infinity, minHeight: 160)
        } else {
            Card(title: "Noch keine Werte") {
                Text("Haze liest Glukose aus Apple Health (Dexcom G7 schreibt dort mit etwa 3 Stunden Verzug). Für den aktuellen Wert verbindest du oben rechts unter Einstellungen Dexcom Share.")
                    .font(.subheadline).foregroundStyle(Theme.ink2)
            }
            .padding(.vertical, 12)
        }
    }

    // Pfeil zeigt nach oben und dreht sich in sieben Stufen, doppelt bei schnell (Nebel TREND_DEG).
    private func arrow(_ t: Trend, _ tone: Color) -> some View {
        HStack(spacing: -9) {
            ForEach(0..<(t.double ? 2 : 1), id: \.self) { _ in Image(systemName: "arrow.up").font(.system(size: 27, weight: .bold)) }
        }
        .foregroundStyle(tone)
        .rotationEffect(.degrees(t.deg))
        .animation(.spring(duration: 0.9, bounce: 0), value: t.deg)
        .accessibilityLabel(t.label)
    }

    private var delta: String? {
        let r = model.recent.suffix(2)
        guard r.count == 2, let a = r.first, let b = r.last, b.date.timeIntervalSince(a.date) <= 1200 else { return nil }
        let d = (b.value - a.value).rounded()
        return d == 0 ? "0" : (d > 0 ? "+" : "−") + abs(d).whole
    }

    private func source(_ s: String) -> String { s == "simulation" ? "Simulation" : s == "share" ? "Dexcom Share" : s == "g7" ? "G7 direkt" : "Apple Health" }

    private func behind(_ t: Date, _ now: Date) -> String {
        let m = max(0, Int(now.timeIntervalSince(t) / 60))
        if m < 1 { return "letzter Messwert gerade eben" }
        return m < 60 ? "letzter Messwert vor \(m) min" : "letzter Messwert vor \(m / 60) h \(m % 60) min"
    }

    private var facts: [Fact] {
        var out: [Fact] = []
        if let p = model.pump {
            if let b = p.basal, let rate = b.rate {
                let sub = p.closedLoop == false ? "Control-IQ aus" : [b.source, "Stand \(p.time.clock)"].compactMap { $0 }.joined(separator: " · ")
                out.append(Fact(id: "pump", detail: "pump", icon: "chart.bar.fill", title: "Pumpe", sub: sub, value: "\(rate.units) E/h",
                                tileLabel: "Basal", tileValue: rate.units, tileSub: "E/h · \(b.source ?? "Pumpe")", tint: p.closedLoop == false ? Theme.high : nil))
            }
            if let i = p.iob, let v = i.value {
                out.append(Fact(id: "iob", detail: "pump", icon: "drop.halffull", title: "Insulin aktiv", sub: "Stand \(i.time.clock)", value: "\(v.oneDecimal) E",
                                tileValue: v.oneDecimal, tileSub: "E · Stand \(i.time.clock)"))
            }
        } else if model.tandemCredentials == nil && !model.simulate {
            out.append(Fact(id: "invite-tandem", detail: "invite-tandem", icon: "chart.bar", title: "Pumpe", sub: "Tandem verbinden für Basal und Control-IQ", value: "+",
                            tileSub: "Tandem verbinden", invite: true))
        }
        if let ciq = model.controlIQ, ciq.check.n > 0 {
            let share = Int(((ciq.check.agreement ?? 0) * 100).rounded())
            if ciq.check.shown, let e = ciq.estimate {
                let act = ["stop": "Stopp", "decrease": "weniger", "profile": "Profil", "increase": "mehr"][e.action] ?? e.action
                out.append(Fact(id: "ciq", detail: "ciq", icon: "circle.dotted.circle", title: "Control-IQ vermutlich", sub: "trifft rückwärts \(share) %", value: act,
                                tileLabel: "Control-IQ", tileSub: "trifft \(share) %"))
            } else {
                out.append(Fact(id: "ciq", detail: "ciq", icon: "circle.dotted.circle", title: "Control-IQ", sub: "ausgeblendet, trifft nur \(share) %", value: "—",
                                tileSub: "trifft nur \(share) %"))
            }
        }
        out.append(effortFact)
        if let b = model.body, let h = b.hrv {
            let low = h.base.map { h.value <= $0 * 0.85 } ?? false
            out.append(Fact(id: "recovery", detail: "recovery", icon: "waveform.path.ecg", title: "Erholung",
                            sub: "HRV \(h.value.whole) ms" + (h.base.map { " · Ø \($0.whole)" } ?? ""), value: low ? "niedrig" : "normal",
                            tileLabel: "HRV", tileValue: h.value.whole, tileSub: "ms" + (h.base.map { " · Ø \($0.whole)" } ?? ""), tint: low ? Theme.high : nil))
        } else if let b = model.body, let bb = b.bodyBattery {
            out.append(Fact(id: "recovery", detail: "recovery", icon: "waveform.path.ecg", title: "Erholung", sub: "Body Battery · \(bb.time.clock)", value: bb.value.whole,
                            tileLabel: "Body Battery", tileSub: bb.time.clock, tint: Theme.battery))
        } else if model.garminName == nil && !model.simulate {
            out.append(Fact(id: "invite-garmin", detail: "invite-garmin", icon: "waveform.path.ecg", title: "Erholung", sub: "Garmin verbinden für HRV und Body Battery", value: "+",
                            tileSub: "Garmin verbinden", invite: true))
        }
        if let t = model.basalNeed?.today {
            let v = t.ratio.map { "\($0.signedWhole) %" } ?? "—"
            out.append(Fact(id: "basal", detail: "basal", icon: "chart.bar.xaxis", title: "Basalbedarf heute", sub: t.label + (t.ratio == nil ? "" : " · bisher"), value: v,
                            tileLabel: "Basal heute", tileSub: t.label))
        }
        return out
    }

    private var effortFact: Fact {
        let h = model.heart
        switch h.state {
        case .connected:
            let bpm = h.bpm.map { "\($0)" } ?? "–"
            if let o = model.outlook, let c = o.horizons.first(where: { $0.minutes == 30 })?.change {
                return Fact(id: "effort", detail: "effort", icon: "figure.run", title: "Belastung", sub: "Puls \(bpm) · \(o.zone)", value: "\(c.signedWhole) in 30′",
                            tileValue: c.signedWhole, tileSub: "in 30 min · Puls \(bpm)")
            }
            return Fact(id: "effort", detail: "effort", icon: "figure.run", title: "Belastung", sub: "Puls \(bpm) · sammle 3 Minuten", value: "…", tileSub: "Puls \(bpm)")
        case .searching:
            return Fact(id: "effort", detail: "effort", icon: "figure.run", title: "Belastung", sub: "suche Pulssender …", value: "…", tileSub: "suche Pulssender")
        case .unavailable:
            return Fact(id: "effort", detail: "effort", icon: "figure.run", title: "Belastung", sub: "Puls nicht verfügbar", value: "!", tileSub: "Puls nicht verfügbar", tint: Theme.high)
        case .off:
            return Fact(id: "effort", detail: "effort", icon: "figure.run", title: "Belastung", sub: "Puls der Uhr verbinden", value: "+", tileSub: "Puls verbinden", invite: true)
        }
    }
}

struct Trend {
    let deg: Double, double: Bool, label: String
    init?(_ arrow: String?) {
        switch arrow {
        case "⇈": (deg, double, label) = (0, true, "steigt schnell")
        case "↑": (deg, double, label) = (0, false, "steigt")
        case "↗": (deg, double, label) = (45, false, "steigt leicht")
        case "→": (deg, double, label) = (90, false, "gleichbleibend")
        case "↘": (deg, double, label) = (135, false, "fällt leicht")
        case "↓": (deg, double, label) = (180, false, "fällt")
        case "⇊": (deg, double, label) = (180, true, "fällt schnell")
        default: return nil
        }
    }
}

// Verlauf wie Nebel: Messpunkte statt Linie, logarithmische Achse 40–400, Zielband, 70 / 180 / 250 rechts,
// Dunst rechts vom letzten Wert (mit Prognose, wenn eingeschaltet). Zeitraum und Vorschau gleiten mit der Feder.
struct GlucoseChart: View, Animatable {
    var hours: Double
    var ahead: Double
    let points: [Model.Point]
    let forecast: [Forecast.Point]
    let now: Date
    // Angetippter Messwert: antippen wählt (nochmals antippen löst), halten und ziehen fährt durch die Werte.
    @Binding var pick: Model.Point?
    @State private var width: CGFloat = 0
    private static let padL: CGFloat = 8, padR: CGFloat = 30

    var animatableData: AnimatablePair<Double, Double> {
        get { AnimatablePair(hours, ahead) }
        set { hours = newValue.first; ahead = newValue.second }
    }

    var body: some View {
        let hold = LongPressGesture(minimumDuration: 0.18).sequenced(before: DragGesture(minimumDistance: 0))
            .onChanged { v in if case .second(true, let d?) = v { pick = nearest(d.location.x) } }
        Canvas { ctx, size in draw(ctx, size) }
            .frame(height: 206)
            .contentShape(.rect)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
            .onTapGesture { loc in
                let p = nearest(loc.x)
                pick = p?.date == pick?.date ? nil : p
            }
            .gesture(hold)
            // Mit gewähltem Wert zieht ein Wisch über den Verlauf weiter statt die Seite zu wechseln.
            .highPriorityGesture(DragGesture(minimumDistance: 2).onChanged { pick = nearest($0.location.x) }, including: pick == nil ? .subviews : .all)
            .accessibilityElement()
            .accessibilityLabel("Verlauf der letzten \(Int(hours.rounded())) Stunden")
    }

    private func nearest(_ px: CGFloat) -> Model.Point? {
        let w = width - Self.padL - Self.padR
        guard w > 0 else { return nil }
        let t0 = now.timeIntervalSince1970 - hours * 3600, t1 = now.timeIntervalSince1970 + ahead * 60
        let t = t0 + Double((px - Self.padL) / w) * (t1 - t0)
        return points.filter { $0.date.timeIntervalSince1970 >= t0 }
            .min { abs($0.date.timeIntervalSince1970 - t) < abs($1.date.timeIntervalSince1970 - t) }
    }

    private func draw(_ ctx: GraphicsContext, _ size: CGSize) {
        let padL = Self.padL, padR = Self.padR, padT: CGFloat = 12, padB: CGFloat = 20
        let t0 = now.timeIntervalSince1970 - hours * 3600, t1 = now.timeIntervalSince1970 + ahead * 60
        let w = size.width - padL - padR, h = size.height - padT - padB
        let x = { (t: Double) -> CGFloat in padL + CGFloat((t - t0) / (t1 - t0)) * w }
        let y = { (v: Double) -> CGFloat in padT + h - CGFloat(log(min(max(v, 40), 400) / 40) / log(10)) * h }

        ctx.fill(Path(CGRect(x: padL, y: y(180), width: w, height: y(70) - y(180))), with: .color(Theme.ink.opacity(0.06)))
        let rules: [(Double, Color, [CGFloat], Double)] = [(70, Theme.low, [], 0.9), (180, Theme.high, [], 0.78), (250, Theme.high, [3, 4], 0.3)]
        for (v, c, dash, o) in rules {
            var p = Path()
            p.move(to: CGPoint(x: padL, y: y(v)))
            p.addLine(to: CGPoint(x: padL + w, y: y(v)))
            ctx.stroke(p, with: .color(c.opacity(o)), style: StrokeStyle(lineWidth: 1.2, dash: dash))
            ctx.draw(Text("\(Int(v))").font(Theme.mono(10, .medium)).foregroundStyle(c.opacity(o)), at: CGPoint(x: padL + w + 8, y: y(v)), anchor: .leading)
        }

        let lastT = points.last?.date.timeIntervalSince1970 ?? now.timeIntervalSince1970
        let xf = x(lastT), xn = padL + w
        let ahead = forecast.filter { $0.time / 1000 > lastT && $0.time / 1000 <= t1 }
        if let lastV = points.last?.value, !ahead.isEmpty {
            var band = Path()
            band.move(to: CGPoint(x: xf, y: y(lastV)))
            for p in ahead { band.addLine(to: CGPoint(x: x(p.time / 1000), y: y(p.hi))) }
            for p in ahead.reversed() { band.addLine(to: CGPoint(x: x(p.time / 1000), y: y(p.lo))) }
            band.closeSubpath()
            ctx.fill(band, with: .color(Theme.ink.opacity(0.12)))
        }
        if xn - xf > 1 {
            let fog = Gradient(colors: [Theme.card.opacity(0), Theme.card.opacity(0.74), Theme.card.opacity(0.98)])
            ctx.fill(Path(CGRect(x: xf, y: padT - 8, width: xn - xf, height: h + 10)),
                     with: .linearGradient(fog, startPoint: CGPoint(x: xf, y: 0), endPoint: CGPoint(x: xn, y: 0)))
        }
        for p in ahead {
            let c = CGPoint(x: x(p.time / 1000), y: y(p.value))
            ctx.stroke(Path(ellipseIn: CGRect(x: c.x - 2.2, y: c.y - 2.2, width: 4.4, height: 4.4)), with: .color(Ink.now(p.value).opacity(0.75)), lineWidth: 1.2)
        }
        var line = Path()
        line.move(to: CGPoint(x: xf + 0.5, y: padT - 6))
        line.addLine(to: CGPoint(x: xf + 0.5, y: padT + h))
        ctx.stroke(line, with: .color(Theme.ink.opacity(0.22)), style: StrokeStyle(lineWidth: 1, dash: [2, 3]))
        if xn - xf > 14 {
            var label = ctx
            label.translateBy(x: (xf + xn) / 2 + 1, y: padT + 34)
            label.rotate(by: .degrees(-90))
            label.draw(Text(ahead.isEmpty ? "HAZE" : "PROGNOSE").font(Theme.mono(8.5, .medium)).tracking(3).foregroundStyle(Theme.ink.opacity(0.5)), at: .zero)
        }

        var dots = ctx
        dots.clip(to: Path(CGRect(x: padL - 3, y: 0, width: w + 6, height: size.height)))
        for p in points where p.date.timeIntervalSince1970 >= t0 - 300 {
            let c = CGPoint(x: x(p.date.timeIntervalSince1970), y: y(p.value))
            dots.fill(Path(ellipseIn: CGRect(x: c.x - 2.5, y: c.y - 2.5, width: 5, height: 5)), with: .color(Ink.now(p.value).opacity(pick == nil ? 1 : 0.45)))
        }
        if let p = pick, p.date.timeIntervalSince1970 >= t0 - 300 {
            let c = CGPoint(x: x(p.date.timeIntervalSince1970), y: y(p.value)), tone = Ink.now(p.value)
            var rule = Path()
            rule.move(to: CGPoint(x: c.x, y: padT - 6))
            rule.addLine(to: CGPoint(x: c.x, y: padT + h))
            ctx.stroke(rule, with: .color(Theme.ink.opacity(0.35)), lineWidth: 1)
            ctx.fill(Path(ellipseIn: CGRect(x: c.x - 7, y: c.y - 7, width: 14, height: 14)), with: .color(Theme.card))
            ctx.stroke(Path(ellipseIn: CGRect(x: c.x - 6, y: c.y - 6, width: 12, height: 12)), with: .color(tone), lineWidth: 2.5)
            ctx.fill(Path(ellipseIn: CGRect(x: c.x - 3, y: c.y - 3, width: 6, height: 6)), with: .color(tone))
            let label = ctx.resolve(Text("\(p.value.whole) · \(p.date.formatted(date: .omitted, time: .shortened))")
                .font(Theme.mono(11.5, .semibold)).foregroundStyle(Theme.paper))
            let s = label.measure(in: size), bw = s.width + 18, bh = s.height + 8
            let bx = min(max(c.x - bw / 2, padL), padL + w - bw), by = c.y - 14 - bh >= 0 ? c.y - 14 - bh : c.y + 14
            let box = CGRect(x: bx, y: by, width: bw, height: bh)
            ctx.fill(Path(roundedRect: box, cornerRadius: bh / 2), with: .color(Theme.ink))
            ctx.draw(label, at: CGPoint(x: box.midX, y: box.midY))
        }

        // Uhrzeiten zur vollen Stunde in Ortszeit, Abstand je nach Zeitraum.
        let step = (hours <= 3.5 ? 1.0 : hours <= 7 ? 2 : hours <= 13 ? 3 : 6) * 3600
        let off = Double(TimeZone.current.secondsFromGMT(for: now))
        var t = ((t0 + off) / step).rounded(.up) * step - off
        while t <= now.timeIntervalSince1970 {
            let px = x(t)
            if px > padL + 14 && px < padL + w - 8 {
                let hh = Calendar.current.component(.hour, from: Date(timeIntervalSince1970: t))
                ctx.draw(Text(String(format: "%02d:00", hh)).font(Theme.mono(10)).foregroundStyle(Theme.ink.opacity(0.55)),
                         at: CGPoint(x: px, y: size.height - 5), anchor: .bottom)
            }
            t += step
        }
    }
}

// Einzelheiten zu einer Zeile auf „Jetzt“ (Inhalt der früheren Karten).
struct NowDetail: View {
    @Environment(Model.self) private var model
    @Environment(UI.self) private var ui
    let key: String

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            switch key {
            case "pump": pump
            case "ciq": controlIQ
            case "effort": effort
            case "recovery": recovery
            case "basal": basal
            case "invite-garmin":
                Text("Mit Garmin Connect zeigt Haze hier die HRV der letzten Nacht, Body Battery und Stress. Garmin gibt das nicht an Apple Health weiter.")
                    .font(.subheadline).foregroundStyle(Theme.ink2)
                PrimaryButton(title: "Garmin verbinden") { ui.open(.settings) }
            case "invite-tandem":
                Text("Mit Tandem Source zeigt Haze Basal, aktives Insulin und den Control-IQ-Modus deiner t:slim X2, und schätzt, was Control-IQ gerade tut.")
                    .font(.subheadline).foregroundStyle(Theme.ink2)
                PrimaryButton(title: "Tandem verbinden") { ui.open(.settings) }
            default: EmptyView()
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private var effort: some View {
        switch model.heart.state {
        case .off:
            Text("Am Forerunner „Herzfrequenz übertragen“ einschalten. Haze zeigt dann, was dein Zucker bei so einem Puls und so einem Startwert bisher meist getan hat.")
                .font(.subheadline).foregroundStyle(Theme.ink2)
            PrimaryButton(title: "Puls der Uhr verbinden") { model.heart.start() }
        case .searching:
            HStack { ProgressView(); Text("Suche Pulssender …").foregroundStyle(Theme.ink2); Spacer(); Button("Stopp") { model.heart.stop() } }
        case .unavailable(let message):
            Text(message).font(.subheadline).foregroundStyle(Ink.high)
            PrimaryButton(title: "Erneut versuchen") { model.heart.start() }
        case .connected(let name):
            HStack(alignment: .firstTextBaseline) {
                Text(model.heart.bpm.map { "\($0)" } ?? "–").font(.system(size: 40, weight: .heavy)).monospacedDigit()
                Text("bpm").foregroundStyle(Theme.ink2)
                Spacer()
                if let o = model.outlook { Text(o.zone).font(.headline) }
            }
            if let o = model.outlook { horizons(o) } else {
                Text(model.current == nil ? "Kein aktueller Zuckerwert." : "Sammle 3 Minuten Puls …").font(.subheadline).foregroundStyle(Theme.ink2)
            }
            HStack {
                Text(name).font(.footnote).foregroundStyle(Theme.ink3)
                Spacer()
                Button("Trennen") { model.heart.stop() }.font(.footnote).tint(Theme.ink)
            }
        }
    }

    @ViewBuilder private func horizons(_ o: Outlook) -> some View {
        let start = "\(o.band.from.whole)" + (o.band.to.map { "–\($0.whole)" } ?? "+")
        Text("Früher bei diesem Puls und Start \(start) mg/dL, ohne Bolus oder Essen davor:").font(.footnote).foregroundStyle(Theme.ink2)
        ForEach(o.horizons) { h in
            HStack(alignment: .firstTextBaseline) {
                Text("in \(h.minutes) min").frame(width: 72, alignment: .leading)
                if let v = h.value, let c = h.change {
                    Text(v.whole).font(.headline).foregroundStyle(Ink.glucose(v))
                    Text("\(c.signedWhole) (\((h.low ?? c).signedWhole) bis \((h.high ?? c).signedWhole))").font(.subheadline).foregroundStyle(Theme.ink2)
                } else {
                    Text("zu wenige Fälle (\(h.n))").font(.subheadline).foregroundStyle(Theme.ink2)
                }
                Spacer()
                if let r = h.rest { Text("Ruhe \(r.signedWhole)").font(.caption).foregroundStyle(Theme.ink3) }
            }
        }
        if let c = o.horizons.first(where: { $0.minutes == 30 })?.check, c.n > 0, let m = c.model, let same = c.same, let trend = c.trend {
            Text(c.better
                 ? "Rückwärts geprüft (\(c.n) Fälle, 30 min): trifft im Mittel auf \(m.whole) mg/dL, „bleibt gleich“ auf \(same.whole), „Trend läuft weiter“ auf \(trend.whole)."
                 : "Rückwärts geprüft: nicht besser als einfaches Fortschreiben (\(m.whole) gegen \(min(same, trend).whole) mg/dL). Nur als Einordnung lesen.")
                .font(.caption).foregroundStyle(Theme.ink3)
        }
    }

    @ViewBuilder private var controlIQ: some View {
        if let ciq = model.controlIQ, ciq.check.n > 0 {
            let c = ciq.check, share = Int(((c.agreement ?? 0) * 100).rounded())
            if c.shown, let e = ciq.estimate {
                Text(e.text).font(.headline)
                Text("Vorhersage in 30 min: \(e.predicted.whole) mg/dL (aus dem Trend). Ziel \(e.range.low.oneDecimal)–\(e.range.high.whole), Stopp unter \(e.range.stop.whole) · \(e.modeLabel)")
                    .font(.subheadline).foregroundStyle(Theme.ink2)
                if let a = e.autoText { Text(a.prefix(1).uppercased() + a.dropFirst()).font(.subheadline) }
                Text("Rückwärts an \(c.n) Basal-Entscheidungen deiner Pumpe geprüft: trifft zu \(share) %. Nach Tandems veröffentlichten Regeln, Tandems eigene Vorhersage mit aktivem Insulin ist nicht öffentlich.")
                    .font(.caption).foregroundStyle(Theme.ink3)
            } else {
                Text("Die Schätzung trifft deine Pumpe rückwärts nur zu \(share) % (\(c.n) Entscheidungen), deshalb ausgeblendet. Was die Pumpe zuletzt wirklich tat, steht unter „Pumpe“.")
                    .font(.subheadline).foregroundStyle(Theme.ink2)
            }
        }
    }

    // Erholung aus Garmin: HRV der letzten Nacht gegen das eigene Mittel, dazu die letzten Tageswerte.
    @ViewBuilder private var recovery: some View {
        if let b = model.body {
            if let nights = b.hrvNights, nights.count >= 3 {
                ChartCard(caption: "HRV · \(nights.count) Nächte", unit: "ms") { HRVNights(nights: nights, base: b.hrv?.base)  } legend: { Legend(items: [(Theme.ink.opacity(0.2), "üblich (±15 %)"), (Theme.high, "deutlich darunter")]) }
            } else if let h = b.hrv {
                HRVBand(value: h.value, base: h.base).padding(.vertical, 4)
            }
            if let s = b.batteryToday, s.count >= 2 {
                ChartCard(caption: "Body Battery heute", unit: b.bodyBattery?.value.whole ?? "", tint: Theme.battery) { DayCurve(points: s, tint: Theme.battery, bars: false) } legend: { EmptyView() }
            }
            if let s = b.stressToday, !s.isEmpty {
                ChartCard(caption: "Stress heute", unit: b.stress?.value.whole ?? "", tint: Theme.stress) { DayCurve(points: s, tint: Theme.stress, bars: true) } legend: { EmptyView() }
            }
            VStack(spacing: 0) {
                if let h = b.hrv { KV("HRV letzte Nacht", "\(h.value.whole) ms" + (h.base.map { " · Mittel \($0.whole)" } ?? "")) }
                if let v = b.bodyBattery { KV("Body Battery", "\(v.value.whole) · \(v.time.clock)", tint: Theme.battery) }
                if let v = b.stress { KV("Stress", "\(v.value.whole) · \(v.time.clock)", tint: Theme.stress) }
                if let v = b.readiness { KV("Trainingsbereitschaft", v.value.whole) }
                if let v = b.sleepScore { KV("Schlafwert", v.value.whole) }
            }
            if let h = b.hrv, let base = h.base, h.value <= base * 0.85 {
                Text("HRV deutlich unter deinem Mittel der 4 Wochen davor. Wie viel Basal solche Tage brauchten, steht unter „Basalbedarf“.")
                    .font(.caption).foregroundStyle(Ink.high)
            }
            Text("Aus Garmin Connect, so aktuell wie die letzte Synchronisierung der Uhr mit der Garmin-App.").font(.footnote).foregroundStyle(Theme.ink3)
        }
    }

    // Basalbedarf je Tagesart: wie viel Control-IQ gegenüber dem Profil gegeben hat. Beschreibt, empfiehlt nichts.
    @ViewBuilder private var basal: some View {
        if let b = model.basalNeed {
            if let t = b.today {
                Text("Heute: \(t.label)" + (t.ratio.map { " · bisher \($0.signedWhole) % zum Profil" } ?? "")).font(.headline)
                if let k = b.types.first(where: { $0.key == t.type }), let m = k.median {
                    Text("An solchen Tagen gab Control-IQ meist \(m.signedWhole) % (\((k.low ?? m).signedWhole) bis \((k.high ?? m).signedWhole) %, \(k.n) Tage).")
                        .font(.subheadline).foregroundStyle(Theme.ink2)
                }
            }
            BasalBars(need: b, days: 42).frame(height: 110)
            ForEach(b.types, id: \.key) { k in
                HStack(alignment: .firstTextBaseline) {
                    Circle().fill(BasalBars.tint(k.key)).frame(width: 8, height: 8)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(k.label).font(.subheadline)
                        if let w = k.window, let d = k.diff {
                            Text("\(d > 0 ? "mehr" : "weniger") vor allem \(w.from)–\(w.to) Uhr").font(.caption).foregroundStyle(Theme.ink3)
                        }
                    }
                    Spacer()
                    if let m = k.median {
                        Text("\(m.signedWhole) %").font(.subheadline.monospacedDigit())
                        if let d = k.diff { Text("(\(d.signedWhole))").font(.caption.monospacedDigit()).foregroundStyle(Theme.ink3) }
                    } else {
                        Text("\(k.n) Tage, zu wenig").font(.caption).foregroundStyle(Theme.ink3)
                    }
                }
            }
            if !b.switches.isEmpty {
                Text("Wechsel").font(.subheadline.weight(.semibold)).padding(.top, 4)
                ForEach(b.switches.suffix(3).reversed(), id: \.start) { s in
                    let main = s.types.max { $0.value < $1.value }.flatMap { m in b.types.first { $0.key == m.key }?.label }
                    Text("\(dayLabel(s.start))–\(dayLabel(s.end)): \(s.direction == "up" ? "mehr" : "weniger") (\((s.median ?? 0).signedWhole) % statt \((s.base ?? 0).signedWhole) %)" + (main.map { ", meist \($0)" } ?? ""))
                        .font(.caption)
                }
            }
            Text("Abgegebenes Basal gegen dein Profil je Tag, Klammer = Unterschied zu normalen Tagen. Ruhepuls erhöht = mindestens 4 über deinem Mittel der 28 Tage davor (Infekt, schlechte Erholung), HRV niedrig = Nacht davor höchstens 85 % deines Mittels (Garmin). Beschreibt nur, keine Empfehlung fürs Profil.")
                .font(.caption).foregroundStyle(Theme.ink3)
        }
    }

    @ViewBuilder private var pump: some View {
        if let p = model.pump {
            if model.basalSteps.count >= 2 {
                ChartCard(caption: "Basal letzte 6 h", unit: "E/h") { BasalSteps(steps: model.basalSteps, until: p.time)  } legend: { Legend(items: [(Theme.range, "mehr als Profil"), (Theme.high, "weniger")], dashed: "Profil") }
            }
            VStack(spacing: 0) {
                if let b = p.basal, let rate = b.rate {
                    KV("Basal jetzt", "\(rate.units) E/h" + (b.source.map { " · \($0)" } ?? ""))
                    if let profile = b.profile, abs(profile - rate) >= 0.01 { KV("Laut Profil", "\(profile.units) E/h") }
                }
                if let i = p.iob, let v = i.value { KV("Insulin aktiv", "\(v.units) E · \(i.time.clock)") }
                if let m = p.mode, let text = m.text { KV("Modus", text == "Normal" ? text : "\(text) seit \(m.since.clock)") }
            }
            if p.closedLoop == false { Text("Control-IQ ist aus.").font(.subheadline).foregroundStyle(Ink.high) }
            Text("Stand der Pumpe: \(p.time.clock) · Tandem lädt etwa stündlich hoch").font(.footnote).foregroundStyle(Theme.ink3)
            if let e = model.tandemError { Text("Tandem: \(e)").font(.footnote).foregroundStyle(Ink.high) }
        }
    }
}

// Einzelheiten „Grafik zuerst“ (Vorschau 4, Variante B): Karte mit Beschriftung, Grafik und Legende, darunter die Werte als Zeilen.
struct ChartCard<Content: View, L: View>: View {
    let caption: String
    var unit = ""
    var tint: Color = Theme.ink3
    @ViewBuilder var content: Content
    @ViewBuilder var legend: L

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(caption.uppercased()).foregroundStyle(Theme.ink3)
                Spacer()
                Text(unit).foregroundStyle(tint)
            }
            .font(Theme.mono(9.5)).tracking(1)
            content
            legend
        }
        .padding(.horizontal, 12).padding(.top, 12).padding(.bottom, 10)
        .background(Theme.card, in: .rect(cornerRadius: 18))
    }
}

struct Legend: View {
    let items: [(Color, String)]
    var dashed: String? = nil

    var body: some View {
        HStack(spacing: 14) {
            ForEach(Array(items.enumerated()), id: \.offset) { _, i in
                HStack(spacing: 5) { RoundedRectangle(cornerRadius: 3).fill(i.0).frame(width: 9, height: 9); Text(i.1) }
            }
            if let dashed {
                HStack(spacing: 5) {
                    RoundedRectangle(cornerRadius: 2).strokeBorder(Theme.ink3, style: StrokeStyle(lineWidth: 1, dash: [2, 2])).frame(width: 9, height: 9)
                    Text(dashed)
                }
            }
        }
        .font(.system(size: 11.5)).foregroundStyle(Theme.ink2)
        .padding(.top, 2)
    }
}

// Wert als Zeile mit feiner Linie dazwischen.
struct KV: View {
    let key: String, value: String
    var tint: Color = Theme.ink
    init(_ key: String, _ value: String, tint: Color = Theme.ink) { self.key = key; self.value = value; self.tint = tint }

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(key).font(.system(size: 14)).foregroundStyle(Theme.ink)
            Spacer(minLength: 12)
            Text(value).font(Theme.mono(13, .medium)).foregroundStyle(tint).multilineTextAlignment(.trailing)
        }
        .padding(.vertical, 10).padding(.horizontal, 2)
        .overlay(alignment: .top) { Rectangle().fill(Theme.hair).frame(height: 1) }
    }
}

// Basal als Stufen: über dem Profil blau, darunter gelb, sonst grau; Profil gestrichelt.
struct BasalSteps: View {
    let steps: [Model.BasalStep]
    let until: Double

    var body: some View {
        let end = max(Date(timeIntervalSince1970: until / 1000), steps.last.map { $0.date.addingTimeInterval(300) } ?? .now)
        let spans = steps.enumerated().map { i, s in (s, i + 1 < steps.count ? steps[i + 1].date : end) }
        Chart {
            ForEach(Array(spans.enumerated()), id: \.offset) { _, p in
                RectangleMark(xStart: .value("von", p.0.date), xEnd: .value("bis", p.1), yStart: .value("0", 0.0), yEnd: .value("E/h", p.0.rate))
                    .foregroundStyle(Self.tint(p.0).opacity(0.85))
                if let pr = p.0.profile {
                    RuleMark(xStart: .value("von", p.0.date), xEnd: .value("bis", p.1), y: .value("Profil", pr))
                        .foregroundStyle(Theme.ink2).lineStyle(StrokeStyle(lineWidth: 1.2, dash: [3, 3]))
                }
            }
        }
        .chartXAxis { AxisMarks(values: .stride(by: .hour, count: 2)) { _ in AxisValueLabel(format: .dateTime.hour()) } }
        .chartYAxis { AxisMarks(position: .trailing) { v in AxisGridLine(); AxisValueLabel { if let d = v.as(Double.self) { Text(d.units) } } } }
        .frame(height: 130)
        .accessibilityLabel("Basal der letzten 6 Stunden")
    }

    static func tint(_ s: Model.BasalStep) -> Color {
        guard let p = s.profile else { return Theme.ink3 }
        return s.rate > p + 0.05 ? Theme.range : s.rate < p - 0.05 ? Theme.high : Theme.ink3
    }
}

// HRV je Nacht als Balken, üblicher Bereich (±15 % ums Mittel) als Band; deutlich darunter gelb, letzte Nacht kräftig.
struct HRVNights: View {
    let nights: [LoadResult.Body.HRVNight]
    let base: Double?

    var body: some View {
        Chart {
            ForEach(Array(nights.enumerated()), id: \.offset) { i, n in
                BarMark(x: .value("Nacht", dayLabel(n.night)), y: .value("ms", n.value), width: .ratio(0.7))
                    .foregroundStyle((base.map { n.value < $0 * 0.85 } ?? false) ? Theme.high : Theme.ink.opacity(i == nights.count - 1 ? 1 : 0.5))
                    .cornerRadius(3)
            }
        }
        .chartXAxis(.hidden)
        .chartYAxis { AxisMarks(position: .trailing) }
        .yBand(base.map { $0 * 0.85 }, base.map { $0 * 1.15 }, Theme.ink.opacity(0.08))
        .frame(height: 110)
    }
}

// Tagesverlauf seit Mitternacht bis 24 Uhr: Body Battery als Linie, Stress als Balken je Stunde.
struct DayCurve: View {
    let points: [[Double]]
    let tint: Color
    let bars: Bool

    var body: some View {
        let start = Calendar.current.startOfDay(for: .now), end = start.addingTimeInterval(86400)
        let pts = points.compactMap { $0.count == 2 ? (Date(timeIntervalSince1970: $0[0] / 1000), $0[1]) : nil }
        Chart {
            ForEach(Array(pts.enumerated()), id: \.offset) { _, p in
                if bars {
                    BarMark(x: .value("Stunde", p.0, unit: .hour), y: .value("Wert", p.1)).foregroundStyle(tint.opacity(0.8)).cornerRadius(2)
                } else {
                    LineMark(x: .value("Zeit", p.0), y: .value("Wert", p.1)).foregroundStyle(tint).lineStyle(StrokeStyle(lineWidth: 2.2, lineCap: .round))
                        .interpolationMethod(.monotone)
                }
            }
        }
        .chartXScale(domain: start...end)
        .chartYScale(domain: 0...100)
        .chartXAxis { AxisMarks(values: .stride(by: .hour, count: 6)) { _ in AxisGridLine(); AxisValueLabel(format: .dateTime.hour()) } }
        .chartYAxis(.hidden)
        .frame(height: bars ? 56 : 70)
    }
}

extension View {
    // Waagrechtes Band über die ganze Zeichenfläche (Zielbereich, üblicher Bereich), hinter den Marken.
    func yBand(_ lo: Double?, _ hi: Double?, _ color: Color) -> some View {
        chartBackground { proxy in
            GeometryReader { g in
                if let lo, let hi, let f = proxy.plotFrame, let a = proxy.position(forY: hi), let b = proxy.position(forY: lo) {
                    let r = g[f]
                    Rectangle().fill(color).frame(width: r.width, height: max(0, b - a)).position(x: r.midX, y: r.minY + (a + b) / 2)
                }
            }
        }
    }
}

// HRV der letzten Nacht im üblichen Bereich (±15 % ums Mittel der 4 Wochen davor).
struct HRVBand: View {
    let value: Double
    let base: Double?

    var body: some View {
        GeometryReader { g in
            let lo = min(value, (base ?? value) * 0.7), hi = max(value, (base ?? value) * 1.3), span = max(hi - lo, 1)
            let x = { (v: Double) in CGFloat((v - lo) / span) * g.size.width }
            ZStack(alignment: .leading) {
                Capsule().fill(Theme.sink).frame(height: 10)
                if let base {
                    Capsule().fill(Theme.ink.opacity(0.22)).frame(width: x(base * 1.15) - x(base * 0.85), height: 10).offset(x: x(base * 0.85))
                }
                Circle().fill(Theme.ink).overlay(Circle().stroke(Theme.card, lineWidth: 2)).frame(width: 14, height: 14).offset(x: x(value) - 7)
            }
            .frame(maxHeight: .infinity)
        }
        .frame(height: 18)
        .accessibilityElement()
        .accessibilityLabel("HRV \(value.whole) ms" + (base.map { ", üblich um \($0.whole)" } ?? ""))
    }
}

// Abgegebenes Basal gegen das Profil je Tag, gefärbt nach Tagesart.
struct BasalBars: View {
    let need: BasalNeed
    let days: Int

    static func tint(_ key: String) -> Color {
        ["rhr": Theme.high, "hrv": Theme.battery, "sport": Theme.range, "after": Theme.deep, "normal": Theme.ink3][key] ?? Theme.ink3
    }

    var body: some View {
        Chart(need.days.suffix(days).filter { $0.ratio != nil }, id: \.date) { d in
            BarMark(x: .value("Tag", d.date), y: .value("Prozent", d.ratio ?? 0))
                .foregroundStyle(Self.tint(d.type))
                .cornerRadius(2)
        }
        .chartXAxis(.hidden)
        .chartYAxis { AxisMarks { v in AxisGridLine(); AxisValueLabel { if let p = v.as(Double.self) { Text("\(p.signedWhole) %") } } } }
    }
}

struct PrimaryButton: View {
    let title: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title).font(.system(size: 15, weight: .bold)).foregroundStyle(Theme.paper)
                .frame(maxWidth: .infinity, minHeight: 48)
                .background(Theme.ink, in: .rect(cornerRadius: 15))
        }
        .buttonStyle(Press(feel: .primary))
    }
}
