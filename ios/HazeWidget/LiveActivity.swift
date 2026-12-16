import ActivityKit
import SwiftUI
import WidgetKit

// Live-Aktivität nach docs/design/widget-vorschau.html (Reiter Training, Basal, Ketone, CarPlay, Einstellungen).
// Punkte wie Nebel: log. Skala 40–400, Zielband schwach, Linie bei 70 rot und 180 gelb, im Ziel weiß; „groß“ und CarPlay linear.
private enum Tone {
    static let low = Color(red: 1, green: 0.475, blue: 0.443)          // #ff7971
    static let high = Color(red: 0.929, green: 0.737, blue: 0.337)     // #edbc56
    static let train = Color(red: 0.373, green: 0.827, blue: 0.604)    // #5fd39a
    static let ket = Color(red: 0.78, green: 0.651, blue: 1)           // #c7a6ff
    static let range = Color(red: 0.459, green: 0.722, blue: 1)        // #75b8ff
    static let night = Color(red: 0.561, green: 0.525, blue: 1)        // #8f86ff
    static let sick = Color(red: 0.898, green: 0.541, blue: 0.816)     // #e58ad0
    static let ink = Color(red: 0.961, green: 0.961, blue: 0.969)      // #f5f5f7
    static let ink2 = Color(red: 0.631, green: 0.631, blue: 0.651)     // #a1a1a6
    static let ink3 = Color(red: 0.486, green: 0.486, blue: 0.51)      // #7c7c82
    static let card = Color(red: 0.055, green: 0.055, blue: 0.063)     // #0e0e10
    static func of(_ v: Double) -> Color { v < 70 ? low : v > 180 ? high : ink }
}

private func num(_ v: Double, _ digits: Int = 1) -> String {
    v.formatted(.number.precision(.fractionLength(digits)).locale(Locale(identifier: "de_DE")))
}

private extension HazeLive.ContentState {
    var tint: Color {
        switch mode {
        case .training: Tone.train
        case .ketone: Tone.ket
        case .basal: Tone.range
        case .nacht: Tone.night
        case .glukose: Tone.ink2
        }
    }
    var basalText: String? {
        guard let p = basalNeed else { return nil }
        let r = basalNow.map { " · \(num($0, 2)) E/h" } ?? ""
        return "\(p > 0 ? "+" : p < 0 ? "−" : "±")\(Int(abs(p).rounded())) %\(r)"
    }
}

// Punktgrafik. `lin` schaltet auf lineare Skala; `ketones` legt violette Rauten mit eigener Skala 0–1,5 mmol/l darüber.
struct Dots: View {
    var values: [Double]
    var r: CGFloat = 2.5
    var fog = true
    var lin: ClosedRange<Double>?
    var ketones: [(x: Double, v: Double)] = []

    var body: some View {
        Canvas { ctx, size in
            let w = size.width, h = size.height, n = values.count
            func y(_ v: Double) -> CGFloat {
                if let lin {
                    let c = min(max(v, lin.lowerBound), lin.upperBound)
                    return r + (h - 2 * r) * (1 - (c - lin.lowerBound) / (lin.upperBound - lin.lowerBound))
                }
                return r + (h - 2 * r) * (1 - log(min(max(v, 40), 400) / 40) / log(10))
            }
            let slot = n > 1 ? (w - r) / CGFloat(fog ? n : n - 1) : 0
            func x(_ i: Int) -> CGFloat { r + CGFloat(i) * slot }
            let now = x(max(n - 1, 0))
            ctx.fill(Path(CGRect(x: 0, y: y(180), width: now + 3, height: y(70) - y(180))), with: .color(Tone.ink.opacity(0.07)))
            ctx.stroke(Path { $0.move(to: CGPoint(x: 0, y: y(70))); $0.addLine(to: CGPoint(x: w, y: y(70))) }, with: .color(Tone.low.opacity(0.9)), lineWidth: 1)
            ctx.stroke(Path { $0.move(to: CGPoint(x: 0, y: y(180))); $0.addLine(to: CGPoint(x: w, y: y(180))) }, with: .color(Tone.high.opacity(0.78)), lineWidth: 1)
            if fog {
                ctx.stroke(Path { $0.move(to: CGPoint(x: now, y: 0)); $0.addLine(to: CGPoint(x: now, y: h)) },
                           with: .color(Tone.ink.opacity(0.22)), style: StrokeStyle(lineWidth: 1, dash: [2, 3]))
            }
            for (i, v) in values.enumerated() {
                ctx.fill(Path(ellipseIn: CGRect(x: x(i) - r, y: y(v) - r, width: 2 * r, height: 2 * r)), with: .color(Tone.of(v)))
            }
            guard !ketones.isEmpty else { return }
            func kp(_ k: (x: Double, v: Double)) -> CGPoint { CGPoint(x: 3 + k.x * (w - 6), y: h - 6 - min(k.v, 1.5) / 1.5 * (h - 14)) }
            ctx.stroke(Path { p in for (i, k) in ketones.enumerated() { if i == 0 { p.move(to: kp(k)) } else { p.addLine(to: kp(k)) } } },
                       with: .color(Tone.ket.opacity(0.45)), style: StrokeStyle(lineWidth: 1.5, dash: [3, 3]))
            for k in ketones {
                let c = kp(k), d = Path { p in
                    p.move(to: CGPoint(x: c.x, y: c.y - 6)); p.addLine(to: CGPoint(x: c.x + 6, y: c.y))
                    p.addLine(to: CGPoint(x: c.x, y: c.y + 6)); p.addLine(to: CGPoint(x: c.x - 6, y: c.y)); p.closeSubpath()
                }
                ctx.stroke(d, with: .color(Tone.card), lineWidth: 2)
                ctx.fill(d, with: .color(Tone.ket))
            }
        }
        .accessibilityHidden(true)
    }
}

