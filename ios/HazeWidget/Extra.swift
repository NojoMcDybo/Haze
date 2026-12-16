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
