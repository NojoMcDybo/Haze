import SwiftUI

// Rückmeldungen und Blätter wie Nebel: Meldung als Pille unten (1,9 s, wegwischbar), Hinweis als Karte oben,
// Blatt von unten über verschwommenem Hintergrund. Einstellungen öffnen oben rechts.
@MainActor @Observable
final class UI {
    enum Kind: Equatable { case ok, view, sim, low, link }
    struct Toast: Equatable { let id = UUID(); let kind: Kind; let text: String }
    struct Remark: Equatable { let id = UUID(); let who: String; let text: String }
    enum Panel: Equatable { case settings, consent, detail(String) }

    var toast: Toast?
    var remark: Remark?
    var panel: Panel?
    @ObservationIgnored private var toastTask: Task<Void, Never>?
    @ObservationIgnored private var remarkTask: Task<Void, Never>?

    func say(_ text: String, _ kind: Kind = .ok) {
        withAnimation(.spring(duration: 0.42, bounce: 0)) { toast = Toast(kind: kind, text: text) }
        toastTask?.cancel()
        toastTask = Task {
            try? await Task.sleep(for: .seconds(1.9))
            if !Task.isCancelled { self.dismissToast() }
        }
    }

    func dismissToast() { withAnimation(.spring(duration: 0.42, bounce: 0)) { toast = nil } }

    func note(_ who: String, _ text: String) {
        withAnimation(.spring(duration: 0.5, bounce: 0)) { remark = Remark(who: who, text: text) }
        remarkTask?.cancel()
        remarkTask = Task {
            try? await Task.sleep(for: .seconds(5.2))
            if !Task.isCancelled { self.dismissRemark() }
        }
    }

    func dismissRemark() { withAnimation(.spring(duration: 0.5, bounce: 0)) { remark = nil } }

    func open(_ p: Panel) { withAnimation(Theme.sheet) { panel = p } }
    func close() { withAnimation(Theme.sheet) { panel = nil } }
}

private let pageNames = ["Jetzt", "Auswertung", "Körper"]

struct RootView: View {
    @Environment(Model.self) private var model
    @Environment(UI.self) private var ui
    @Environment(\.colorScheme) private var scheme
    @State private var page: Int? = 0
    @State private var panelDrag: CGFloat = 0
    @State private var toastDrag: CGSize = .zero
    @State private var remarkDrag: CGFloat = 0

    var body: some View {
        GeometryReader { g in
            let inset = g.safeAreaInsets
            ZStack {
                Theme.paper
                pager(inset)
                    .blur(radius: ui.panel == nil ? 0 : 9)
                rail(inset)
                if ui.panel != nil {
                    Color.black.opacity(scheme == .dark ? 0.52 : 0.3)
                        .onTapGesture { ui.close() }
                        .transition(.opacity)
                }
                // Höchstens 86 % des Bildschirms und nie unter die Tastatur.
                if let p = ui.panel { panel(p, height: min((g.size.height + inset.top + inset.bottom) * 0.86, g.size.height + inset.top - 10)) }
                topbar(inset)
                remark(inset)
                toast(inset)
            }
            .ignoresSafeArea(.container)
        }
        .sensoryFeedback(.selection, trigger: page)
        .sensoryFeedback(trigger: ui.toast?.id) { _, new in
            guard new != nil, let kind = ui.toast?.kind else { return nil }
            switch kind {
            case .low: return .error
            case .link: return .success
            case .view: return .selection
            default: return .impact(weight: .light)
            }
        }
        .onChange(of: model.current?.time) { old, _ in
            guard old != nil, let c = model.current, c.value < 70 else { return }
            ui.say("Tief · \(c.value.whole) mg/dL", .low)
        }
        .onChange(of: model.error) { _, e in if let e { ui.note("Haze", e) } }
        .onChange(of: model.shareError) { _, e in if let e { ui.note("Dexcom Share", e) } }
        .onChange(of: model.tandemError) { _, e in if let e { ui.note("Tandem", e) } }
        .onChange(of: model.garminError) { _, e in if let e { ui.note("Garmin", e) } }
    }

