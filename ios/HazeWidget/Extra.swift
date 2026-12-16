import AppIntents
import SwiftUI
import WidgetKit

// Weitere Widgets nach docs/design/widget-vorschau.html: Erholung (Sperrbild), Schlaf + Glukose (Home, mittel), StandBy.
// Alle lesen nur die Momentaufnahme der App; StandBy holt zusätzlich den neuesten Share-Wert wie das Haupt-Widget.

// MARK: Erholung – runde Felder für Basal, HRV und Ruhepuls

enum RecoveryKind: String, AppEnum {
    case basal, hrv, ruhe
    static var typeDisplayRepresentation: TypeDisplayRepresentation = "Wert"
    static var caseDisplayRepresentations: [RecoveryKind: DisplayRepresentation] = [.basal: "Basalbedarf", .hrv: "HRV", .ruhe: "Ruhepuls"]
}

struct RecoveryIntent: WidgetConfigurationIntent {
    static var title: LocalizedStringResource = "Erholung"
    static var description = IntentDescription("Basalbedarf, HRV oder Ruhepuls auf dem Sperrbildschirm.")
    @Parameter(title: "Wert", default: .hrv) var kind: RecoveryKind
}

struct SnapEntry: TimelineEntry {
    let date: Date
    let snapshot: Snapshot?
    var kind: RecoveryKind = .hrv
    var hours = 6
}

struct RecoveryProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> SnapEntry { SnapEntry(date: .now, snapshot: nil) }
    func snapshot(for c: RecoveryIntent, in context: Context) async -> SnapEntry { SnapEntry(date: .now, snapshot: Snapshot.load(), kind: c.kind) }
    func timeline(for c: RecoveryIntent, in context: Context) async -> Timeline<SnapEntry> {
        Timeline(entries: [SnapEntry(date: .now, snapshot: Snapshot.load(), kind: c.kind)], policy: .after(.now.addingTimeInterval(3600)))
    }
}

struct RecoveryField: View {
    let entry: SnapEntry

    var body: some View {
        let (icon, text, label) = content
        ZStack {
            AccessoryWidgetBackground()
            VStack(spacing: 1) {
                FolioIcon(icon: icon, size: 13, color: .white)
                Text(text ?? "–").font(.system(size: 17, weight: .bold)).kerning(-0.5).monospacedDigit().minimumScaleFactor(0.6).lineLimit(1)
                Text(label).font(.system(size: 10, weight: .semibold)).opacity(0.75)
            }
            .padding(4)
        }
        .widgetAccentable()
        .containerBackground(.clear, for: .widget)
    }

    private var content: (Folio, String?, String) {
        let s = entry.snapshot
        switch entry.kind {
        case .basal: return (.basal, s?.basalNeed.map { "\($0 > 0 ? "+" : $0 < 0 ? "−" : "±")\(Int(abs($0).rounded())) %" }, "Basal")
        case .hrv: return (.hrv, s?.hrv.map { "\(Int($0.rounded()))" }, "HRV")
        case .ruhe: return (.heart, s?.rhr.map { "\(Int($0.rounded()))" }, "Ruhe")
        }
    }
}

struct HazeRecovery: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "HazeRecovery", intent: RecoveryIntent.self, provider: RecoveryProvider()) { RecoveryField(entry: $0) }
            .configurationDisplayName("Haze · Erholung")
            .description("Basalbedarf heute, HRV der letzten Nacht oder Ruhepuls.")
            .supportedFamilies([.accessoryCircular])
    }
}

// MARK: Schlaf + Glukose – Schlafprofil wie Apple Health, Glukosepunkte darüber

private enum SleepTone {
    static func of(_ stage: String) -> Color {
        switch stage {
        case "awake": Color(red: 1, green: 0.42, blue: 0.34)       // #ff6b57
        case "rem": Color(red: 0.369, green: 0.831, blue: 1)       // #5ed4ff
        case "deep": Color(red: 0.49, green: 0.424, blue: 0.941)   // #7d6cf0
        default: Color(red: 0.102, green: 0.549, blue: 1)          // #1a8cff Kern
        }
    }
    static func row(_ stage: String) -> Int { ["awake": 0, "rem": 1, "light": 2, "deep": 3][stage] ?? 2 }
}

// Vier Reihen (Wach, REM, Kern, Tief), jede Phase als abgerundeter Block, farbige Übergänge zwischen den Reihen.
struct Hypnogram: View {
    let night: Snapshot.Night

