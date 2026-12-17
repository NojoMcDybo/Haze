import Charts
import SwiftUI

struct AnalysisView: View {
    @Environment(Model.self) private var model
    @State private var days = 14

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    Picker("Zeitraum", selection: $days) {
                        Text("14 Tage").tag(14)
                        Text("90 Tage").tag(90)
                    }
                    .pickerStyle(.segmented)
                    if let a = model.analyses[days] {
                        SummaryCard(a: a)
                        ProfileCard(a: a)
                        MovementCard(m: a.movement)
                        FindingsCard(found: a.insights.found ?? [])
                        LimitsCard(a: a, counts: model.counts)
                    } else if model.analyzing.contains(days) || model.loading {
                        Card { ProgressView("Rechne \(days) Tage …").frame(maxWidth: .infinity, minHeight: 120) }
                    } else {
                        Card(title: "Keine Daten") {
                            Text("Für die Auswertung braucht Haze Glukosewerte aus Apple Health.").font(.subheadline).foregroundStyle(.secondary)
                        }
                    }
                }
                .padding(.horizontal)
                .padding(.bottom, 24)
            }
            .background(Backdrop())
            .navigationTitle("Auswertung")
            .task(id: "\(days)-\(model.counts?.glucose ?? 0)") { await model.analysis(days: days) }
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
                             Part(label: "Sehr hoch (über 250)", value: b.veryHigh, color: Ink.veryHigh)]
                GeometryReader { g in
                    HStack(spacing: 2) {
                        ForEach(parts) { p in
                            if p.value > 0 { Rectangle().fill(p.color).frame(width: max(2, g.size.width * p.value / 100)) }
                        }
                    }
                }
                .frame(height: 14)
                .clipShape(.capsule)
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
            }
            .padding(.top, 4)
            if !s.sufficient {
                Text("Weniger als 14 Tage oder unter 70 % Tragezeit: nur eingeschränkt belastbar.").font(.footnote).foregroundStyle(.secondary)
            }
        }
    }

    private func metric(_ label: String, _ value: String?) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.caption).foregroundStyle(.secondary)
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
                RuleMark(y: .value("Grenze", 70.0)).foregroundStyle(Ink.low.opacity(0.5)).lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
                RuleMark(y: .value("Grenze", 180.0)).foregroundStyle(Ink.high.opacity(0.5)).lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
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
            .chartForegroundStyleScale(["5–95 %": Color.primary.opacity(0.1), "mittlere Hälfte": Color.primary.opacity(0.22), "Median": Color.primary])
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
                    .font(.subheadline).foregroundStyle(.secondary)
            } else {
                Text("mg/dL je 10 min, Sensor 10 min versetzt").font(.caption).foregroundStyle(.secondary)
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
                                Text("(\(b.n))").font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                    Text("Ohne Insulin- und Mahlzeitdaten lässt sich der Effekt der Bewegung nicht von einem Bolus trennen. Hohe Startwerte folgen oft auf Essen mit Bolus.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
        }
    }

    private func head(_ s: String) -> some View { Text(s).font(.caption).foregroundStyle(.secondary) }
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
                Text("In diesem Zeitraum fällt kein Zusammenhang deutlich genug auf.").font(.subheadline).foregroundStyle(.secondary)
            }
            ForEach(found) { f in
                VStack(alignment: .leading, spacing: 3) {
                    Text(f.strength == "deutlich" ? "Deutlich" : "Mäßig").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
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
            More(label: "Wie belastbar ist das?") {
                ForEach(a.caveats, id: \.self) { Text($0).font(.footnote) }
                Text("Insulin fehlt am iPhone: Tandem schreibt nicht in Apple Health. HRV fehlt: Garmin Connect gibt sie nicht an Health weiter.")
                    .font(.footnote)
                if let c = counts {
                    Text("Aus Apple Health: \(c.glucose) Glukosewerte, \(c.hr) Pulswerte, \(c.sleeps) Nächte, \(c.activities) Trainings, \(c.days) Tage mit Schritten oder Ruhepuls.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
        }
    }
}