    // Gestapelte Seiten wie Nebel: die neue Seite kommt von rechts mit runder Kante und Schatten,
    // die darunter bleibt liegen, verschwimmt (9 pt) und dunkelt ab.
    private func pager(_ inset: EdgeInsets) -> some View {
        ScrollView(.horizontal) {
            HStack(spacing: 0) {
                ForEach(0..<3, id: \.self) { i in
                    pageContent(i, inset)
                        .containerRelativeFrame(.horizontal)
                        .background(Theme.paper)
                        .clipShape(.rect(cornerRadius: i == 0 ? 0 : 26))
                        .shadow(color: .black.opacity(i == 0 ? 0 : 0.28), radius: 20, x: -18)
                        .visualEffect { content, proxy in
                            let x = proxy.frame(in: .scrollView).minX, w = max(proxy.size.width, 1)
                            let f = x < 0 ? min(1, -x / w) : 0
                            return content.offset(x: x < 0 ? -x : 0).blur(radius: 9 * f).brightness(-0.22 * f)
                        }
                        .id(i)
                }
            }
            .scrollTargetLayout()
        }
        .scrollTargetBehavior(.paging)
        .scrollIndicators(.hidden)
        .scrollPosition(id: $page)
    }

    @ViewBuilder private func pageContent(_ i: Int, _ inset: EdgeInsets) -> some View {
        switch i {
        case 0: NowPage(inset: inset)
        case 1: AnalysisPage(inset: inset)
        default: BodyPage(inset: inset)
        }
    }

