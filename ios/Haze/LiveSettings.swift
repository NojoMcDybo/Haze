import SwiftUI

// Einstellungen › Live-Aktivitäten (Vorlage, Reiter Einstellungen): Reihenfolge am Griff ziehen, Schalter, Antippen öffnet die Ansicht.
extension HazeLive.Mode {
    var color: Color {
        switch self {
        case .training: Tone.train
        case .ketone: Tone.ket
        case .basal: Tone.range
        case .nacht: Tone.night
        case .glukose: Tone.ink
        }
    }
}

struct LiveSettings: View {
    @Environment(Model.self) private var model
    let back: () -> Void
    @State private var open: HazeLive.Mode?

    var body: some View {
        Group {
            if let m = open {
                LiveDetail(mode: m, back: { withAnimation(Theme.spring) { open = nil } })
                    .transition(.move(edge: .trailing).combined(with: .opacity))
            } else {
                LiveList(back: back, open: { m in withAnimation(Theme.spring) { open = m } })
                    .transition(.move(edge: .leading).combined(with: .opacity))
            }
        }
    }
}

private struct BackButton: View {
    let title: String
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Label(title, systemImage: "chevron.left").font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.ink2).reach(13)
        }
        .buttonStyle(Press())
    }
}

private struct ModeBadge: View {
    let mode: HazeLive.Mode
    var size: CGFloat = 32
    var dim = false
    var body: some View {
        Circle().fill(mode.color).frame(width: size, height: size)
            .overlay { FolioIcon(icon: mode.icon, size: size * 0.53, color: Color(white: 0.06)) }
            .opacity(dim ? 0.35 : 1)
    }
}

private struct LiveList: View {
    @Environment(Model.self) private var model
    let back: () -> Void
    let open: (HazeLive.Mode) -> Void
    // Ziehen: welche Zeile, ab welcher Stelle, wie weit. Die Reihenfolge wird erst beim Loslassen gespeichert.
    @State private var drag: (mode: HazeLive.Mode, from: Int, dy: CGFloat)?
    @State private var lift = 0
    @State private var drop = 0
    private let rowH: CGFloat = 62

    var body: some View {
        let live = model.live, items = live.items
        Fitting {
            VStack(alignment: .leading, spacing: 0) {
                BackButton(title: "Einstellungen", action: back)
                Text("Live-Aktivitäten").font(.system(size: 22, weight: .heavy)).kerning(-0.6).padding(.top, 10)
                Text("Es läuft immer nur eine: die oberste, die gerade zutrifft.").font(.caption).foregroundStyle(Theme.ink3).padding(.top, 4)
                Text("REIHENFOLGE").font(Theme.mono(10)).tracking(1.6).foregroundStyle(Theme.ink3).padding(.top, 18).padding(.bottom, 8)
                ZStack(alignment: .top) {
                    ForEach(items) { item in
                        let i = shownIndex(item.mode, items), dragged = drag?.mode == item.mode
                        row(item, running: live.active == item.mode)
                            .frame(height: rowH)
                            .offset(y: CGFloat(i) * rowH + (dragged ? draggedOffset(items) : 0))
                            .scaleEffect(dragged ? 1.03 : 1)
                            .shadow(color: .black.opacity(dragged ? 0.25 : 0), radius: dragged ? 12 : 0, y: dragged ? 6 : 0)
                            .zIndex(dragged ? 1 : 0)
                            .animation(dragged ? nil : Theme.spring, value: i)
                    }
                }
                .frame(height: CGFloat(items.count) * rowH, alignment: .top)
                .background(Theme.card, in: .rect(cornerRadius: 15))
                .sensoryFeedback(.impact(weight: .medium, intensity: 0.8), trigger: lift)
                .sensoryFeedback(.selection, trigger: drag.map { target($0, items) } ?? -1)
                .sensoryFeedback(.impact(flexibility: .soft, intensity: 0.6), trigger: drop)
                Text("Zum Verschieben am Griff ziehen. Antippen öffnet die Ansicht.").font(.caption).foregroundStyle(Theme.ink3).padding(.top, 8)
                Text("Haze startet die Live-Aktivität, solange die App offen ist, und wechselt danach nur die Ansicht. Außerhalb des Trainings wechselt sie beim nächsten Abruf; wie oft iOS Haze dafür weckt, ist nicht geprüft.")
                    .font(.caption).foregroundStyle(Theme.ink3).padding(.top, 14)
            }
            .padding(.horizontal, 20)
        }
    }

