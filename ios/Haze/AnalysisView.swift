import Charts
import SwiftUI

// Auswertung: ein Satz, Zeitraum, Zeit im Bereich, darunter alle Karten vom PC als Zeilen oder Kacheln.
struct AnalysisPage: View {
    @Environment(Model.self) private var model
    @Environment(UI.self) private var ui
    @AppStorage("analysisView") private var view = "rows"
    @AppStorage("analysisDays") private var days = 14
    let inset: EdgeInsets

    var body: some View {
        PageScroll(inset: inset) {
            PageTitle(text: "Auswertung")
            if let a = model.analyses[days], let tir = a.summary.tir {
                Say(bold: "\(tir.whole) % im Bereich,", rest: [a.summary.mean.map { "Mittel \($0.whole) mg/dL" }, a.summary.tbr.map { "unter 70: \($0.oneDecimal) %." }]
                    .compactMap { $0 }.joined(separator: ", ") + (a.summary.sufficient ? "" : " Noch wenig Daten."))
            }
            Seg(options: [("14 Tage", 14), ("30 Tage", 30), ("90 Tage", 90)], value: $days)
                .padding(.bottom, 12)
            if let a = model.analyses[days] {
                if let b = a.summary.bands {
                    Button { ui.open(.detail("a:tir")) } label: { TIRBar(b: b) }.buttonStyle(Press())
                }
                // Einstieg ins Lernen: nur das eine Thema, das zuletzt am häufigsten vorkam; alle anderen hinter einer Zeile.
                if let o = model.often {
                    Head(label: "Kommt oft vor") { EmptyView() }
                    LearnCard {
                        learnRow(o.title, o.text) { ui.open(.learn(.topic(o.id))) }
                        Rectangle().fill(Theme.hair).frame(height: 1)
                        learnRow("Alle Themen", nil) { ui.open(.learn(.list)) }
                    }
                }
                Head(label: "Mehr") { ViewSwitch(value: $view) }
                Facts(items: facts(a), tiles: view == "tiles") { ui.open(.detail("a:" + $0)) }
            } else if model.analyzing.contains(days) || model.loading {
                ProgressView("Rechne \(days) Tage …").frame(maxWidth: .infinity, minHeight: 160)
            } else {
                Card(title: "Keine Daten") {
                    Text("Für die Auswertung braucht Haze Glukosewerte aus Apple Health oder die Simulation (Einstellungen › Entwicklermodus).")
                        .font(.subheadline).foregroundStyle(Theme.ink2)
                }
            }
        }
        .task(id: "\(days)-\(model.counts?.glucose ?? 0)-\(model.generation)") {
            await model.analysis(days: days)
            await model.loadBodyDay()
            await model.check(days: days)
            await model.loadLongterm()
        }
    }