    private func rail(_ inset: EdgeInsets) -> some View {
        let current = page ?? 0
        return HStack(spacing: 0) {
            ForEach(0..<3, id: \.self) { i in
                Button { withAnimation(Theme.spring) { page = i } } label: {
                    Capsule().fill(current == i ? Theme.ink : Theme.ink3)
                        .frame(width: current == i ? 22 : 5, height: 5)
                        .padding(.vertical, 14).padding(.horizontal, 5)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(pageNames[i])
                .accessibilityAddTraits(current == i ? .isSelected : [])
            }
        }
        .animation(Theme.spring, value: current)
        .frame(maxWidth: .infinity)
        .padding(.top, 10)
        .padding(.bottom, max(inset.bottom, 14))
        .background(LinearGradient(stops: [.init(color: Theme.paper.opacity(0), location: 0), .init(color: Theme.paper, location: 0.54)], startPoint: .top, endPoint: .bottom).allowsHitTesting(false))
        .frame(maxHeight: .infinity, alignment: .bottom)
    }

    private func topbar(_ inset: EdgeInsets) -> some View {
        let first = (page ?? 0) == 0
        return HStack(spacing: 8) {
            Button { ui.panel == .settings ? ui.close() : ui.open(.settings) } label: { CogIcon(on: ui.panel == .settings) }
                .buttonStyle(Press())
                .accessibilityLabel("Einstellungen")
            if first && ui.panel == nil { ThemeToggle().transition(.scale(scale: 0.6, anchor: .leading).combined(with: .opacity)) }
        }
        .animation(Theme.spring, value: first)
        .animation(Theme.spring, value: ui.panel == nil)
        .padding(.top, inset.top + 6)
        .padding(.trailing, 20)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
    }

    private func panel(_ p: UI.Panel, height: CGFloat) -> some View {
        VStack(spacing: 0) {
            Capsule().fill(Theme.ink3.opacity(0.5)).frame(width: 38, height: 4)
                .frame(maxWidth: .infinity).padding(.top, 12).padding(.bottom, 14)
                .contentShape(.rect)
                .gesture(DragGesture()
                    .onChanged { panelDrag = max(0, $0.translation.height) }
                    .onEnded { v in
                        if v.translation.height > 110 || v.predictedEndTranslation.height > 320 { ui.close() }
                        withAnimation(Theme.sheet) { panelDrag = 0 }
                    })
            Group {
                switch p {
                case .settings: SettingsPanel()
                case .consent: ForecastConsent()
                case .detail(let key): DetailPanel(key: key)
                }
            }
            .padding(.bottom, 40)
        }
        .frame(maxWidth: .infinity)
        .background(Theme.paper, in: UnevenRoundedRectangle(topLeadingRadius: 26, topTrailingRadius: 26))
        .offset(y: panelDrag)
        .frame(height: height, alignment: .bottom)
        .frame(maxHeight: .infinity, alignment: .bottom)
        .transition(.move(edge: .bottom))
    }

    @ViewBuilder private func toast(_ inset: EdgeInsets) -> some View {
        if let t = ui.toast {
            HStack(spacing: 9) {
                Image(systemName: Self.icon(t.kind)).font(.system(size: 13, weight: .semibold))
                Text(t.text).font(Theme.mono(12.5)).lineLimit(1)
            }
            .padding(.horizontal, 17).padding(.vertical, 11)
            .foregroundStyle(t.kind == .low ? Color.white : Theme.paper)
            .background(t.kind == .low ? Theme.low : Theme.ink, in: .capsule)
            .shadow(color: .black.opacity(0.28), radius: 13, y: 8)
            .offset(toastDrag)
            .gesture(DragGesture()
                .onChanged { toastDrag = CGSize(width: $0.translation.width, height: max(0, $0.translation.height)) }
                .onEnded { v in
                    if abs(v.translation.width) > 60 || v.translation.height > 30 { ui.dismissToast() }
                    withAnimation(Theme.spring) { toastDrag = .zero }
                })
            .accessibilityAddTraits(.updatesFrequently)
            .id(t.id)
            .transition(.scale(scale: 0.9).combined(with: .offset(y: 16)).combined(with: .opacity))
            .padding(.bottom, max(inset.bottom, 14) + 44)
            .frame(maxHeight: .infinity, alignment: .bottom)
        }
    }

    @ViewBuilder private func remark(_ inset: EdgeInsets) -> some View {
        if let r = ui.remark {
            VStack(alignment: .leading, spacing: 3) {
                Text(r.who.uppercased()).font(Theme.mono(9.5)).tracking(1.2).foregroundStyle(Theme.ink3)
                Text(r.text).font(.system(size: 15)).foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 16).padding(.vertical, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.card, in: .rect(cornerRadius: 18))
            .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(Theme.hair, lineWidth: 1.5))
            .shadow(color: .black.opacity(0.25), radius: 15, y: 10)
            .offset(y: min(0, remarkDrag))
            .gesture(DragGesture()
                .onChanged { remarkDrag = $0.translation.height }
                .onEnded { v in
                    if v.translation.height < -30 { ui.dismissRemark() }
                    withAnimation(Theme.spring) { remarkDrag = 0 }
                })
            .onTapGesture { ui.dismissRemark() }
            .id(r.id)
            .transition(.offset(y: -12).combined(with: .opacity))
            .padding(.horizontal, 16)
            .padding(.top, inset.top + 50)
            .frame(maxHeight: .infinity, alignment: .top)
        }
    }

    private static func icon(_ k: UI.Kind) -> String {
        switch k {
        case .ok: "checkmark"
        case .view: "square.grid.2x2"
        case .sim: "wand.and.stars"
        case .low: "arrow.down"
        case .link: "link"
        }
    }
}

// Knopf drückt sich ein wie in Nebel (scale .93).
struct Press: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.93 : 1)
            .animation(.spring(duration: 0.28, bounce: 0), value: configuration.isPressed)
    }
}

// Zeile hellt beim Drücken auf.
struct RowPress: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(configuration.isPressed ? Theme.sink : Color.clear)
            .animation(.easeOut(duration: 0.15), value: configuration.isPressed)
    }
}

// Nebels Einstellungs-Symbol: drei Regler, deren Knöpfe beim Öffnen federnd zur Seite rutschen.
struct CogIcon: View {
    let on: Bool

