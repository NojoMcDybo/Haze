import ActivityKit
import SwiftUI
import WidgetKit

// Live-Aktivität: Sperrbild (LiveCard), CarPlay und Uhr (LiveSmall), Dynamic Island. Inhalt in Haze/LiveCard.swift.
struct LiveLock: View {
    @Environment(\.activityFamily) private var family
    @Environment(\.isActivityFullscreen) private var fullscreen
    let context: ActivityViewContext<HazeLive>

    var body: some View {
        if fullscreen {
            LiveStandBy(s: context.state, stale: context.isStale)
        } else if family == .small {
            LiveSmall(s: context.state, stale: context.isStale)
        } else {
            LiveCard(s: context.state, stale: context.isStale)
        }
    }
}

// StandBy quer über den ganzen Bildschirm (docs/design/widget-vorschau.html, „StandBy“): Das Widget bekommt dort nur die halbe
// Breite, die Live-Aktivität die ganze. Tag: links haze., Wert, Pfeil, Änderung, Puls, IOB, Basal; rechts die letzten 3 h.
// Nachts nur Wert, Pfeil und Punkte in gedämpftem Rot.
struct LiveStandBy: View {
    @Environment(\.widgetRenderingMode) private var mode
    let s: HazeLive.ContentState
    let stale: Bool
    private static let night = Color(red: 0.722, green: 0.2, blue: 0.165)   // #b8332a

    var body: some View {
        // shortcut: „nachts“ = nicht vollfarbig gerendert wie beim StandBy-Widget; nur am iPhone prüfbar.
        if mode != .fullColor { nightView } else { dayView }
    }

    // iOS legt die Ansicht im StandBy nur so groß wie die Sperrbild-Karte an (etwa 340 × 160 pt) und vergrößert sie dann
    // auf das Doppelte; darum sind alle Maße hier halb so groß wie in der Vorlage.
    private var dayView: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text("haze\(Text(".").foregroundStyle(Tone.range))").foregroundStyle(Tone.ink).font(.system(size: 13, weight: .heavy)).kerning(-0.5)
                    Spacer(minLength: 2)
                    HStack(spacing: 2) { Text("3 H ·"); Age(time: s.time) }.font(.system(size: 8, design: .monospaced))
                        .foregroundStyle(stale ? Tone.high : Tone.ink3)
                }
                .lineLimit(1).minimumScaleFactor(0.7)
                Spacer(minLength: 2)
                HStack(alignment: .center, spacing: 4) {
                    Text("\(Int(s.value))").font(.system(size: 48, weight: .bold)).kerning(-2.2).monospacedDigit()
                        .strikethrough(stale).opacity(stale ? 0.45 : 1)
                    Text(s.arrow ?? "").font(.system(size: 20, weight: .semibold))
                    VStack(alignment: .leading, spacing: 1) {
                        Text(s.delta ?? "").font(.system(size: 12, design: .monospaced)).foregroundStyle(Tone.ink2)
                        Text("MG/DL").font(.system(size: 6, design: .monospaced)).tracking(0.8).foregroundStyle(Tone.ink3)
                    }
                }
                .lineLimit(1).minimumScaleFactor(0.6)
                .foregroundStyle(Tone.of(s.value))
                Spacer(minLength: 2)
                HStack(spacing: 8) {
                    if let b = s.bpm { stat(.heart, "\(b)", Tone.ink2) }
                    if let i = s.iob { stat(.drop, "\(num(i)) E", Tone.ink3) }
                    if let b = s.basalNow { stat(.basal, num(b, 2), Tone.ink3) }
                }
                .font(.system(size: 9, design: .monospaced)).lineLimit(1).minimumScaleFactor(0.7)
            }
            .padding(11)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(white: 0.11), in: .rect(cornerRadius: 14))
            Dots(values: s.long, r: 2.4)
                .padding(10)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color(white: 0.11), in: .rect(cornerRadius: 14))
        }
        .padding(6)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.black)
    }

    private var nightView: some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 4) {
                    Text("\(Int(s.value))").font(.system(size: 62, weight: .bold)).kerning(-2.8).monospacedDigit()
                        .strikethrough(stale)
                    Text(s.arrow ?? "").font(.system(size: 24, weight: .semibold))
                }
                .lineLimit(1).minimumScaleFactor(0.6)
                Age(time: s.time).font(.system(size: 9, design: .monospaced)).opacity(0.6).padding(.leading, 3)
            }
            .foregroundStyle(Self.night)
            .fixedSize(horizontal: false, vertical: true)
            Dots(values: s.long, r: 2.8, fog: false, lin: 50...220, outline: .black, mono: Self.night)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .padding(.horizontal, 14).padding(.vertical, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.black)
    }

    private func stat(_ icon: Folio, _ text: String, _ color: Color) -> some View {
        HStack(spacing: 3) { FolioIcon(icon: icon, size: 8, color: color); Text(text) }.foregroundStyle(color)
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
                    VStack(alignment: .leading, spacing: 0) {
                        HStack(spacing: 4) {
                            Text("\(Int(s.value))").font(.system(size: 34, weight: .bold)).monospacedDigit()
                            Text(s.arrow ?? "").font(.system(size: 16, weight: .semibold))
                        }
                        .foregroundStyle(Tone.of(s.value)).opacity(context.isStale ? 0.45 : 1)
                        Age(time: s.time).font(.system(size: 11, design: .monospaced)).foregroundStyle(context.isStale ? Tone.high : Tone.ink3)
                    }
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