    private func learnRow(_ title: String, _ sub: String?, _ act: @escaping () -> Void) -> some View {
        Button(action: act) {
            HStack {
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(Theme.serif(16, .bold)).foregroundStyle(Theme.ink)
                    if let sub { Text(sub).font(.system(size: 12.5)).foregroundStyle(Theme.learnInk) }
                }
                Spacer(minLength: 8)
                FolioIcon(icon: .chev, size: 14, color: Theme.learnInk)
            }
            .frame(minHeight: 48).contentShape(.rect)
        }
        .buttonStyle(Press(feel: .row))
    }

    private func facts(_ a: Analysis) -> [Fact] {
        var out: [Fact] = []
        if let peak = a.agp.filter({ $0.p50 != nil }).max(by: { ($0.p50 ?? 0) < ($1.p50 ?? 0) }), let v = peak.p50 {
            out.append(Fact(id: "profile", detail: "profile", icon: "clock", title: "Tagesprofil", sub: "höchster Median um \(peak.minute / 60) Uhr", value: v.whole,
                            tileSub: "Spitze \(peak.minute / 60) Uhr", tint: Ink.glucose(v)))
        }
        if let n = a.nights, !n.isEmpty {
            let low = n.filter { ($0.hypos ?? 0) > 0 }.count, means = n.compactMap(\.mean)
            let avg = means.isEmpty ? "—" : "Ø " + (means.reduce(0, +) / Double(means.count)).whole
            out.append(Fact(id: "nights", detail: "nights", icon: "moon.fill", title: "Nächte", sub: "\(low) von \(n.count) mit Tief", value: avg, tileSub: "\(low) mit Tief"))
        }
        if let t = a.activityTypes, let top = t.max(by: { $0.n < $1.n }) {
            let total = t.reduce(0) { $0 + $1.n }, late = t.reduce(0) { $0 + ($1.withLateHypo ?? 0) }
            out.append(Fact(id: "training", detail: "training", icon: "figure.run", title: "Training", sub: "\(total) Trainings · später tief: \(late)",
                            value: top.drop.map { "−\($0.whole)" } ?? "—", tileSub: "Abfall · \(sport(top.type))"))
        }
        let zones = a.movement.zones.filter { $0.n > 0 }
        if let z = zones.first {
            out.append(Fact(id: "movement", detail: "movement", icon: "heart", title: "Bewegung im Alltag", sub: "\(a.movement.n) Phasen ab Puls 90", value: z.change?.signed ?? "—",
                            tileLabel: "Bewegung", tileSub: "je 10 min · \(z.label)"))
        }
        let sites = (a.siteAges ?? []).filter { $0.n > 0 && $0.mean != nil }
        if sites.count >= 2, let base = (sites.first(where: { $0.age == 0 }) ?? sites.first)?.mean, let worst = sites.max(by: { ($0.mean ?? 0) < ($1.mean ?? 0) }), let m = worst.mean {
            let diff = m - base
            out.append(Fact(id: "sites", detail: "sites", icon: "bandage", title: "Katheter", sub: diff >= 5 ? "\(age(worst.age)) im Mittel höher" : "kaum Unterschied nach Tag",
                            value: diff.signedWhole, tileSub: age(worst.age)))
        }
        if let l = model.longterm {
            let month = l.months.last, change = l.changes.last
            out.append(Fact(id: "longterm", detail: "longterm", icon: "calendar", title: "Wochen und Monate",
                            sub: change.map { "Wendepunkt am \(dayLabel($0.date))" } ?? "\(l.weeks.count) Wochen, keine Wende",
                            value: month?.tir.map { "\($0.whole) %" } ?? "—", tileLabel: "Wochen", tileSub: month?.label ?? ""))
            if let p = l.patterns {
                let k = p.dayTypes?.types?.count ?? 0, r = p.rules?.found?.count ?? 0, u = p.unusual?.count ?? 0
                out.append(Fact(id: "patterns", detail: "patterns", icon: "repeat", title: "Was sich wiederholt", sub: "\(k) Tagestypen · \(r) Regeln · \(u) ungewöhnliche Tage",
                                value: "", tileLabel: "Muster", tileValue: "\(k)", tileSub: "Tagestypen · \(r) Regeln"))
            }
        } else if model.loadingLong {
            out.append(Fact(id: "longterm", detail: "longterm", icon: "calendar", title: "Wochen und Monate", sub: "rechnet …", value: "…", tileLabel: "Wochen"))
        }
        if let b = model.bodyDay, let n = b.night {
            let hours = n.hours.map { "\($0.oneDecimal) h" } ?? "—"
            out.append(Fact(id: "body", detail: "body", icon: "bed.double.fill", title: "Schlaf und Tag", sub: "letzte Nacht \(hours)", value: n.score?.whole ?? hours,
                            tileLabel: "Schlaf", tileSub: hours))
        }
        let found = a.insights.found ?? [], tested = model.checked.contains(days)
        out.append(Fact(id: "found", detail: "found", icon: "sparkles", title: "Auffällig", sub: tested ? found.first?.text ?? "nichts Deutliches" : "prüft Zusammenhänge …",
                        value: tested ? "\(found.count)" : "…"))
        out.append(Fact(id: "limits", detail: "limits", icon: "info.circle", title: "Wie belastbar ist das?",
                        sub: "\(a.period.days) Tage · Tragezeit \((a.summary.coverage * 100).whole) %", value: "", tileLabel: "Grenzen", tileValue: "\((a.summary.coverage * 100).whole) %", tileSub: "Tragezeit"))
        return out
    }
}

func sport(_ type: String) -> String {
    ["running": "Laufen", "cycling": "Radfahren", "road_biking": "Rennrad", "mountain_biking": "Mountainbike", "indoor_cycling": "Indoor-Rad", "walking": "Gehen",
     "hiking": "Wandern", "strength_training": "Krafttraining", "lap_swimming": "Schwimmen", "open_water_swimming": "Freiwasser", "yoga": "Yoga", "cardio": "Cardio",
     "hiit": "HIIT", "treadmill_running": "Laufband", "soccer": "Fußball", "tennis": "Tennis"][type] ?? type
}

private func age(_ a: Int) -> String { a == 0 ? "Wechseltag" : a >= 3 ? "Tag 3+" : "Tag \(a)" }

// Zeit im Bereich als ein Band mit Abständen, beschriftet, damit Farbe nie allein trägt.
struct TIRBar: View {
    let b: Analysis.Bands

    var body: some View {
        let parts: [(Double, Color)] = [(b.veryLow, Ink.veryLow), (b.low, Theme.low), (b.target, Theme.range), (b.high, Theme.high), (b.veryHigh, Theme.high.opacity(0.55))]
        VStack(spacing: 8) {
            GeometryReader { g in
                let shown = parts.filter { $0.0 > 0 }, room = g.size.width - CGFloat(max(shown.count - 1, 0)) * 2
                HStack(spacing: 2) {
                    ForEach(Array(shown.enumerated()), id: \.offset) { _, p in
                        Rectangle().fill(p.1).frame(width: max(2, room * p.0 / 100))
                    }
                }
            }
            .frame(height: 14)
            .clipShape(.capsule)
            HStack {
                Text("▾ \((b.veryLow + b.low).oneDecimal) % unter 70").foregroundStyle(Theme.low)
                Spacer()
                Text(b.target.percent).foregroundStyle(Theme.range)
                Spacer()
                Text("\((b.high + b.veryHigh).whole) % über 180 ▴").foregroundStyle(Theme.high)
            }
            .font(Theme.mono(11))
        }
        .padding(14)
        .background(Theme.card, in: .rect(cornerRadius: 18))
        .accessibilityElement(children: .combine)
    }
}

// Körper: Erholung, Schlaf und Basalbedarf auf einen Blick.
struct BodyPage: View {
    @Environment(Model.self) private var model
    @Environment(UI.self) private var ui
    let inset: EdgeInsets

