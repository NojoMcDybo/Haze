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