    var body: some View {
        ZStack {
            ForEach(0..<3, id: \.self) { i in
                Capsule().fill(Theme.ink).frame(width: 14, height: 1.8).offset(y: [-4.5, 0, 4.5][i])
            }
            ForEach(0..<3, id: \.self) { i in
                Circle().fill(Theme.card)
                    .overlay(Circle().stroke(Theme.ink, lineWidth: 1.8))
                    .frame(width: 4, height: 4)
                    .offset(x: on ? [3, -3, 2][i] : [-3, 3, -1.5][i], y: [-4.5, 0, 4.5][i])
                    .animation(Theme.bounce.delay(Double(i) * 0.04), value: on)
            }
        }
        .frame(width: 36, height: 36)
        .background(Theme.card, in: .circle)
        .overlay(Circle().strokeBorder(Theme.hair, lineWidth: 1.5))
        .shadow(color: .black.opacity(0.13), radius: 8, y: 4)
    }
}

// Hell/Dunkel wie Nebel: Knopf gleitet unter Sonne oder Mond.
struct ThemeToggle: View {
    @Environment(\.colorScheme) private var scheme
    @AppStorage("theme") private var theme = ""

    var body: some View {
        let dark = scheme == .dark
        Button { theme = dark ? "light" : "dark" } label: {
            ZStack(alignment: dark ? .trailing : .leading) {
                Capsule().fill(Theme.card)
                Circle().fill(Theme.ink).frame(width: 30, height: 30).padding(3).shadow(color: .black.opacity(0.28), radius: 3, y: 2)
                HStack(spacing: 0) {
                    Image(systemName: "sun.max").foregroundStyle(dark ? Theme.ink : Theme.paper).frame(maxWidth: .infinity)
                    Image(systemName: "moon").foregroundStyle(dark ? Theme.paper : Theme.ink).frame(maxWidth: .infinity)
                }
                .font(.system(size: 15, weight: .semibold))
            }
            .frame(width: 70, height: 36)
            .overlay(Capsule().strokeBorder(Theme.hair, lineWidth: 1.5))
            .shadow(color: .black.opacity(0.13), radius: 8, y: 4)
            .animation(Theme.bounce, value: dark)
        }
        .buttonStyle(Press())
        .accessibilityLabel(dark ? "Hell" : "Dunkel")
    }
}

// Segment mit federndem Knopf (Nebel .seg).
struct Seg<V: Hashable>: View {
    let options: [(label: String, value: V)]
    @Binding var value: V
    @Namespace private var ns

    var body: some View {
        HStack(spacing: 0) {
            ForEach(Array(options.enumerated()), id: \.offset) { _, o in
                let selected = o.value == value
                Button { withAnimation(Theme.bounce) { value = o.value } } label: {
                    Text(o.label).font(Theme.mono(11.5))
                        .foregroundStyle(selected ? Theme.paper : Theme.ink2)
                        .padding(.horizontal, 10)
                        .frame(minWidth: 36, minHeight: 30)
                        .background { if selected { Capsule().fill(Theme.ink).matchedGeometryEffect(id: "knob", in: ns) } }
                        .contentShape(.capsule)
                }
                .buttonStyle(Press())
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .padding(3)
        .background(Theme.sink, in: .capsule)
        .sensoryFeedback(.selection, trigger: value)
    }
}

// Zeilen (kompakt) oder Kacheln (schneller Überblick), je Seite gespeichert.
struct ViewSwitch: View {
    @Environment(UI.self) private var ui
    @Binding var value: String

    var body: some View {
        HStack(spacing: 0) {
            button("rows", "line.3.horizontal", "Zeilen")
            button("tiles", "square.grid.2x2.fill", "Kacheln")
        }
        .padding(3)
        .background(alignment: .leading) {
            Capsule().fill(Theme.ink).frame(width: 34, height: 26).padding(3)
                .offset(x: value == "tiles" ? 34 : 0)
                .animation(Theme.bounce, value: value)
        }
        .background(Theme.sink, in: .capsule)
    }

    private func button(_ v: String, _ icon: String, _ label: String) -> some View {
        Button {
            guard value != v else { return }
            withAnimation(.spring(duration: 0.42, bounce: 0)) { value = v }
            ui.say("Ansicht: \(label)", .view)
        } label: {
            Image(systemName: icon).font(.system(size: 13, weight: .semibold))
                .foregroundStyle(value == v ? Theme.paper : Theme.ink2)
                .frame(width: 34, height: 26)
                .contentShape(.capsule)
        }
        .buttonStyle(Press())
        .accessibilityLabel(label)
        .accessibilityAddTraits(value == v ? .isSelected : [])
    }
}

struct Head<Trailing: View>: View {
    let label: String
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack {
            Text(label.uppercased()).font(Theme.mono(10)).tracking(1.6).foregroundStyle(Theme.ink3)
            Spacer()
            trailing
        }
        .padding(.horizontal, 2)
        .padding(.top, 20)
        .padding(.bottom, 9)
    }
}

// Ein Wert als Zeile oder Kachel; antippen öffnet die Einzelheiten.
struct Fact: Identifiable {
    let id: String
    var detail: String
    let icon: String
    let title: String
    let sub: String
    let value: String
    var tileLabel: String? = nil
    var tileValue: String? = nil
    var tileSub: String? = nil
    var tint: Color? = nil
    var invite = false
}

struct Facts: View {
    let items: [Fact]
    let tiles: Bool
    let open: (String) -> Void