    var body: some View {
        PageScroll(inset: inset) {
            PageTitle(text: "Körper")
            Say(bold: headline, rest: detail)
            if let h = model.body?.hrv {
                tap("recovery") {
                    Card(title: "HRV letzte Nacht", subtitle: "\(h.value.whole) ms" + (h.base.map { " · üblich um \($0.whole)" } ?? "")) {
                        HRVBand(value: h.value, base: h.base)
                        if let bb = model.body?.bodyBattery {
                            HStack {
                                Text("Body Battery").foregroundStyle(Theme.ink2)
                                Text(bb.value.whole).foregroundStyle(Theme.battery).fontWeight(.semibold)
                                Spacer()
                                if let s = model.body?.stress {
                                    Text("Stress").foregroundStyle(Theme.ink2)
                                    Text(s.value.whole).foregroundStyle(Theme.stress).fontWeight(.semibold)
                                }
                            }
                            .font(.footnote)
                        }
                    }
                }
            } else if model.garminName == nil && !model.simulate {
                tap("invite-garmin") {
                    Card(title: "Erholung", subtitle: "Garmin verbinden") {
                        Text("HRV, Body Battery und Stress kommen nur über Garmin Connect, nicht über Apple Health.").font(.footnote).foregroundStyle(Theme.ink2)
                    }
                }
            }
            if let n = model.bodyDay?.night {
                tap("a:body") {
                    Card(title: "Schlaf", subtitle: [n.hours.map { "\($0.oneDecimal) h" }, n.score.map { "Schlafwert \($0.whole)" }].compactMap { $0 }.joined(separator: " · ")) {
                        PhaseBar(night: n)
                    }
                }
                .padding(.top, 10)
            }
            if let b = model.basalNeed, !b.days.isEmpty {
                tap("basal") {
                    Card(title: "Basalbedarf", subtitle: "gegeben gegen Profil, letzte 14 Tage") {
                        BasalBars(need: b, days: 14).frame(height: 110)
                        HStack(spacing: 12) {
                            ForEach(b.types.filter { $0.n > 0 }, id: \.key) { k in
                                HStack(spacing: 5) { Circle().fill(BasalBars.tint(k.key)).frame(width: 7, height: 7); Text(k.label) }
                            }
                        }
                        .font(.caption2).foregroundStyle(Theme.ink2)
                    }
                }
                .padding(.top, 10)
            }
        }
        .task(id: model.generation) { await model.loadBodyDay() }
    }

    private func tap<C: View>(_ key: String, @ViewBuilder _ content: () -> C) -> some View {
        Button { ui.open(.detail(key)) } label: { content().foregroundStyle(Theme.ink) }.buttonStyle(Press())
    }

    private var headline: String {
        guard let h = model.body?.hrv, let base = h.base else { return model.body == nil ? "Noch keine Garmin-Werte." : "Erholung ohne HRV." }
        return h.value <= base * 0.85 ? "HRV niedrig." : "Erholt wie üblich."
    }

    private var detail: String {
        guard let b = model.basalNeed, let t = b.today, let k = b.types.first(where: { $0.key == t.type }), let m = k.median else {
            return "Mit Garmin und Tandem steht hier, wie erholt du bist und wie viel Basal solche Tage brauchten."
        }
        return "An Tagen wie heute (\(t.label)) gab Control-IQ meist \(m.signedWhole) % zum Profil."
    }
}

// Schlafphasen wie am PC: Tief, Leicht, REM, Wach.
struct PhaseBar: View {
    let night: BodyDay.Night

    var body: some View {
        let parts: [(String, Double, Color)] = [("Tief", night.deep ?? 0, Theme.deep), ("Leicht", night.light ?? 0, Theme.lightSleep),
                                                 ("REM", night.rem ?? 0, Theme.rem), ("Wach", night.awake ?? 0, Theme.awake)]
        let total = max(parts.reduce(0) { $0 + $1.1 }, 1)
        VStack(alignment: .leading, spacing: 7) {
            GeometryReader { g in
                let shown = parts.filter { $0.1 > 0 }, room = g.size.width - CGFloat(max(shown.count - 1, 0)) * 2
                HStack(spacing: 2) {
                    ForEach(Array(shown.enumerated()), id: \.offset) { _, p in
                        let w = max(3, room * p.1 / total)
                        RoundedRectangle(cornerRadius: 4).fill(p.2).frame(width: w)
                            .overlay { if w > 34 { Text("\(Int((p.1 / total * 100).rounded())) %").font(Theme.mono(9.5, .semibold)).foregroundStyle(.white) } }
                    }
                }
            }
            .frame(height: 18)
            HStack(spacing: 12) {
                ForEach(Array(parts.enumerated()), id: \.offset) { _, p in
                    HStack(spacing: 5) { RoundedRectangle(cornerRadius: 2).fill(p.2).frame(width: 8, height: 8); Text(p.0) }
                }
            }
            .font(.caption2).foregroundStyle(Theme.ink2)
        }
        .accessibilityElement(children: .combine)
    }
}

// Einzelheiten zu einer Zeile der Auswertung.
struct AnalysisDetail: View {
    @Environment(Model.self) private var model
    @AppStorage("analysisDays") private var days = 14
    let key: String