    var body: some View {
        Canvas { ctx, size in
            let W = size.width, H = size.height, rh = H / 4, bh = max(8, rh * 0.46)
            let span = night.end.timeIntervalSince(night.start)
            guard span > 0 else { return }
            func x(_ d: Date) -> CGFloat { CGFloat(d.timeIntervalSince(night.start) / span) * W }
            func cy(_ s: String) -> CGFloat { CGFloat(SleepTone.row(s)) * rh + rh / 2 }
            for i in 1..<4 {
                ctx.stroke(Path { $0.move(to: CGPoint(x: 0, y: CGFloat(i) * rh)); $0.addLine(to: CGPoint(x: W, y: CGFloat(i) * rh)) },
                           with: .color(.white.opacity(0.1)), lineWidth: 1)
            }
            let st = night.stages
            for (k, s) in st.enumerated() where k + 1 < st.count {
                let n = st[k + 1], xe = x(s.end)
                guard n.stage != s.stage else { continue }
                ctx.stroke(Path { $0.move(to: CGPoint(x: xe, y: cy(s.stage))); $0.addLine(to: CGPoint(x: xe, y: cy(n.stage))) },
                           with: .linearGradient(Gradient(colors: [SleepTone.of(s.stage), SleepTone.of(n.stage)]),
                                                 startPoint: CGPoint(x: xe, y: cy(s.stage)), endPoint: CGPoint(x: xe, y: cy(n.stage))),
                           style: StrokeStyle(lineWidth: 2))
            }
            for s in st {
                let a = x(s.start), w = max(3, x(s.end) - a - 1.6)
                let rect = CGRect(x: a + 0.8, y: cy(s.stage) - bh / 2, width: w, height: bh)
                ctx.fill(Path(roundedRect: rect, cornerRadius: min(bh / 2.6, w / 2)), with: .color(SleepTone.of(s.stage)))
            }
        }
        .accessibilityHidden(true)
    }
}

struct SleepProvider: TimelineProvider {
    func placeholder(in context: Context) -> SnapEntry { SnapEntry(date: .now, snapshot: nil) }
    func getSnapshot(in context: Context, completion: @escaping (SnapEntry) -> Void) { completion(SnapEntry(date: .now, snapshot: Snapshot.load())) }
    func getTimeline(in context: Context, completion: @escaping (Timeline<SnapEntry>) -> Void) {
        completion(Timeline(entries: [SnapEntry(date: .now, snapshot: Snapshot.load())], policy: .after(.now.addingTimeInterval(3600))))
    }
}

struct SleepGlucose: View {
    let entry: SnapEntry

    var body: some View {
        Group {
            if let n = entry.snapshot?.night {
                let asleep = n.stages.filter { $0.stage != "awake" }.reduce(0) { $0 + $1.end.timeIntervalSince($1.start) }
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        HStack(spacing: 6) {
                            FolioIcon(icon: .sleep, size: 16, color: Tone.ink)
                            Text(Duration.seconds(asleep).formatted(.time(pattern: .hourMinute)) + " h").font(.system(size: 16, weight: .heavy)).kerning(-0.3)
                        }
                        Spacer()
                        Text("\(n.start.formatted(date: .omitted, time: .shortened)) – \(n.end.formatted(date: .omitted, time: .shortened))")
                            .font(.system(size: 11, design: .monospaced)).foregroundStyle(Tone.ink3)
                    }
                    ZStack {
                        // Ebenen: Zielband und Linien, Schlafprofil (gedämpft), Glukosepunkte mit dunklem Rand
                        Dots(values: [], r: 2.5, fog: false, lin: 60...200)
                        Hypnogram(night: n).opacity(0.85)
                        GeometryReader { g in
                            Dots(values: nightValues(n, width: g.size.width), r: 2.5, fog: false, lin: 60...200, outline: Tone.card)
                        }
                    }
                }
            } else {
                Text("Noch keine Nacht mit Schlafphasen").font(.footnote).foregroundStyle(Tone.ink3)
            }
        }
        .foregroundStyle(Tone.ink)
        .containerBackground(for: .widget) { Color(red: 0.11, green: 0.11, blue: 0.118) }
    }

    // Glukose der Nacht auf etwa einen Punkt je 7 pt verdichten (Mittel je Abschnitt), damit die Punkte nicht verschmelzen.
    private func nightValues(_ n: Snapshot.Night, width: CGFloat) -> [Double] {
        let k = max(8, Int(width / 7)), span = n.end.timeIntervalSince(n.start)
        guard span > 0 else { return [] }
        var sums = [Double](repeating: 0, count: k), counts = [Int](repeating: 0, count: k)
        for p in n.glucose {
            let i = min(k - 1, max(0, Int(p.time.timeIntervalSince(n.start) / span * Double(k))))
            sums[i] += p.value; counts[i] += 1
        }
        // shortcut: leere Abschnitte (Lücken) werden übersprungen und rücken zusammen; bei vielen Lücken Positionen mitgeben.
        return zip(sums, counts).compactMap { $1 > 0 ? $0 / Double($1) : nil }
    }
}

struct HazeSleep: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "HazeSleep", provider: SleepProvider()) { SleepGlucose(entry: $0) }
            .configurationDisplayName("Haze · Schlaf + Glukose")
            .description("Schlafprofil der letzten Nacht wie in Health, die Glukose darüber.")
            .supportedFamilies([.systemMedium])
    }
}

