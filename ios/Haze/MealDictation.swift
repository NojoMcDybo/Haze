import SwiftUI

// Diktat (Vorschau docs/design/mahlzeit-vorschau.html, Runde 5): Mikro rechts neben dem Aufnahmeknopf halten diktiert sofort.
// Die Jetzt-Seite dunkelt ab, eine Karte fährt von unten hoch. Nach oben ziehen stellt fest, „Fertig“ zieht die Karte über
// den ganzen Bildschirm und geht ins Ergebnis. Teile (Klangband, Satz, Marken) nutzt auch „nur Ton“ in der Videoaufnahme.

enum MealInk {
    static let kh = Color(red: 0.459, green: 0.722, blue: 1)      // #75b8ff
    static let fat = Color(red: 0.929, green: 0.737, blue: 0.337) // #edbc56
    static let pro = Color(red: 0.898, green: 0.541, blue: 0.816) // #e58ad0
    static let micTint = Color(red: 0.624, green: 0.816, blue: 1) // #9fd0ff
    static let green = Color(red: 0.373, green: 0.827, blue: 0.604) // #5fd39a Belastung, Training
    static func of(_ kind: String) -> Color { kind == "f" ? fat : kind == "ew" ? pro : kh }
}

// Balken nach dem Mikropegel, in der Mitte höher (Hüllkurve wie in der Vorschau).
struct SoundBand: View {
    var count: Int
    var height: CGFloat
    var minHeight: CGFloat
    var listener: Listener?
    var live = true

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: !live)) { tl in
            let s = tl.date.timeIntervalSinceReferenceDate, level = listener?.level ?? 0
            Canvas { ctx, size in
                let step = size.width / CGFloat(count), w: CGFloat = 3
                for i in 0..<count {
                    let env = sin(.pi * (Double(i) + 0.5) / Double(count))
                    let wobble = 0.3 + 0.7 * abs(sin(Double(i) * 1.3 + s * 6) * cos(Double(i) * 0.37 + s * 4.1))
                    let amp = live ? max(0.08, min(1, level * 1.5) * wobble) : 0.06
                    let h = max(3, (minHeight + (height - minHeight) * env) * amp)
                    let r = CGRect(x: step * (CGFloat(i) + 0.5) - w / 2, y: (size.height - h) / 2, width: w, height: h)
                    ctx.fill(Path(roundedRect: r, cornerRadius: 1.5), with: .linearGradient(Gradient(colors: [MealInk.micTint, MealInk.kh]), startPoint: CGPoint(x: 0, y: r.minY), endPoint: CGPoint(x: 0, y: r.maxY)))
                }
            }
        }
        .frame(height: height)
        .opacity(0.9)
        .accessibilityHidden(true)
    }
}

// Blauer Nebel hinter Klangfeld und Karte.
struct Fog: View {
    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 15)) { tl in
            let s = tl.date.timeIntervalSinceReferenceDate
            ZStack {
                Ellipse().fill(Color(red: 0.239, green: 0.541, blue: 0.839)).frame(height: 200).blur(radius: 46).opacity(0.22).offset(x: 24 * sin(s / 3.5))
                Ellipse().fill(Color(red: 0.239, green: 0.541, blue: 0.839)).frame(height: 120).blur(radius: 26).opacity(0.3).offset(x: -30 * sin(s / 4.5), y: 90)
            }
            .padding(.horizontal, -60)
        }
        .allowsHitTesting(false)
    }
}

// Der Satz live, erkannte Lebensmittel farbig unterstrichen (KH blau, Fett gelb, Eiweiß rosa).
struct SaidText: View {
    let text: String
    let heard: [Heard]
    var size: CGFloat = 24

    var body: some View {
        if text.isEmpty {
            Text("Sprich einfach los …").font(.system(size: size, weight: .semibold)).foregroundStyle(Color(white: 0.49))
        } else {
            Text(styled).font(.system(size: size, weight: .semibold)).kerning(-0.3).foregroundStyle(.white)
        }
    }