    var body: some View {
        let a = model.analyses[days]
        VStack(alignment: .leading, spacing: 12) {
            switch key {
            case "tir": if let a { SummaryCard(a: a) }
            case "profile": if let a { ProfileCard(a: a) }
            case "nights": if let a { NightsDetail(nights: a.nights ?? []) }
            case "training": if let a { TrainingDetail(types: a.activityTypes ?? [], modes: a.activityModes) }
            case "movement": if let a { MovementCard(m: a.movement) }
            case "sites": if let a { SitesDetail(sites: (a.siteAges ?? []).filter { $0.n > 0 }) }
            case "longterm":
                if let l = model.longterm { LongtermDetail(l: l) } else { ProgressView("Rechne Wochen und Monate …").frame(maxWidth: .infinity, minHeight: 100) }
            case "patterns": if let p = model.longterm?.patterns { PatternsDetail(p: p) }
            case "body": if let b = model.bodyDay { BodyDetail(b: b) }
            case "found":
                if let a, model.checked.contains(days) { FindingsCard(found: a.insights.found ?? []) } else { ProgressView("Prüfe Zusammenhänge …").frame(maxWidth: .infinity, minHeight: 100) }
            case "limits": if let a { LimitsCard(a: a, counts: model.counts) }
            default: EmptyView()
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private func head(_ s: String) -> some View { Text(s).font(Theme.mono(10)).foregroundStyle(Theme.ink3) }
private func cell(_ s: String, bold: Bool = false, tint: Color = Theme.ink) -> some View {
    Text(s).font(.footnote.monospacedDigit().weight(bold ? .semibold : .regular)).foregroundStyle(tint)
}

private struct NightsDetail: View {
    let nights: [Analysis.Night]

    var body: some View {
        let shown = Array(nights.suffix(7).reversed()), low = nights.filter { ($0.hypos ?? 0) > 0 }.count
        let recent = Array(nights.suffix(14))
        if recent.contains(where: { $0.mean != nil }) {
            ChartCard(caption: "\(recent.count) Nächte · Tiefster Wert und Mittel", unit: "mg/dL") { NightChart(nights: recent)  } legend: { Legend(items: [(Theme.range, "Mittel"), (Theme.low, "Tief unter 70"), (Theme.range.opacity(0.25), "70–180")]) }
        }
        Text("\(low) von \(nights.count) Nächten mit Tief. Ohne Schlafdaten zählt die Konsens-Nacht von 0 bis 6 Uhr.").font(.subheadline).foregroundStyle(Theme.ink2)
        Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 7) {
            GridRow { head("Nacht"); head("Schlaf"); head("Dauer"); head("Bereich"); head("Min."); head("Tiefs") }
            ForEach(shown, id: \.night) { n in
                GridRow {
                    cell(dayLabel(n.night))
                    cell(n.score?.whole ?? "—")
                    cell(n.hours.map { "\($0.oneDecimal) h" } ?? "—")
                    cell(n.tir.map(\.percent) ?? "—", tint: Theme.range)
                    cell(n.min?.whole ?? "—", tint: (n.min ?? 100) < 70 ? Theme.low : Theme.ink)
                    cell("\(n.hypos ?? 0)" + ((n.compression ?? 0) > 0 ? " (K)" : ""), bold: (n.hypos ?? 0) > 0)
                }
            }
        }
        Text("(K) = mögliches Kompressionstief erkannt und ausgeklammert.").font(.caption).foregroundStyle(Theme.ink3)
    }
}

private struct TrainingDetail: View {
    let types: [Analysis.Activity]
    let modes: Analysis.Modes?

    var body: some View {
        if types.isEmpty {
            Text("Trainings kommen aus Apple Health (Garmin Connect schreibt sie dorthin).").font(.subheadline).foregroundStyle(Theme.ink2)
        } else {
            ChartCard(caption: "Abfall je Training", unit: "mg/dL") { DropBars(types: types)  } legend: { Legend(items: [(Theme.ink, "mittlerer Abfall"), (Theme.low, "später tief")]) }
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 7) {
                GridRow { head("Sportart"); head("n"); head("Start"); head("Abfall"); head("Tief"); head("später") }
                ForEach(types, id: \.type) { t in
                    GridRow {
                        cell(sport(t.type)); cell("\(t.n)"); cell(t.startValue?.whole ?? "—")
                        cell(t.drop.map { "−\($0.whole)" } ?? "—", bold: true); cell("\(t.hypoDuring ?? 0)"); cell("\(t.withLateHypo ?? 0)")
                    }
                }
            }
            Text("Abfall: Median bis 2 h nach dem Ende. Tief: unter 70 währenddessen oder bis 2 h danach. Später: Tief 2–24 h danach.").font(.caption).foregroundStyle(Theme.ink3)
        }
        if let m = modes, m.with.n > 0, m.without.n > 0 {
            Text("Sportmodus der Pumpe beim Training").font(.subheadline.weight(.semibold)).padding(.top, 4)
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 7) {
                GridRow { head(""); head("n"); head("Abfall"); head("Tief"); head("später") }
                ForEach(Array([("mit Sportmodus", m.with), ("ohne", m.without)].enumerated()), id: \.offset) { _, p in
                    let g = p.1
                    GridRow {
                        cell(p.0); cell("\(g.n)"); cell(g.drop.map { "−\($0.whole)" } ?? "—")
                        cell(g.hypoShare.map { ($0 * 100).percent } ?? "—"); cell(g.lateShare.map { ($0 * 100).percent } ?? "—")
                    }
                }
            }
            Text("Beschreibt nur, keine Empfehlung.").font(.caption).foregroundStyle(Theme.ink3)
        }
    }
}

// Je Nacht eine Linie vom tiefsten Wert zum Mittel, Mittel blau, Tief rot; Zielbereich als Band.
private struct NightChart: View {
    let nights: [Analysis.Night]