    private func target(_ d: (mode: HazeLive.Mode, from: Int, dy: CGFloat), _ items: [LiveItem]) -> Int {
        min(max(d.from + Int((d.dy / rowH).rounded()), 0), items.count - 1)
    }

    // Platz einer Zeile, während eine andere gezogen wird: die übrigen rücken auf.
    private func shownIndex(_ mode: HazeLive.Mode, _ items: [LiveItem]) -> Int {
        guard let i = items.firstIndex(where: { $0.mode == mode }) else { return 0 }
        guard let d = drag else { return i }
        let t = target(d, items)
        if mode == d.mode { return d.from }
        if d.from < t, i > d.from, i <= t { return i - 1 }
        if d.from > t, i >= t, i < d.from { return i + 1 }
        return i
    }

    private func draggedOffset(_ items: [LiveItem]) -> CGFloat {
        guard let d = drag else { return 0 }
        return min(max(d.dy, -CGFloat(d.from) * rowH - 8), CGFloat(items.count - 1 - d.from) * rowH + 8)
    }

    private func row(_ item: LiveItem, running: Bool) -> some View {
        let live = model.live
        return HStack(spacing: 12) {
            FolioIcon(icon: .grip, size: 20, color: Theme.ink3)
                .padding(.vertical, 12).padding(.trailing, 4).contentShape(.rect)
                .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .global)
                    .onChanged { g in
                        if drag == nil, let i = live.items.firstIndex(where: { $0.mode == item.mode }) { drag = (item.mode, i, 0); lift += 1 }
                        drag?.dy = g.translation.height
                    }
                    .onEnded { _ in
                        guard let d = drag else { return }
                        let t = target(d, live.items)
                        withAnimation(Theme.spring) {
                            if t != d.from { live.items.move(fromOffsets: IndexSet(integer: d.from), toOffset: t > d.from ? t + 1 : t) }
                            drag = nil
                        }
                        drop += 1
                    })
                .accessibilityLabel("Verschieben")
            Button { open(item.mode) } label: {
                HStack(spacing: 12) {
                    ModeBadge(mode: item.mode, dim: !item.on)
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(item.mode.title).font(.system(size: 15, weight: .semibold))
                            if running && item.on {
                                Text("läuft").font(Theme.mono(9.5, .semibold)).foregroundStyle(Tone.train)
                                    .padding(.horizontal, 6).padding(.vertical, 2).background(Tone.train.opacity(0.16), in: .capsule)
                            }
                        }
                        Text(item.mode.when).font(.caption).foregroundStyle(Theme.ink3).lineLimit(1)
                    }
                    .opacity(item.on ? 1 : 0.45)
                    Spacer(minLength: 4)
                }
                .contentShape(.rect)
            }
            .buttonStyle(Press(feel: .row))
            Toggle(item.mode.title, isOn: binding(item.mode)).labelsHidden()
            FolioIcon(icon: .chev, size: 14, color: Theme.ink3)
        }
        .padding(.horizontal, 14)
        .background(drag?.mode == item.mode ? Theme.card : .clear, in: .rect(cornerRadius: 15))
        .animation(Theme.spring, value: item.on)
    }

    private func binding(_ mode: HazeLive.Mode) -> Binding<Bool> {
        let live = model.live
        return Binding(get: { live.items.first { $0.mode == mode }?.on ?? false },
                       set: { on in if let i = live.items.firstIndex(where: { $0.mode == mode }) { live.items[i].on = on } })
    }
}

private struct LiveDetail: View {
    @Environment(Model.self) private var model
    let mode: HazeLive.Mode
    let back: () -> Void

