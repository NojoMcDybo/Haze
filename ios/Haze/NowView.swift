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
                    pump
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
                Label(c.source == "share" ? "Live über Dexcom Share" : "Aus Apple Health (bis 3 Stunden verzögert)",
                      systemImage: c.source == "share" ? "dot.radiowaves.left.and.right" : "heart.text.square")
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
        let to = Date.now, from = to.addingTimeInterval(-Double(hours) * 3600)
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
            }
        }
    }
}

private extension Double {
    var units: String { formatted(.number.precision(.fractionLength(2))) }
    // Zeit in ms seit 1970 als Uhrzeit.
    var clock: String { Date(timeIntervalSince1970: self / 1000).formatted(date: .omitted, time: .shortened) }
}