    var body: some View {
        Chart {
            ForEach(nights, id: \.night) { n in
                let day = dayLabel(n.night)
                if let lo = n.min, let m = n.mean {
                    RuleMark(x: .value("Nacht", day), yStart: .value("min", lo), yEnd: .value("Mittel", m))
                        .foregroundStyle(Theme.ink3.opacity(0.5)).lineStyle(StrokeStyle(lineWidth: 5, lineCap: .round))
                }
                if let lo = n.min, lo < 70 {
                    PointMark(x: .value("Nacht", day), y: .value("min", lo)).foregroundStyle(Theme.low).symbolSize(42)
                }
                if let m = n.mean {
                    PointMark(x: .value("Nacht", day), y: .value("Mittel", m)).foregroundStyle(Theme.range).symbolSize(54)
                }
            }
        }
        .chartXAxis(.hidden)
        .chartYScale(domain: 40...260)
        .chartYAxis { AxisMarks(position: .trailing, values: [70.0, 180]) }
        .yBand(70, 180, Theme.range.opacity(0.17))
        .frame(height: 150)
    }
}

// Mittlerer Abfall je Sportart als waagrechte Balken, roter Punkt, wenn es später ein Tief gab.
private struct DropBars: View {
    let types: [Analysis.Activity]

    var body: some View {
        let shown = types.filter { $0.drop != nil }.sorted { ($0.drop ?? 0) > ($1.drop ?? 0) }
        Chart {
            ForEach(shown, id: \.type) { t in
                BarMark(x: .value("Abfall", t.drop ?? 0), y: .value("Sport", "\(sport(t.type)) · \(t.n)×"), height: .ratio(0.55))
                    .foregroundStyle(Theme.ink.opacity(0.8)).cornerRadius(3)
                    .annotation(position: .trailing, alignment: .leading, spacing: 6) {
                        Text("−\((t.drop ?? 0).whole)").font(Theme.mono(11)).foregroundStyle(Theme.ink2)
                    }
                if (t.withLateHypo ?? 0) > 0 {
                    PointMark(x: .value("Abfall", t.drop ?? 0), y: .value("Sport", "\(sport(t.type)) · \(t.n)×"))
                        .foregroundStyle(Theme.low).symbolSize(48)
                }
            }
        }
        .chartXAxis(.hidden)
        .chartYAxis { AxisMarks(position: .leading) { _ in AxisValueLabel() } }
        .frame(height: CGFloat(max(shown.count, 1)) * 30 + 8)
    }
}

private struct SitesDetail: View {
    let sites: [Analysis.SiteAge]

    var body: some View {
        Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 7) {
            GridRow { head("Katheter-Tag"); head("Tage"); head("Mittel"); head("Bereich"); head("über 180") }
            ForEach(sites, id: \.age) { s in
                GridRow {
                    cell(age(s.age)); cell("\(s.n)"); cell(s.mean?.whole ?? "—", bold: true)
                    cell(s.tir.map(\.percent) ?? "—", tint: Theme.range); cell(s.tar.map(\.percent) ?? "—", tint: Theme.high)
                }
            }
        }
        Text("Aus den Katheterwechseln der Pumpe. Median je Tag seit dem Wechsel.").font(.caption).foregroundStyle(Theme.ink3)
    }
}

private struct LongtermDetail: View {
    let l: Longterm

    private func change(_ c: Longterm.Change) -> String {
        let parts = c.shifts.map { (x: Longterm.Shift) -> String in
            (l.metrics?[x.key]?.label ?? x.key) + " " + (x.before ?? 0).oneDecimal + " → " + (x.after ?? 0).oneDecimal
        }
        return dayLabel(c.date) + ": " + parts.joined(separator: ", ")
    }

    var body: some View {
        let weeks = l.weeks.filter { $0.enough != false && $0.tir != nil }
        if !weeks.isEmpty {
            Text("Zeit im Bereich je Woche").font(.subheadline.weight(.semibold))
            Chart(weeks, id: \.key) { w in
                BarMark(x: .value("Woche", w.key), y: .value("Prozent", w.tir ?? 0))
                    .foregroundStyle(Theme.range)
                    .cornerRadius(3)
            }
            .chartXAxis(.hidden)
            .chartYScale(domain: 0...100)
            .chartYAxis { AxisMarks(values: [0.0, 50, 70, 100]) }
            .frame(height: 120)
        }
        Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 7) {
            GridRow { head("Monat"); head("Bereich"); head("Mittel"); head("unter 70") }
            ForEach(l.months.reversed(), id: \.key) { m in
                GridRow {
                    cell((m.label ?? m.key) + (m.partial == true ? " *" : ""))
                    cell(m.tir.map(\.percent) ?? "—", bold: true, tint: Theme.range)
                    cell(m.mean?.whole ?? "—")
                    cell(m.tbr.map { "\($0.oneDecimal) %" } ?? "—", tint: Theme.low)
                }
            }
        }
        if l.months.contains(where: { $0.partial == true }) { Text("* angefangener Monat").font(.caption).foregroundStyle(Theme.ink3) }
        if let c = l.comparisons.first {
            Text(c.label).font(.subheadline.weight(.semibold)).padding(.top, 4)
            ForEach(c.metrics.filter { $0.diff != nil && $0.a != nil && $0.b != nil }, id: \.key) { d in
                HStack {
                    Text(l.metrics?[d.key]?.label ?? d.key).font(.footnote)
                    Spacer()
                    Text("\(d.a!.oneDecimal) → \(d.b!.oneDecimal)").font(.footnote.monospacedDigit())
                    Text(d.status ?? "").font(.caption).foregroundStyle(d.status == "deutlich" ? Theme.ink : Theme.ink3).frame(width: 60, alignment: .trailing)
                }
            }
        }
        if !l.changes.isEmpty {
            Text("Wendepunkte").font(.subheadline.weight(.semibold)).padding(.top, 4)
            ForEach(l.changes.suffix(4).reversed(), id: \.date) { c in
                Text(change(c)).font(.footnote)
            }
        }
        Text("Über alles Geladene (bis 98 Tage). Beobachtungen, kein Nachweis von Ursachen.").font(.caption).foregroundStyle(Theme.ink3)
    }
}