    var body: some View {
        let plain = items.filter { !$0.invite }, invites = items.filter(\.invite)
        Group {
            if tiles {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                    ForEach(items) { tile($0) }
                }
            } else {
                VStack(spacing: 8) {
                    if !plain.isEmpty {
                        VStack(spacing: 0) {
                            ForEach(Array(plain.enumerated()), id: \.element.id) { i, f in
                                if i > 0 { Rectangle().fill(Theme.hair).frame(height: 1) }
                                row(f)
                            }
                        }
                        .background(Theme.card)
                        .clipShape(.rect(cornerRadius: 18))
                    }
                    ForEach(invites) { f in
                        row(f).clipShape(.rect(cornerRadius: 18)).overlay(dashed(18))
                    }
                }
            }
        }
        .transition(.offset(y: 8).combined(with: .opacity))
        .id(tiles)
    }

    private func dashed(_ r: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: r).strokeBorder(Theme.hair, style: StrokeStyle(lineWidth: 1.5, dash: [6, 5]))
    }

    private func row(_ f: Fact) -> some View {
        Button { open(f.detail) } label: {
            HStack(spacing: 11) {
                Image(systemName: f.icon).font(.system(size: 15, weight: .semibold)).foregroundStyle(f.invite ? Theme.ink3 : Theme.ink).frame(width: 22)
                VStack(alignment: .leading, spacing: 1) {
                    Text(f.title).font(.system(size: 14.5, weight: .semibold)).foregroundStyle(Theme.ink)
                    Text(f.sub).font(.system(size: 12)).foregroundStyle(Theme.ink3).lineLimit(1)
                }
                Spacer(minLength: 8)
                Text(f.value).font(Theme.mono(13.5)).foregroundStyle(f.tint ?? Theme.ink).lineLimit(1)
                Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.ink3)
            }
            .padding(.horizontal, 15).padding(.vertical, 12)
            .contentShape(.rect)
        }
        .buttonStyle(RowPress())
    }

    private func tile(_ f: Fact) -> some View {
        Button { open(f.detail) } label: {
            VStack(alignment: .leading, spacing: 0) {
                Text((f.tileLabel ?? f.title).uppercased()).font(Theme.mono(9.5)).tracking(1.1).foregroundStyle(Theme.ink3).lineLimit(1)
                Spacer(minLength: 8)
                HStack(alignment: .bottom) {
                    Text(f.tileValue ?? f.value).font(.system(size: 24, weight: .heavy)).kerning(-1).monospacedDigit()
                        .foregroundStyle(f.tint ?? (f.invite ? Theme.ink3 : Theme.ink)).lineLimit(1).minimumScaleFactor(0.6)
                    Spacer(minLength: 4)
                    Image(systemName: f.icon).font(.system(size: 15, weight: .semibold)).foregroundStyle(f.invite ? Theme.ink3 : Theme.ink)
                }
                Text(f.tileSub ?? f.sub).font(.system(size: 11.5)).foregroundStyle(Theme.ink2).lineLimit(1).padding(.top, 3)
            }
            .padding(12)
            .frame(maxWidth: .infinity, minHeight: 96, alignment: .leading)
            .background(f.invite ? Color.clear : Theme.card, in: .rect(cornerRadius: 16))
            .overlay { if f.invite { dashed(16) } }
            .contentShape(.rect)
        }
        .buttonStyle(Press())
    }
}