    private var styled: AttributedString {
        var a = AttributedString(text)
        let lower = text.lowercased()
        for h in heard {
            // Wortanfang des ersten Namensteils (5 Zeichen), damit „Nudeln, gekocht“ auch „Nudeln“ im Satz trifft.
            guard let key = h.name.lowercased().split(whereSeparator: { !$0.isLetter }).first.map({ String($0.prefix(5)) }), key.count >= 3,
                  let r = lower.range(of: key) else { continue }
            let end = lower[r.lowerBound...].firstIndex { !$0.isLetter } ?? lower.endIndex
            guard let lo = AttributedString.Index(r.lowerBound, within: a), let hi = AttributedString.Index(end, within: a) else { continue }
            a[lo..<hi].foregroundColor = MealInk.of(h.kind)
            a[lo..<hi].underlineStyle = .single
        }
        return a
    }
}

// Marken wie im Video: Farbpunkt, Name, Menge oder „Menge?“. Solange die Zuordnung rechnet, steht am Ende „sucht …“ mit Kreisel.
struct HeardChips: View {
    let heard: [Heard]
    var empty: String
    var searching = false

    var body: some View {
        if heard.isEmpty && !searching {
            Text(empty).font(.system(size: 13)).foregroundStyle(Color(white: 0.63))
        } else {
            Flow(spacing: 8) {
                ForEach(heard, id: \.self) { h in
                    HStack(spacing: 6) {
                        Circle().fill(MealInk.of(h.kind)).frame(width: 8, height: 8)
                        Text(h.name).font(.system(size: 12.5, weight: .semibold)).lineLimit(1)
                        Text(h.label).font(Theme.mono(11.5)).foregroundStyle(h.stated ? Color(white: 0.63) : MealInk.fat)
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 10).padding(.vertical, 6)
                    .background(Color(white: 0.086).opacity(0.82), in: .rect(cornerRadius: 12))
                    .transition(.scale(scale: 0.9).combined(with: .opacity))
                }
                if searching {
                    HStack(spacing: 6) {
                        ProgressView().controlSize(.mini).tint(MealInk.micTint)
                        Text("sucht …").font(.system(size: 12.5, weight: .semibold))
                    }
                    .foregroundStyle(Color(white: 0.82))
                    .padding(.horizontal, 10).padding(.vertical, 6)
                    .background(Color(white: 0.086).opacity(0.82), in: .rect(cornerRadius: 12))
                    .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(MealInk.kh.opacity(0.35), style: StrokeStyle(lineWidth: 1, dash: [3, 3])) }
                    .transition(.opacity)
                    .accessibilityLabel("Haze sucht")
                }
            }
            .animation(Theme.spring, value: heard)
            .animation(Theme.spring, value: searching)
        }
    }
}

// Zeilenumbruch für Marken.
struct Flow: Layout {
    var spacing: CGFloat = 8
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(proposal.width ?? .infinity, subviews)
        return CGSize(width: proposal.width ?? rows.map(\.width).max() ?? 0, height: rows.last.map { $0.y + $0.height } ?? 0)
    }
    func placeSubviews(in b: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for row in arrange(b.width, subviews) {
            var x = b.minX
            for i in row.items { let s = subviews[i].sizeThatFits(.unspecified); subviews[i].place(at: CGPoint(x: x, y: b.minY + row.y), proposal: .unspecified); x += s.width + spacing }
        }
    }
    private struct Row { var items: [Int] = [], width: CGFloat = 0, height: CGFloat = 0, y: CGFloat = 0 }
    private func arrange(_ maxW: CGFloat, _ subviews: Subviews) -> [Row] {
        var rows = [Row()]
        for (i, v) in subviews.enumerated() {
            let s = v.sizeThatFits(.unspecified)
            if !rows[rows.count - 1].items.isEmpty && rows[rows.count - 1].width + spacing + s.width > maxW {
                let last = rows[rows.count - 1]; rows.append(Row(y: last.y + last.height + spacing))
            }
            var r = rows[rows.count - 1]
            r.width += (r.items.isEmpty ? 0 : spacing) + s.width; r.height = max(r.height, s.height); r.items.append(i)
            rows[rows.count - 1] = r
        }
        return rows
    }
}

// Mikro in der Leiste: 52 pt, blau getönt. Halten diktiert, nach oben ziehen (> 70 pt) stellt fest, unter 0,4 s bricht ab.
struct MicControl: View {
    enum Phase { case idle, hold, locked, done }
    var state: Phase
    let begin: () -> Void
    let lock: () -> Void
    let end: (_ held: Bool) -> Void
    let finish: () -> Void
    @State private var down: Date?
    @State private var dy: CGFloat = 0