private func unusual(_ d: Longterm.Unusual) -> String {
    let hits = d.hits.map { (h: Longterm.Hit) -> String in
        let unit = (h.unit ?? "").isEmpty ? "" : " " + (h.unit ?? "")
        return h.label + " " + (h.value?.whole ?? "—") + " statt " + (h.usual?.whole ?? "—") + unit
    }
    return dayLabel(d.date) + ": " + hits.joined(separator: ", ")
}

private struct PatternsDetail: View {
    let p: Longterm.Patterns

    var body: some View {
        if let types = p.dayTypes?.types, !types.isEmpty {
            Text("Tagestypen").font(.subheadline.weight(.semibold))
            DayTypeChart(types: types)
            ForEach(types, id: \.letter) { t in
                HStack(alignment: .firstTextBaseline) {
                    Text("\(t.letter) · \(t.name ?? "")").font(.footnote.weight(.semibold))
                    Spacer()
                    Text(summary(t)).font(.caption).foregroundStyle(Theme.ink2)
                }
            }
        } else {
            Text("Noch keine Tagestypen: \(p.dayTypes?.status ?? "zu wenige Tage").").font(.subheadline).foregroundStyle(Theme.ink2)
        }
        if let rules = p.rules?.found, !rules.isEmpty {
            Text("Regeln").font(.subheadline.weight(.semibold)).padding(.top, 4)
            ForEach(rules, id: \.id) { r in
                VStack(alignment: .leading, spacing: 2) {
                    Text(r.text).font(.footnote)
                    if let c = r.confirmation { Text("Bestätigung: \(c)").font(.caption).foregroundStyle(Theme.ink3) }
                }
            }
        }
        if let u = p.unusual, !u.isEmpty {
            Text("Ungewöhnliche Tage").font(.subheadline.weight(.semibold)).padding(.top, 4)
            ForEach(u, id: \.date) { d in
                Text(unusual(d)).font(.footnote)
            }
        }
    }
}

private func summary(_ t: Longterm.DayType) -> String {
    var parts: [String] = []
    if let v = t.share { parts.append((v * 100).percent + " der Tage") }
    if let v = t.mean { parts.append("Ø " + v.whole) }
    if let w = t.peak?.window { parts.append("Spitze " + w) }
    return parts.joined(separator: " · ")
}

// Mittlerer Verlauf je Tagestyp über 24 Stunden.
private struct DayTypeChart: View {
    struct Point: Identifiable { let id: String; let hour: Int; let value: Double; let name: String }
    let types: [Longterm.DayType]

    var body: some View {
        let names = types.map { "\($0.letter) · \($0.name ?? "")" }
        let colors: [Color] = Array([Theme.range, Theme.battery, Theme.high, Theme.deep].prefix(types.count))
        Chart {
            RuleMark(y: .value("Grenze", 70.0)).foregroundStyle(Theme.low.opacity(0.6))
            RuleMark(y: .value("Grenze", 180.0)).foregroundStyle(Theme.high.opacity(0.6))
            ForEach(points(names)) { p in
                LineMark(x: .value("Uhrzeit", p.hour), y: .value("mg/dL", p.value), series: .value("Typ", p.name))
                    .foregroundStyle(by: .value("Typ", p.name))
                    .interpolationMethod(.catmullRom)
            }
        }
        .chartForegroundStyleScale(domain: names, range: colors)
        .chartXScale(domain: 0...23)
        .chartXAxis { AxisMarks(values: [0, 6, 12, 18]) { v in AxisGridLine(); AxisValueLabel { Text("\(v.as(Int.self) ?? 0) Uhr") } } }
        .chartYAxis { AxisMarks(values: [70.0, 180, 250]) }
        .frame(height: 170)
    }

    private func points(_ names: [String]) -> [Point] {
        var out: [Point] = []
        for (i, t) in types.enumerated() {
            for (h, v) in (t.profile ?? []).enumerated() {
                if let v { out.append(Point(id: "\(i)-\(h)", hour: h, value: v, name: names[i])) }
            }
        }
        return out
    }
}

private struct BodyDetail: View {
    let b: BodyDay

