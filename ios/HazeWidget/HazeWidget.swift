import Charts
import SwiftUI
import WidgetKit

// Haze-Widget für Home- und Sperrbildschirm. Es holt Dexcom Share selbst. Prognose und Belastung kommen aus der Momentaufnahme
// der App und erscheinen nur, wenn sie zum selben Messwert gehören. iOS lädt Widgets etwa alle 15–30 min neu.
struct Entry: TimelineEntry {
    let date: Date
    let time: Date?, value: Double?, arrow: String?
    let snapshot: Snapshot?
    var matches: Bool { if let s = snapshot, let time { return abs(s.time.timeIntervalSince(time)) < 90 }; return false }
}

struct Provider: TimelineProvider {
    func placeholder(in context: Context) -> Entry {
        Entry(date: .now, time: .now, value: 120, arrow: "→", snapshot: nil)
    }

    func getSnapshot(in context: Context, completion: @escaping (Entry) -> Void) {
        let s = Snapshot.load()
        completion(Entry(date: .now, time: s?.time, value: s?.value, arrow: s?.arrow, snapshot: s))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<Entry>) -> Void) {
        Task {
            let s = Snapshot.load()
            var time = s?.time, value = s?.value, arrow = s?.arrow
            if let c = Keychain.share.load(ShareCredentials.self), let raw = try? await ShareClient().readings(c),
               let latest = ShareLatest.parse(raw), latest.time > (time ?? .distantPast) {
                time = latest.time
                value = latest.value
                arrow = latest.arrow
            }
            let entry = Entry(date: .now, time: time, value: value, arrow: arrow, snapshot: s)
            completion(Timeline(entries: [entry], policy: .after(.now.addingTimeInterval(15 * 60))))
        }
    }
}

// Dieselben Farben wie die App (Theme): Zielbereich hellblau, Rot unter 70, Gelb über 180.
private func shade(_ light: UInt32, _ dark: UInt32) -> Color {
    func rgb(_ v: UInt32) -> UIColor { UIColor(red: CGFloat(v >> 16 & 255) / 255, green: CGFloat(v >> 8 & 255) / 255, blue: CGFloat(v & 255) / 255, alpha: 1) }
    return Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? rgb(dark) : rgb(light) })
}
private let low = shade(0xc33a31, 0xff7971), high = shade(0x9a6a00, 0xedbc56), range = shade(0x3a8fe0, 0x75b8ff)
private func color(_ v: Double) -> Color { v < 70 ? low : v > 180 ? high : range }

struct HazeWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: Entry

    var body: some View {
        Group {
            if let v = entry.value, let t = entry.time {
                switch family {
                case .accessoryInline:
                    Text("\(Int(v)) \(entry.arrow ?? "")" + (tendency.map { " · 30′ \($0)" } ?? ""))
                case .accessoryCircular:
                    VStack(spacing: 0) {
                        Text("\(Int(v))").font(.system(.title2, design: .rounded).weight(.semibold))
                        Text(entry.arrow ?? "").font(.caption)
                    }
                case .accessoryRectangular:
                    VStack(alignment: .leading, spacing: 1) {
                        Text("\(Int(v)) \(entry.arrow ?? "")").font(.system(.title3, design: .rounded).weight(.semibold))
                        if let t30 = tendency { Text("in 30 min ~\(t30)").font(.caption) }
                        Text(t, style: .relative).font(.caption2).foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                case .systemMedium:
                    HStack(spacing: 12) { value(v, t); chart }
                default:
                    value(v, t)
                }
            } else {
                Text("Haze öffnen").font(.footnote).foregroundStyle(.secondary)
            }
        }
        .containerBackground(.fill.tertiary, for: .widget)
    }

    private var tendency: String? {
        guard entry.matches, let p = entry.snapshot?.ahead(30) else { return nil }
        return "\(Int(p.value))"
    }

    private func value(_ v: Double, _ t: Date) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text("\(Int(v))").font(.system(size: 44, weight: .semibold, design: .rounded)).foregroundStyle(color(v))
                Text(entry.arrow ?? "").font(.title2)
            }
            Text(t, style: .relative).font(.caption).foregroundStyle(.secondary)
            if let p = entry.matches ? entry.snapshot?.ahead(30) : nil, let lo = p.lo, let hi = p.hi {
                Text("30 min: \(Int(lo))–\(Int(hi))").font(.caption)
            }
            if entry.matches, let e = entry.snapshot?.effort { Text(e).font(.caption2).foregroundStyle(.secondary).lineLimit(2) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private var chart: some View {
        if let s = entry.snapshot, !s.recent.isEmpty {
            Chart {
                RectangleMark(xStart: .value("von", s.recent.first?.time ?? .now), xEnd: .value("bis", (entry.matches ? s.forecast?.last?.time : nil) ?? s.recent.last?.time ?? .now),
                              yStart: .value("70", 70.0), yEnd: .value("180", 180.0))
                    .foregroundStyle(range.opacity(0.17))
                RuleMark(y: .value("Grenze", 70.0)).foregroundStyle(low.opacity(0.5))
                RuleMark(y: .value("Grenze", 180.0)).foregroundStyle(high.opacity(0.5))
                ForEach(s.recent, id: \.time) { p in
                    PointMark(x: .value("Zeit", p.time), y: .value("mg/dL", p.value)).symbolSize(8).foregroundStyle(color(p.value))
                }
                if entry.matches, let f = s.forecast {
                    ForEach(f, id: \.time) { p in
                        AreaMark(x: .value("Zeit", p.time), yStart: .value("unten", p.lo ?? p.value), yEnd: .value("oben", p.hi ?? p.value))
                            .foregroundStyle(.secondary.opacity(0.25))
                    }
                }
            }
            .chartYScale(domain: 40...max(250, (s.recent.map(\.value).max() ?? 0) + 20))
            .chartXAxis(.hidden)
            .chartYAxis { AxisMarks(values: [70.0, 180]) }
        }
    }
}

@main
struct HazeWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "HazeWidget", provider: Provider()) { HazeWidgetView(entry: $0) }
            .configurationDisplayName("Haze")
            .description("Glukose, Pfeil und die Tendenz für 30 Minuten.")
            .supportedFamilies([.systemSmall, .systemMedium, .accessoryCircular, .accessoryRectangular, .accessoryInline])
    }
}