// MARK: StandBy – Wert, Pfeil und Punkte; nachts gedämpftes Rot

enum StandByRange: String, AppEnum {
    case h3, h6, h12, h24
    var hours: Int { Int(rawValue.dropFirst()) ?? 6 }
    static var typeDisplayRepresentation: TypeDisplayRepresentation = "Zeitraum"
    static var caseDisplayRepresentations: [StandByRange: DisplayRepresentation] = [.h3: "3 Stunden", .h6: "6 Stunden", .h12: "12 Stunden", .h24: "24 Stunden"]
}

struct StandByIntent: WidgetConfigurationIntent {
    static var title: LocalizedStringResource = "StandBy"
    static var description = IntentDescription("Zeitraum der Punkte.")
    @Parameter(title: "Zeitraum", default: .h6) var range: StandByRange
}

struct StandByProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> SnapEntry { SnapEntry(date: .now, snapshot: nil) }
    func snapshot(for c: StandByIntent, in context: Context) async -> SnapEntry { SnapEntry(date: .now, snapshot: Snapshot.load(), hours: c.range.hours) }
    func timeline(for c: StandByIntent, in context: Context) async -> Timeline<SnapEntry> {
        var s = Snapshot.load()
        // Neuester Share-Wert wie im Haupt-Widget, damit StandBy nicht auf die App wartet.
        if let cred = Keychain.share.load(ShareCredentials.self), let raw = try? await ShareClient().readings(cred),
           let latest = ShareLatest.parse(raw), latest.time > (s?.time ?? .distantPast), var snap = s {
            snap.day = (snap.day ?? []) + [Snapshot.Point(time: latest.time, value: latest.value)]
            snap.time = latest.time; snap.value = latest.value; snap.arrow = latest.arrow
            s = snap
        }
        return Timeline(entries: [SnapEntry(date: .now, snapshot: s, hours: c.range.hours)], policy: .after(.now.addingTimeInterval(15 * 60)))
    }
}

struct StandByView: View {
    @Environment(\.widgetRenderingMode) private var mode
    let entry: SnapEntry
    private static let night = Color(red: 0.722, green: 0.2, blue: 0.165)   // #b8332a

    var body: some View {
        Group {
            if let s = entry.snapshot {
                let vals = points(s), stale = entry.date.timeIntervalSince(s.time) > 15 * 60
                // shortcut: „nachts“ = nicht vollfarbig gerendert; ob StandBy nachts so rendert, ist nur am iPhone prüfbar.
                let dark = mode != .fullColor
                VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .center, spacing: 6) {
                        Text("\(Int(s.value))").font(.system(size: 54, weight: .bold)).kerning(-2.5).monospacedDigit()
                            .strikethrough(stale).opacity(stale ? 0.45 : 1).minimumScaleFactor(0.6).lineLimit(1)
                        Text(s.arrow ?? "").font(.system(size: 24, weight: .semibold))
                        Spacer(minLength: 0)
                        if !dark { Text("\(entry.hours) h").font(.system(size: 11, design: .monospaced)).foregroundStyle(Tone.ink3) }
                    }
                    .foregroundStyle(dark ? Self.night : Tone.of(s.value))
                    Age(time: s.time).font(.system(size: 12, design: .monospaced))
                        .foregroundStyle(dark ? Self.night.opacity(0.7) : stale ? Tone.high : Tone.ink3)
                    if dark {
                        Dots(values: vals, r: entry.hours <= 3 ? 4 : 3.4, fog: false, lin: 50...220, outline: .black, mono: Self.night)
                    } else {
                        Dots(values: vals, r: entry.hours <= 3 ? 3.4 : 3)
                    }
                }
            } else {
                Text("Haze öffnen").font(.footnote).foregroundStyle(Tone.ink3)
            }
        }
        .containerBackground(for: .widget) { Color.black }
    }

    // Etwa 36 Punkte, gleich wie lang der Zeitraum ist: 3 h je 5 min, 24 h als Mittel über 40 min.
    private func points(_ s: Snapshot) -> [Double] {
        let all = (s.day ?? s.recent).filter { $0.time > s.time.addingTimeInterval(-Double(entry.hours) * 3600) }
        let step = Double(entry.hours) * 3600 / 36, from = s.time.addingTimeInterval(-Double(entry.hours) * 3600)
        var buckets = [[Double]](repeating: [], count: 36)
        for p in all { buckets[min(35, max(0, Int(p.time.timeIntervalSince(from) / step)))].append(p.value) }
        return buckets.compactMap { $0.isEmpty ? nil : $0.reduce(0, +) / Double($0.count) }
    }
}

struct HazeStandBy: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "HazeStandBy", intent: StandByIntent.self, provider: StandByProvider()) { StandByView(entry: $0) }
            .configurationDisplayName("Haze · StandBy")
            .description("Wert, Pfeil und Verlauf, nachts gedämpft rot.")
            .supportedFamilies([.systemSmall])
    }
}