    var body: some View {
        let un = b.usual?.night?.metrics, ud = b.usual?.day?.metrics
        if let n = b.night {
            Text("Nacht zum \(dayLabel(n.night))").font(.subheadline.weight(.semibold))
            PhaseBar(night: n)
            row("Dauer", n.hours.map { "\($0.oneDecimal) h" }, un?.hours.map { "\($0.oneDecimal) h" })
            row("Schlafwert", n.score?.whole, un?.score?.whole)
            row("HRV", n.hrv.map { "\($0.whole) ms" }, un?.hrv?.whole)
            row("Ruhepuls", n.rhr.map { "\($0.whole) bpm" }, un?.rhr?.whole)
            if let g = n.glucoseSummary {
                row("Glukose nachts", [g.tir.map { "\($0.whole) % im Bereich" }, g.min.map { "min \($0.whole)" }].compactMap { $0 }.joined(separator: " · "), nil,
                    tint: (g.min ?? 100) < 70 ? Theme.low : Theme.ink)
            }
        }
        if let d = b.today?.daily {
            Text("Heute").font(.subheadline.weight(.semibold)).padding(.top, 6)
            row("Schritte", d.steps?.whole, ud?.steps?.whole)
            row("Body Battery", [d.bbMin?.whole, d.bbMax?.whole].compactMap { $0 }.joined(separator: " – "),
                [ud?.bbMin?.whole, ud?.bbMax?.whole].compactMap { $0 }.joined(separator: "–"), tint: Theme.battery)
            row("Stress Ø", d.stressAvg?.whole, ud?.stressAvg?.whole, tint: Theme.stress)
            row("Bereitschaft", d.readiness?.whole, ud?.readiness?.whole)
        }
        if let t = b.trends, !t.isEmpty {
            Text("Gegen üblich").font(.subheadline.weight(.semibold)).padding(.top, 6)
            ForEach(t, id: \.key) { x in
                HStack {
                    Text(x.label).font(.footnote)
                    Spacer()
                    Text("\(x.value?.whole ?? "—") (üblich \(x.usual?.median?.whole ?? "—"))").font(.footnote.monospacedDigit())
                    Text(x.status ?? "").font(.caption).foregroundStyle(Theme.ink3).frame(width: 64, alignment: .trailing)
                }
            }
        }
        if let u = b.usual { Text("Üblich = Ø der \(u.days) Tage davor. Aus Garmin Connect und Apple Health.").font(.caption).foregroundStyle(Theme.ink3) }
    }

    private func row(_ label: String, _ value: String?, _ usual: String?, tint: Color = Theme.ink) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(label).font(.footnote).foregroundStyle(Theme.ink2)
            Spacer()
            Text(value.flatMap { $0.isEmpty ? nil : $0 } ?? "—").font(.footnote.weight(.semibold)).foregroundStyle(tint)
            if let usual, !usual.isEmpty { Text("(Ø \(usual))").font(.caption).foregroundStyle(Theme.ink3) }
        }
    }
}

private struct SummaryCard: View {
    struct Part: Identifiable { let label: String, value: Double, color: Color; var id: String { label } }
    let a: Analysis

    var body: some View {
        let s = a.summary
        Card(title: "Zeit im Bereich", subtitle: "\(a.period.days) Tage") {
            if let b = s.bands {
                let parts = [Part(label: "Sehr niedrig (unter 54)", value: b.veryLow, color: Ink.veryLow), Part(label: "Niedrig (54–69)", value: b.low, color: Ink.low),
                             Part(label: "Im Bereich (70–180)", value: b.target, color: Ink.target), Part(label: "Hoch (181–250)", value: b.high, color: Ink.high),
                             Part(label: "Sehr hoch (über 250)", value: b.veryHigh, color: Theme.high.opacity(0.55))]
                TIRBar(b: b)
                // Legende, damit Farbe nie allein trägt
                VStack(spacing: 4) {
                    ForEach(parts.reversed()) { p in
                        HStack {
                            Circle().fill(p.color).frame(width: 8, height: 8)
                            Text(p.label).font(.footnote)
                            Spacer()
                            Text(p.value.percent).font(.footnote.monospacedDigit())
                        }
                    }
                }
            }
            Grid(alignment: .leading, horizontalSpacing: 18, verticalSpacing: 8) {
                GridRow { metric("Mittelwert", s.mean.map { "\($0.whole) mg/dL" }); metric("GMI", s.gmi.map { "\($0.oneDecimal) %" }) }
                GridRow { metric("Variabilität (CV)", s.cv.map(\.percent)); metric("Tragezeit", (s.coverage * 100).percent) }
                GridRow { metric("GRI", s.gri.map(\.whole)); metric("Werte", "\(s.readings)") }
            }
            .padding(.top, 4)
            if !s.sufficient {
                Text("Weniger als 14 Tage oder unter 70 % Tragezeit: nur eingeschränkt belastbar.").font(.footnote).foregroundStyle(Theme.ink3)
            }
        }
    }

    private func metric(_ label: String, _ value: String?) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.caption).foregroundStyle(Theme.ink3)
            Text(value ?? "—").font(.title3.weight(.semibold).monospacedDigit())
        }
    }
}

// Tagesprofil (AGP): Median, mittlere Hälfte und 5–95 % je Viertelstunde.
private struct ProfileCard: View {
    let a: Analysis