    var body: some View {
        let active = state != .idle
        ZStack {
            if state == .hold || state == .locked {
                // Schloss-Streifen über dem Mikro: hoch mit Pfeil beim Halten, blau und rund, sobald festgestellt.
                VStack(spacing: 0) {
                    FolioIcon(icon: .lock, size: 18, color: state == .locked ? Color(red: 0.043, green: 0.102, blue: 0.165) : .white)
                    if state == .hold { Spacer(minLength: 0); FolioIcon(icon: .up, size: 16, color: Color(white: 0.63)) }
                }
                // Runde 7: kürzer und tiefer (vorher 84 pt bei −96), bleibt so in der Knopfzone unter Satz und Marken.
                .padding(.vertical, state == .hold ? 9 : 13)
                .frame(width: 44, height: state == .hold ? 64 : 44)
                .background(state == .locked ? MealInk.kh : Color(white: 0.17).opacity(0.92), in: .capsule)
                .offset(y: state == .hold ? -80 : -62)
                .transition(.opacity.combined(with: .offset(y: 12)))
            }
            Circle()
                .fill(state == .done ? Color(red: 0.188, green: 0.82, blue: 0.345) : active ? MealInk.kh : MealInk.kh.opacity(0.2))
                .overlay { if !active { Circle().strokeBorder(MealInk.kh.opacity(0.55), lineWidth: 1.5) } }
                .overlay {
                    FolioIcon(icon: state == .done ? .check : .mic, size: active ? 30 : 23, color: active ? Color(red: 0.043, green: 0.102, blue: 0.165) : Theme.range)
                }
                .frame(width: active ? 72 : 52, height: active ? 72 : 52)
                .offset(y: dy)
        }
        .frame(width: 52, height: 52)
        .contentShape(.circle)
        .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .global)
            .onChanged { v in
                guard state != .locked else { return }
                if down == nil { down = .now; begin() }
                let y = min(0, v.translation.height)
                if y < -64 { dy = 0; lock() } else { dy = y }
            }
            .onEnded { _ in
                dy = 0
                if state == .locked { if down == nil { finish() }; down = nil; return }
                let held = down.map { Date.now.timeIntervalSince($0) >= 0.4 } ?? false
                down = nil
                end(held)
            })
        // Vor dem Überzug: „Fertig“ bleibt so ein eigener Knopf für VoiceOver.
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(state == .locked ? "Diktat läuft, festgestellt" : "Diktieren, halten")
        .accessibilityAction(named: "Fertig") { finish() }
        .overlay(alignment: .trailing) {
            if state == .locked {
                Button(action: finish) {
                    HStack(spacing: 8) { FolioIcon(icon: .check, size: 18, color: Color(white: 0.11)); Text("Fertig") }
                        .font(.system(size: 16, weight: .bold)).foregroundStyle(Color(white: 0.11))
                        .frame(width: 170, height: 50).background(Color(white: 0.96), in: .rect(cornerRadius: 16))
                }
                .buttonStyle(Press(feel: .primary))
                .offset(x: -(52 + 20))
                .transition(.opacity.combined(with: .scale(scale: 0.95)))
            }
        }
        .animation(Theme.spring, value: state)
        .sensoryFeedback(.impact(weight: .heavy), trigger: state) { _, new in new == .locked }
    }
}

// Karte von unten (~520 pt, Ecken 34): Titel „Diktat“ mit Zeitmarke, Klangband, Satz in 24 pt, Marken. Fertig: ganzer Bildschirm.
struct DictationCard: View {
    @Environment(Model.self) private var model
    let capture: Capture
    let locked: Bool
    let full: Bool
    let inset: EdgeInsets