    var body: some View {
        let live = model.live
        let i = live.items.firstIndex { $0.mode == mode } ?? 0, item = live.items[i], s = live.preview(item)
        Fitting {
            VStack(alignment: .leading, spacing: 0) {
                BackButton(title: "Live-Aktivitäten", action: back)
                HStack(spacing: 10) {
                    ModeBadge(mode: mode, size: 36)
                    Text(mode.title).font(.system(size: 22, weight: .heavy)).kerning(-0.6)
                }
                .padding(.top, 10)
                VStack(spacing: 12) {
                    HStack {
                        Text(item.left == .wertPfeil ? "\(Int(s.value)) \(s.arrow ?? "")" : "\(Int(s.value))").foregroundStyle(Tone.of(s.value))
                        Spacer()
                        Text(rightText(item.right, s)).foregroundStyle(Tone.ink)
                    }
                    .font(.system(size: 14, weight: .bold)).monospacedDigit()
                    .padding(.horizontal, 16).frame(width: 220, height: 36).background(.black, in: .capsule)
                    LiveCard(s: s)
                        .background(Tone.card.opacity(0.92), in: .rect(cornerRadius: 22))
                        .id(item.size)
                        .transition(.scale(scale: 0.96).combined(with: .opacity))
                }
                .padding(14).frame(maxWidth: .infinity)
                .background(Color(white: 0.1), in: .rect(cornerRadius: 20))
                .padding(.top, 14)
                .animation(Theme.spring, value: item)
                cap("GRÖSSE AUF DEM SPERRBILDSCHIRM")
                Seg(options: HazeLive.Size.allCases.map { ($0.title, $0) }, value: Binding(get: { item.size }, set: { live.items[i].size = $0 }))
                cap("DYNAMIC ISLAND · LINKS")
                Seg(options: HazeLive.Left.allCases.map { ($0.title, $0) }, value: Binding(get: { item.left }, set: { live.items[i].left = $0 }))
                cap("DYNAMIC ISLAND · RECHTS")
                // Sechs Möglichkeiten passen nicht in eine Zeile: zwei Reihen zu je drei, so breit wie die Seite.
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 3), spacing: 6) {
                    ForEach(HazeLive.Right.allCases, id: \.self) { r in
                        let on = item.right == r
                        Button { withAnimation(Theme.bounce) { live.items[i].right = r } } label: {
                            Text(r.title).font(Theme.mono(11.5)).lineLimit(1).minimumScaleFactor(0.8)
                                .foregroundStyle(on ? Theme.paper : Theme.ink2)
                                .frame(maxWidth: .infinity, minHeight: 32)
                                .background(on ? Theme.ink : Theme.sink, in: .capsule)
                                .contentShape(.capsule)
                        }
                        .buttonStyle(Press(feel: .none))
                        .accessibilityAddTraits(on ? .isSelected : [])
                    }
                }
                .sensoryFeedback(.selection, trigger: item.right)
                VStack(spacing: 0) {
                    HStack {
                        Text("Anzeigen").font(.system(size: 15))
                        Spacer()
                        Toggle("Anzeigen", isOn: Binding(get: { item.on }, set: { live.items[i].on = $0 })).labelsHidden()
                    }
                    .padding(.vertical, 9)
                    Divider()
                    HStack {
                        Text("Erscheint").font(.system(size: 15))
                        Spacer()
                        Text(mode.when).font(.system(size: 13.5)).foregroundStyle(Theme.ink2)
                    }
                    .padding(.vertical, 11)
                }
                .padding(.horizontal, 15)
                .background(Theme.card, in: .rect(cornerRadius: 15))
                .padding(.top, 16)
                .sensoryFeedback(.selection, trigger: item.on)
                Text("Auf dem iPhone 13 gibt es keine Dynamic Island; dort zeigt sich die Aktivität auf dem Sperrbildschirm und oben links als Wert.")
                    .font(.caption).foregroundStyle(Theme.ink3).padding(.top, 10)
            }
            .padding(.horizontal, 20)
        }
    }

    private func cap(_ s: String) -> some View {
        Text(s).font(Theme.mono(10)).tracking(1.6).foregroundStyle(Theme.ink3).padding(.top, 16).padding(.bottom, 8)
    }

    private func rightText(_ r: HazeLive.Right, _ s: HazeLive.ContentState) -> String {
        switch r {
        case .aenderung: s.delta ?? "–"
        case .pfeil: s.arrow ?? "–"
        case .puls: s.bpm.map { "♥︎ \($0)" } ?? "–"
        case .laufzeit: s.start.map { Duration.seconds(Date.now.timeIntervalSince($0)).formatted(.time(pattern: .hourMinute)) } ?? "–"
        case .keton: s.ketone.map { "◆ \(num($0))" } ?? "–"
        case .basal: s.basalNeed.map { "\($0 > 0 ? "+" : $0 < 0 ? "−" : "±")\(Int(abs($0).rounded())) %" } ?? "–"
        }
    }
}