    var body: some View {
        let bins = a.agp.filter { $0.n > 0 && $0.p5 != nil && $0.p25 != nil && $0.p50 != nil && $0.p75 != nil && $0.p95 != nil }
        Card(title: "Tagesprofil", subtitle: "So verläuft ein typischer Tag") {
            Chart {
                RuleMark(y: .value("Grenze", 70.0)).foregroundStyle(Ink.low.opacity(0.6)).lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
                RuleMark(y: .value("Grenze", 180.0)).foregroundStyle(Ink.high.opacity(0.6)).lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
                ForEach(bins, id: \.minute) { b in
                    AreaMark(x: .value("Uhrzeit", Double(b.minute) / 60), yStart: .value("5 %", b.p5!), yEnd: .value("95 %", b.p95!))
                        .foregroundStyle(by: .value("Bereich", "5–95 %"))
                }
                ForEach(bins, id: \.minute) { b in
                    AreaMark(x: .value("Uhrzeit", Double(b.minute) / 60), yStart: .value("25 %", b.p25!), yEnd: .value("75 %", b.p75!))
                        .foregroundStyle(by: .value("Bereich", "mittlere Hälfte"))
                }
                ForEach(bins, id: \.minute) { b in
                    LineMark(x: .value("Uhrzeit", Double(b.minute) / 60), y: .value("Median", b.p50!))
                        .foregroundStyle(by: .value("Bereich", "Median"))
                        .interpolationMethod(.catmullRom)
                }
            }
            .chartForegroundStyleScale(["5–95 %": Theme.range.opacity(0.14), "mittlere Hälfte": Theme.range.opacity(0.32), "Median": Theme.range])
            .chartXScale(domain: 0...24)
            .chartXAxis { AxisMarks(values: [0.0, 6, 12, 18, 24]) { v in AxisGridLine(); AxisValueLabel { Text("\(v.as(Double.self).map { Int($0) } ?? 0) Uhr") } } }
            .chartYAxis { AxisMarks(values: [70.0, 180, 250]) }
            .frame(height: 220)
        }
    }
}

private struct MovementCard: View {
    let m: Analysis.Movement

    var body: some View {
        let zones = m.zones.filter { $0.n > 0 }
        Card(title: "Bewegung im Alltag", subtitle: "Glukose bei erhöhtem Puls") {
            if zones.isEmpty {
                Text("Keine Phasen mit Puls ab 90 über 15 Minuten. Der Dauerpuls kommt aus Apple Health (Garmin Connect).")
                    .font(.subheadline).foregroundStyle(Theme.ink2)
            } else {
                Text("mg/dL je 10 min, Sensor 10 min versetzt").font(.caption).foregroundStyle(Theme.ink3)
                Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 6) {
                    GridRow { head("Puls"); head("n"); head("Dauer"); head("dabei"); head("in Ruhe") }
                    ForEach(zones, id: \.label) { z in
                        GridRow {
                            Text(z.label).font(.footnote)
                            Text("\(z.n)").font(.footnote.monospacedDigit())
                            Text(z.minutes.map { "\($0.whole) min" } ?? "—").font(.footnote.monospacedDigit())
                            Text(z.change?.signed ?? "—").font(.footnote.monospacedDigit().weight(.semibold))
                            Text(z.rest?.signed ?? "—").font(.footnote.monospacedDigit())
                        }
                    }
                }
                More(label: "Nach Startwert") {
                    ForEach(zones, id: \.label) { z in
                        Text(z.label).font(.footnote.weight(.semibold))
                        ForEach(z.bands, id: \.from) { b in
                            HStack {
                                Text(range(b)).font(.footnote)
                                Spacer()
                                Text(b.n >= 3 ? (b.change?.signed ?? "—") : "—").font(.footnote.monospacedDigit())
                                Text("(\(b.n))").font(.caption).foregroundStyle(Theme.ink3)
                            }
                        }
                    }
                    Text("Ohne Insulin- und Mahlzeitdaten lässt sich der Effekt der Bewegung nicht von einem Bolus trennen. Hohe Startwerte folgen oft auf Essen mit Bolus.")
                        .font(.footnote).foregroundStyle(Theme.ink2)
                }
            }
        }
    }

    private func range(_ b: Analysis.MoveBand) -> String {
        guard let to = b.to else { return "ab \(b.from.whole)" }
        return b.from == 0 ? "unter \(to.whole)" : "\(b.from.whole)–\(to.whole)"
    }
}

private struct FindingsCard: View {
    let found: [Analysis.Finding]

    var body: some View {
        Card(title: "Auffällig", subtitle: found.isEmpty ? "Nichts Deutliches" : nil) {
            if found.isEmpty {
                Text("In diesem Zeitraum fällt kein Zusammenhang deutlich genug auf.").font(.subheadline).foregroundStyle(Theme.ink2)
            }
            ForEach(found) { f in
                VStack(alignment: .leading, spacing: 3) {
                    Text(f.strength == "deutlich" ? "Deutlich" : "Mäßig").font(.caption.weight(.semibold)).foregroundStyle(Theme.ink3)
                    Text(f.text).font(.subheadline)
                }
            }
        }
    }
}

private struct LimitsCard: View {
    let a: Analysis
    let counts: LoadResult.Counts?

    var body: some View {
        Card {
            ForEach(a.caveats, id: \.self) { Text($0).font(.footnote) }
            Text("Insulin kommt nur über Tandem Source, HRV nur über Garmin Connect: beide schreiben nicht in Apple Health.").font(.footnote)
            if let c = counts {
                Text("Geladen: \(c.glucose) Glukosewerte, \(c.hr) Pulswerte, \(c.sleeps) Nächte, \(c.activities) Trainings, \(c.days) Tage mit Schritten oder Ruhepuls.")
                    .font(.footnote).foregroundStyle(Theme.ink3)
            }
        }
    }
}