    var body: some View {
        GeometryReader { g in
            let h = full ? g.size.height + inset.top + inset.bottom : min(560, g.size.height * 0.86)
            VStack(alignment: .leading, spacing: 0) {
                if !full { Capsule().fill(Color(white: 0.28)).frame(width: 38, height: 5).frame(maxWidth: .infinity).padding(.bottom, 12) }
                HStack {
                    Text("Diktat").font(.system(size: 20, weight: .heavy)).kerning(-0.4).foregroundStyle(.white)
                    Spacer()
                    timer
                }
                .padding(.top, 6)
                SoundBand(count: 34, height: 50, minHeight: 8, listener: capture.listener, live: !full).padding(.top, 14).padding(.bottom, 8)
                SaidText(text: capture.listener.failed ?? capture.listener.text, heard: model.meals.heard, size: 24)
                    // Runde 8: das ganze Diktat, bei Bedarf kleiner; erst ab sechs Zeilen fallen ältere Wörter oben weg.
                    .lineLimit(6).minimumScaleFactor(0.55).truncationMode(.head)
                    .frame(maxWidth: .infinity, minHeight: 88, alignment: .topLeading)
                HeardChips(heard: model.meals.heard, empty: Assistant.onDevice ? "Lebensmittel erscheinen beim Sprechen" : "Lebensmittel erscheinen nach dem Loslassen",
                           searching: model.meals.listening)
                    .padding(.top, 14)
                Spacer(minLength: 0)
                // Knopfzone (Runde 7): darin nur Mikro, Schloss und der Hinweis links; Satz und Marken enden darüber.
                ZStack(alignment: .bottomLeading) {
                    Color.clear
                    if !locked && !full {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Halten zum Sprechen").foregroundStyle(Color(white: 0.63))
                            Text("nach oben ziehen: feststellen").foregroundStyle(Color(white: 0.82))
                        }
                        .font(.system(size: 13))
                        .padding(.bottom, max(inset.bottom, 14) + 40)
                    }
                }
                .frame(height: full ? 0 : DictationCard.zone)
            }
            .padding(.horizontal, 22)
            .padding(.top, full ? inset.top + 62 : 10)
            .frame(width: g.size.width, height: h, alignment: .top)
            .background {
                ZStack(alignment: .top) {
                    RadialGradient(colors: [Color(red: 0.122, green: 0.259, blue: 0.4), Color(red: 0.078, green: 0.102, blue: 0.129), Color(red: 0.055, green: 0.055, blue: 0.063)],
                                   center: .top, startRadius: 0, endRadius: 520)
                    Fog().offset(y: -60).opacity(0.7)
                }
            }
            .clipShape(.rect(topLeadingRadius: full ? 0 : 34, topTrailingRadius: full ? 0 : 34))
            .shadow(color: .black.opacity(0.6), radius: 30, y: -20)
            .frame(maxHeight: .infinity, alignment: .bottom)
        }
        .ignoresSafeArea()
        .onChange(of: capture.listener.text) { _, t in model.meals.hear(t) }
    }

    static let zone: CGFloat = 210

    private var timer: some View {
        TimelineView(.periodic(from: capture.started, by: 1)) { tl in
            let s = Int(tl.date.timeIntervalSince(capture.started))
            HStack(spacing: 7) {
                Text(String(format: "%d:%02d", s / 60, s % 60)).monospacedDigit()
                Text("·").opacity(0.5)
                FolioIcon(icon: locked ? .lock : .mic, size: 13, color: locked ? MealInk.micTint : .white)
            }
            .font(.system(size: 12.5, weight: .semibold)).foregroundStyle(.white)
            .padding(.horizontal, 10).padding(.vertical, 6)
            .background(Color(white: 0.086).opacity(0.82), in: .rect(cornerRadius: 12))
        }
    }
}

// Ein Schritt im Protokoll der Auswertung: läuft (Kreisel), fertig (grün) oder fehlgeschlagen (rot).
struct StepRow: View {
    let step: MealStep
    var compact = false
    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Group {
                switch step.state {
                case .running: ProgressView().controlSize(.small)
                case .done: Image(systemName: "checkmark.circle.fill").foregroundStyle(MealInk.green)
                case .failed: Image(systemName: "exclamationmark.circle.fill").foregroundStyle(Theme.high)
                }
            }
            .font(.system(size: 15))
            .frame(width: 18, height: 18)
            VStack(alignment: .leading, spacing: 2) {
                Text(step.title).font(.system(size: 14, weight: .semibold)).foregroundStyle(Theme.ink)
                    .lineLimit(compact ? 2 : nil).truncationMode(.head)
                if let d = step.detail {
                    Text(d).font(.caption).foregroundStyle(Theme.ink2).lineLimit(compact ? 3 : nil).truncationMode(.head)
                }
            }
            Spacer(minLength: 0)
        }
        .transition(.move(edge: .bottom).combined(with: .opacity))
        .accessibilityElement(children: .combine)
    }
}