// Eine Seite des Pagers: senkrecht scrollend, Ränder aus dem sicheren Bereich, Platz für die Punkte unten.
struct PageScroll<Content: View>: View {
    let inset: EdgeInsets
    let refresh: (@MainActor () async -> Void)?
    let content: Content

    init(inset: EdgeInsets, refresh: (@MainActor () async -> Void)? = nil, @ViewBuilder content: () -> Content) {
        self.inset = inset
        self.refresh = refresh
        self.content = content()
    }

    var body: some View {
        let scroll = ScrollView {
            VStack(alignment: .leading, spacing: 0) { content }
                .padding(.horizontal, 20)
        }
        .contentMargins(.top, inset.top + 4, for: .scrollContent)
        .contentMargins(.bottom, max(inset.bottom, 14) + 64, for: .scrollContent)
        .scrollIndicators(.hidden)
        .ignoresSafeArea()
        if let refresh { scroll.refreshable { await refresh() } } else { scroll }
    }
}

// Wortmarke oder Seitentitel links oben, Platz rechts für Zahnrad und Hell/Dunkel.
struct PageTitle: View {
    let text: String
    var body: some View {
        Text(text).font(.system(size: 19, weight: .heavy)).kerning(-0.7).foregroundStyle(Theme.ink)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .padding(.top, 6)
            .accessibilityAddTraits(.isHeader)
    }
}

// Satz oben auf Auswertung und Körper: fett das Wichtigste, leiser der Rest.
struct Say: View {
    let bold: String
    let rest: String
    var body: some View {
        (Text(bold).foregroundStyle(Theme.ink) + Text(rest.isEmpty ? "" : " " + rest).foregroundStyle(Theme.ink2).fontWeight(.medium))
            .font(.system(size: 19, weight: .bold))
            .lineSpacing(2)
            .padding(.horizontal, 2).padding(.top, 6).padding(.bottom, 10)
    }
}

// Inhalt eines Blatts: passt er, ohne Scrollen; sonst scrollbar.
struct Fitting<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        ViewThatFits(in: .vertical) {
            content
            ScrollView { content }.scrollIndicators(.hidden)
        }
    }
}

struct DetailPanel: View {
    let key: String

    var body: some View {
        Fitting {
            VStack(alignment: .leading, spacing: 12) {
                Text(DetailPanel.title(key)).font(.system(size: 22, weight: .heavy)).kerning(-0.6)
                if key.hasPrefix("a:") { AnalysisDetail(key: String(key.dropFirst(2))) } else { NowDetail(key: key) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 20)
        }
    }

    static func title(_ key: String) -> String {
        [
            "pump": "Pumpe", "ciq": "Control-IQ vermutlich", "effort": "Belastung", "recovery": "Erholung", "basal": "Basalbedarf",
            "invite-garmin": "Erholung", "invite-tandem": "Pumpe",
            "a:tir": "Zeit im Bereich", "a:profile": "Tagesprofil", "a:nights": "Nächte", "a:training": "Training",
            "a:movement": "Bewegung im Alltag", "a:sites": "Katheter", "a:longterm": "Wochen und Monate",
            "a:patterns": "Was sich wiederholt", "a:body": "Schlaf und Tag", "a:found": "Auffällig", "a:limits": "Wie belastbar ist das?",
        ][key] ?? ""
    }
}
