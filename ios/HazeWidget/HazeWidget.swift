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
    // Kein neuer Wert seit 15 min: durchgestrichen, Alter gelb, kein Ring.
    var stale: Bool { time.map { date.timeIntervalSince($0) > 15 * 60 } ?? true }
    // Änderung zum vorherigen Wert (bis 20 min Abstand), kurz ohne Einheit.
    var change: String? {
        guard let s = snapshot, let value, let time else { return nil }
        let prev = matches ? s.recent.dropLast().last : s.recent.last
        guard let p = prev, time.timeIntervalSince(p.time) > 0, time.timeIntervalSince(p.time) <= 1200 else { return nil }
        let d = Int((value - p.value).rounded())
        return d == 0 ? "±0" : (d > 0 ? "+" : "−") + String(abs(d))
    }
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
            // Zweiter Eintrag: ab 15 min nach dem Messwert als veraltet zeigen, auch wenn iOS nicht neu lädt.
            var entries = [entry]
            if let time, time.addingTimeInterval(15 * 60) > .now {
                entries.append(Entry(date: time.addingTimeInterval(15 * 60 + 1), time: time, value: value, arrow: arrow, snapshot: s))
            }
            completion(Timeline(entries: entries, policy: .after(.now.addingTimeInterval(15 * 60))))
        }
    }
}

private func color(_ v: Double) -> Color { v < 70 ? .red : v > 180 ? .orange : .primary }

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
                    RoundField(entry: entry, value: v, time: t)
                case .accessoryRectangular:
                    RectField(entry: entry, value: v, time: t)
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
            Age(time: t).font(.caption.monospacedDigit()).foregroundStyle(entry.stale ? .orange : .secondary)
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
                RuleMark(y: .value("Grenze", 70.0)).foregroundStyle(.red.opacity(0.4))
                RuleMark(y: .value("Grenze", 180.0)).foregroundStyle(.orange.opacity(0.4))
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
struct HazeWidgets: WidgetBundle {
    var body: some Widget {
        HazeWidget()
        HazeRecovery()
        HazeSleep()
        HazeStandBy()
        HazeLiveWidget()
        QuickControl()
        TrainingControl()
        BasalControl()
        SickControl()
        KetoneControl()
    }
}

struct HazeWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "HazeWidget", provider: Provider()) { HazeWidgetView(entry: $0) }
            .configurationDisplayName("Haze")
            .description("Glukose, Pfeil und die Tendenz für 30 Minuten.")
            .supportedFamilies([.systemSmall, .systemMedium, .accessoryCircular, .accessoryRectangular, .accessoryInline])
    }
}

// Rundes Feld: weißer Ring = Zeit seit dem Messwert (voll nach 5 min), Inhalt mittig. Privat: nur Pfeil.
struct RoundField: View {
    @Environment(\.redactionReasons) private var redaction
    let entry: Entry, value: Double, time: Date

    var body: some View {
        let privat = redaction.contains(.privacy)
        ZStack {
            AccessoryWidgetBackground()
            if !entry.stale {
                ProgressView(timerInterval: time...time.addingTimeInterval(300), countsDown: false) { EmptyView() } currentValueLabel: { EmptyView() }
                    .progressViewStyle(.circular).tint(.white)
            }
            VStack(spacing: 1) {
                Text(privat ? "●" : "\(Int(value))").font(.system(size: 23, weight: .bold)).kerning(-0.5).monospacedDigit()
                    .strikethrough(entry.stale).opacity(entry.stale ? 0.45 : 1)
                Group {
                    if entry.stale { Age(time: time) }
                    else { Text(privat ? (entry.arrow ?? "") : [entry.arrow, entry.change].compactMap { $0 }.joined(separator: " ")) }
                }
                .font(.system(size: 11, weight: .semibold)).opacity(0.75).lineLimit(1).minimumScaleFactor(0.6)
            }
            .padding(4)
        }
        .widgetAccentable()
    }
}

// Rechteckiges Feld: Wert 44 pt, Änderung über dem Pfeil, rechts Alter und aktives Insulin.
struct RectField: View {
    @Environment(\.redactionReasons) private var redaction
    let entry: Entry, value: Double, time: Date

    var body: some View {
        let privat = redaction.contains(.privacy)
        HStack(spacing: 6) {
            HStack(spacing: 5) {
                Text(privat ? (value < 70 ? "tief" : value > 180 ? "hoch" : "im Ziel") : "\(Int(value))")
                    .font(.system(size: privat ? 24 : 44, weight: .bold)).kerning(privat ? 0 : -1.6).monospacedDigit()
                    .minimumScaleFactor(0.6).lineLimit(1)
                    .strikethrough(entry.stale).opacity(entry.stale ? 0.45 : 1)
                VStack(spacing: 1) {
                    Text(privat || entry.stale ? " " : entry.change ?? " ").font(.system(size: 12, weight: .bold)).opacity(0.8)
                    Text(entry.arrow ?? "").font(.system(size: 20, weight: .bold))
                }
            }
            Spacer(minLength: 0)
            VStack(alignment: .trailing, spacing: 6) {
                HStack(spacing: 4) { FolioIcon(icon: .timer, size: 13, color: .white); Text(timerInterval: time...time.addingTimeInterval(24 * 3600), countsDown: false).lineLimit(1).minimumScaleFactor(0.5) }
                    .foregroundStyle(entry.stale ? Color(red: 0.929, green: 0.737, blue: 0.337) : .white)
                if let iob = entry.matches ? entry.snapshot?.iob : nil {
                    HStack(spacing: 4) { FolioIcon(icon: .drop, size: 12, color: .white); Text(iob.formatted(.number.precision(.fractionLength(1)))) }
                }
            }
            .font(.system(size: 14, weight: .bold)).monospacedDigit()
            .frame(maxWidth: 70, alignment: .trailing)
        }
        .padding(.horizontal, 4)
        .frame(maxWidth: .infinity)
    }
}