struct LiveCard: View {
    let s: HazeLive.ContentState
    var stale = false

    var body: some View {
        Group {
            switch s.size {
            case .klein:
                HStack {
                    value(32)
                    Spacer(minLength: 8)
                    VStack(alignment: .trailing, spacing: 3) { brand; info }
                }
            case .mittel:
                VStack(alignment: .leading, spacing: 8) {
                    head
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 6) { value(46); info }
                        Spacer(minLength: 0)
                        chart(s.hour, lin: nil).frame(width: 140, height: 62)
                    }
                    contextLine
                }
            case .gross:
                VStack(alignment: .leading, spacing: 8) {
                    HStack(alignment: .top) {
                        value(40)
                        Spacer(minLength: 8)
                        VStack(alignment: .trailing, spacing: 3) { brand; label; info }
                    }
                    chart(s.long, lin: 50...250, r: 2.2).frame(height: 74)
                }
            }
        }
        .padding(.horizontal, 16).padding(.vertical, s.size == .klein ? 11 : 13)
        .foregroundStyle(Tone.ink)
    }

    private var brand: some View {
        (Text("haze").foregroundStyle(Tone.ink) + Text(".").foregroundStyle(Tone.range)).font(.system(size: 15, weight: .heavy)).kerning(-0.5)
    }

    @ViewBuilder private var label: some View {
        Group {
            switch s.mode {
            case .training:
                if let start = s.start, !s.after {
                    HStack(spacing: 4) { Text("TRAINING ·"); Text(start, style: .timer).monospacedDigit() }
                } else { Text(s.after ? "NACH DEM TRAINING" : "TRAINING") }
            case .ketone: Text("KETONE")
            case .basal: Text("BASAL")
            case .nacht: Text("NACHT")
            case .glukose: Text("GLUKOSE")
            }
        }
        .font(.system(size: 10, weight: .semibold, design: .monospaced)).kerning(1.4).foregroundStyle(s.tint)
    }

    private var head: some View {
        HStack(alignment: .firstTextBaseline) { brand; Spacer(); label }
    }

    private func value(_ fs: CGFloat) -> some View {
        HStack(alignment: .center, spacing: 5) {
            Text("\(Int(s.value))").font(.system(size: fs, weight: .bold)).kerning(-fs / 20).monospacedDigit()
                .strikethrough(stale).opacity(stale ? 0.45 : 1)
            Text(s.arrow ?? "").font(.system(size: fs * 0.42, weight: .semibold))
            if stale {
                Text("veraltet").font(.system(size: max(11, fs * 0.28), weight: .semibold, design: .monospaced)).foregroundStyle(Tone.high)
            } else if let d = s.delta {
                Text(d).font(.system(size: (fs * 0.32).rounded(), design: .monospaced)).foregroundStyle(Tone.ink2)
            }
        }
        .foregroundStyle(Tone.of(s.value))
    }

    @ViewBuilder private var info: some View {
        HStack(spacing: 4) {
            switch s.mode {
            case .training:
                FolioIcon(icon: .heart, size: 11, color: s.hard ? Tone.low : Tone.ink2)
                Text(s.bpm.map { "\($0) bpm" } ?? "kein Puls")
            case .ketone:
                FolioIcon(icon: .ketone, size: 12, color: Tone.ket)
                if let k = s.ketone {
                    Text("\(num(k)) mmol/l").foregroundStyle(Tone.ket)
                    if let t = s.ketoneAt { Text(t, style: .relative).foregroundStyle(Tone.ink3) }
                } else { Text("kein Wert") }
            case .basal:
                FolioIcon(icon: .basal, size: 12, color: Tone.range)
                Text(s.basalText ?? "–")
            case .nacht, .glukose:
                FolioIcon(icon: .drop, size: 10, color: Tone.ink2)
                Text(s.iob.map { "\(num($0)) E" } ?? "–")
            }
        }
        .font(.system(size: 12, design: .monospaced)).foregroundStyle(Tone.ink2).lineLimit(1)
    }

    // Unterste Zeile: Basal mit der Lage (Puls im Training, sonst HRV), Ketone mit der Zeit über 250.
    @ViewBuilder private var contextLine: some View {
        if s.mode == .basal, let c = s.context {
            HStack {
                HStack(spacing: 5) { FolioIcon(icon: c.kind == "puls" ? .heart : .hrv, size: 12, color: Tone.ink3); Text(c.label.uppercased()) }
                    .font(.system(size: 10, weight: .semibold, design: .monospaced)).kerning(1).foregroundStyle(Tone.ink3)
                Spacer()
                Text(c.value).font(.system(size: 15, weight: .semibold)).foregroundStyle(c.alert ? Tone.sick : Tone.ink)
            }
        } else if s.mode == .ketone, let since = s.highSince {
            HStack(spacing: 5) {
                FolioIcon(icon: .sick, size: 12, color: Tone.ink3)
                Text("SEIT").font(.system(size: 10, weight: .semibold, design: .monospaced)).foregroundStyle(Tone.ink3)
                Text(since, style: .relative).font(.system(size: 12, design: .monospaced)).foregroundStyle(Tone.ink2)
                Spacer()
                if let iob = s.iob {
                    FolioIcon(icon: .drop, size: 10, color: Tone.ink3)
                    Text("\(num(iob)) E").font(.system(size: 12, design: .monospaced)).foregroundStyle(Tone.ink2)
                }
            }
        }
    }

    private func chart(_ values: [Double], lin: ClosedRange<Double>?, r: CGFloat = 2.5) -> some View {
        Dots(values: values, r: r, fog: lin == nil, lin: lin, ketones: s.mode == .ketone ? ketonePoints(values.count) : [])
    }

    // Ketone auf die Zeitachse der Glukosepunkte legen (Abstand 5 min, letzter Punkt = Messzeit).
    private func ketonePoints(_ n: Int) -> [(x: Double, v: Double)] {
        guard n > 1 else { return [] }
        let span = Double(n) * 300, from = s.time.addingTimeInterval(-Double(n - 1) * 300)
        return s.ketones.compactMap { k -> (x: Double, v: Double)? in
            let x = k.time.timeIntervalSince(from) / span
            return (0...1).contains(x) ? (x, k.value) : nil
        }
    }
}

// CarPlay und Smart Stack der Uhr (.small): Wert groß, Pfeil, Änderung, IOB, 2 h linear.
struct LiveSmall: View {
    let s: HazeLive.ContentState
    var stale = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .center, spacing: 6) {
                Text("\(Int(s.value))").font(.system(size: 40, weight: .bold)).kerning(-1.5).monospacedDigit()
                    .strikethrough(stale).opacity(stale ? 0.45 : 1)
                Text(s.arrow ?? "").font(.system(size: 18, weight: .semibold))
                Text(stale ? "veraltet" : (s.delta ?? "")).font(.system(size: 13, design: .monospaced)).foregroundStyle(stale ? Tone.high : Tone.ink2)
                Spacer(minLength: 0)
                if let iob = s.iob {
                    HStack(spacing: 3) { FolioIcon(icon: .drop, size: 10, color: Tone.ink3); Text("\(num(iob)) E") }
                        .font(.system(size: 12, design: .monospaced)).foregroundStyle(Tone.ink3)
                }
            }
            .foregroundStyle(Tone.of(s.value))
            Dots(values: Array(s.long.suffix(24)), r: 2.6, fog: false, lin: 50...200)
        }
        .padding(10)
        .foregroundStyle(Tone.ink)
    }
}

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
