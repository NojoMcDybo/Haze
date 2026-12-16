import ActivityKit
import SwiftUI
import WidgetKit

// Live-Aktivität: Sperrbild (LiveCard), CarPlay und Uhr (LiveSmall), Dynamic Island. Inhalt in Haze/LiveCard.swift.
struct LiveLock: View {
    @Environment(\.activityFamily) private var family
    let context: ActivityViewContext<HazeLive>

    var body: some View {
        if family == .small {
            LiveSmall(s: context.state, stale: context.isStale)
        } else {
            LiveCard(s: context.state, stale: context.isStale)
        }
    }
}

struct HazeLiveWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: HazeLive.self) { context in
            LiveLock(context: context)
                .widgetURL(URL(string: context.state.mode == .ketone ? "haze://keton" : "haze://"))
                .activityBackgroundTint(Tone.card.opacity(0.92))
                .activitySystemActionForegroundColor(Tone.ink)
        } dynamicIsland: { context in
            let s = context.state
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    HStack(spacing: 4) {
                        Text("\(Int(s.value))").font(.system(size: 34, weight: .bold)).monospacedDigit()
                        Text(s.arrow ?? "").font(.system(size: 16, weight: .semibold))
                    }
                    .foregroundStyle(Tone.of(s.value)).opacity(context.isStale ? 0.45 : 1)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    IslandRight(s: s).font(.system(size: 15, weight: .semibold))
                }
                DynamicIslandExpandedRegion(.bottom) {
                    Dots(values: s.hour, r: 2.4).frame(height: 44)
                }
            } compactLeading: {
                IslandLeft(s: s).opacity(context.isStale ? 0.45 : 1)
            } compactTrailing: {
                IslandRight(s: s)
            } minimal: {
                Text("\(Int(s.value))").font(.system(size: 13, weight: .bold)).monospacedDigit().foregroundStyle(Tone.of(s.value))
            }
            .keylineTint(s.tint)
        }
        .supplementalActivityFamilies([.small])
    }
}

private struct IslandLeft: View {
    let s: HazeLive.ContentState
    var body: some View {
        Text(s.left == .wertPfeil ? "\(Int(s.value)) \(s.arrow ?? "")" : "\(Int(s.value))")
            .font(.system(size: 14, weight: .bold)).monospacedDigit().foregroundStyle(Tone.of(s.value))
    }
}

private struct IslandRight: View {
    let s: HazeLive.ContentState
    var body: some View {
        Group {
            switch s.right {
            case .aenderung: Text(s.delta ?? "–").foregroundStyle(Tone.ink2)
            case .pfeil: Text(s.arrow ?? "–")
            case .puls:
                HStack(spacing: 3) { FolioIcon(icon: .heart, size: 11, color: s.hard ? Tone.low : Tone.train); Text(s.bpm.map(String.init) ?? "–") }
            case .laufzeit:
                if let start = s.start, !s.after { Text(start, style: .timer).frame(maxWidth: 44) } else { Text("–") }
            case .keton:
                HStack(spacing: 3) { FolioIcon(icon: .ketone, size: 12, color: Tone.ket); Text(s.ketone.map { num($0) } ?? "–") }.foregroundStyle(Tone.ket)
            case .basal:
                Text(s.basalNeed.map { "\($0 > 0 ? "+" : $0 < 0 ? "−" : "±")\(Int(abs($0).rounded())) %" } ?? "–").foregroundStyle(Tone.range)
            }
        }
        .font(.system(size: 14, weight: .semibold)).monospacedDigit()
    }
}
