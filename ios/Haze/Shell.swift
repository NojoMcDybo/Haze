import SwiftUI

// Rückmeldungen und Blätter wie Nebel: Meldung als Pille unten (1,9 s, wegwischbar), Hinweis als Karte oben,
// Blatt von unten über verschwommenem Hintergrund. Einstellungen öffnen oben rechts.
@MainActor @Observable
final class UI {
    enum Kind: Equatable { case ok, view, sim, low, link }
    struct Toast: Equatable { let id = UUID(); let kind: Kind; let text: String }
    struct Remark: Equatable { let id = UUID(); let who: String; let text: String }
    enum Panel: Hashable { case settings, consent, detail(String), ketone, quick, mealResult, meal(String), learn(Moment)
        var isLearn: Bool { if case .learn = self { true } else { false } }
    }

    var toast: Toast?
    var remark: Remark?
    var panel: Panel?
    // Nach unten gescrollte Seiten: dort weichen Zahnrad und Hell/Dunkel, sonst lägen sie auf dem Inhalt.
    var scrolledDown: Set<Int> = []
    // Mahlzeit wird gerade aufgenommen: Kamera deckt alles, Zahnrad und Leiste weichen.
    var capturing = false
    // Gerade eingetragene Mahlzeit: der Verlauf baut sich mit Einflug der Nährwerte und wachsenden Kurven auf (Runde 6).
    var introMeal: String?
    // Inhalt des Blatts steht ganz oben: erst dann zieht Wischen nach unten das Blatt mit.
    var panelAtTop = true
    // Zurück im Ergebnis: Karte weicht, die Aufnahme öffnet sich wieder (MealRecorder hört darauf).
    var recapture = 0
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

    // Auf mit leichter Feder, zu schneller und ohne Nachschwingen.
    func open(_ p: Panel) { panelAtTop = true; withAnimation(panel == nil ? Theme.sheetIn : Theme.spring) { panel = p } }
    func close() { withAnimation(Theme.sheetOut) { panel = nil } }
    func back() { close(); recapture += 1 }
}

private let pageNames = ["Jetzt", "Auswertung", "Körper"]

struct RootView: View {
    @Environment(Model.self) private var model
    @Environment(UI.self) private var ui
    @Environment(\.colorScheme) private var scheme
    @State private var page: Int? = 0
    @State private var paging = false
    @State private var panelDrag: CGFloat = 0
    @State private var toastDrag: CGSize = .zero
    @State private var remarkDrag: CGFloat = 0

    var body: some View {
        GeometryReader { g in
            let inset = g.safeAreaInsets
            ZStack {
                Theme.paper
                // Hinter einem Blatt rückt die Seite etwas zurück (wie eine Karte darunter), statt teuer weichgezeichnet zu werden.
                let open = ui.panel != nil, full = g.size.height + inset.top + inset.bottom
                let lift = open ? max(0, 1 - panelDrag / max(full * 0.5, 1)) : 0
                ZStack {
                    pager(inset)
                    rail(inset)
                    if (page ?? 0) == 0 && !open { MealRecorder(inset: inset).transition(.opacity) }
                }
                .clipShape(.rect(cornerRadius: open ? 30 : 0))
                .scaleEffect(1 - 0.06 * lift, anchor: .center)
                // Sonst liest VoiceOver die verdeckte Seite hinter dem Blatt mit.
                .accessibilityHidden(open)
                if open {
                    ZStack {
                        Rectangle().fill(.ultraThinMaterial)
                        Color.black.opacity(scheme == .dark ? 0.42 : 0.2)
                    }
                    .opacity(lift)
                    .onTapGesture { ui.close() }
                    .transition(.opacity)
                }
                // Höchstens 86 % des Bildschirms und nie unter die Tastatur.
                if let p = ui.panel { panel(p, height: min(full * 0.86, g.size.height + inset.top - 10)) }
                // Über anderen Blättern läge das Zahnrad auf Uhrzeit und Schrittleiste.
                if !ui.capturing && (ui.panel == nil || ui.panel == .settings) { topbar(inset).transition(.opacity) }
                remark(inset)
                toast(inset)
            }
            .ignoresSafeArea(.container)
        }
        .sensoryFeedback(.selection, trigger: page)
        .sensoryFeedback(trigger: ui.panel == nil) { _, closed in closed ? .impact(flexibility: .soft, intensity: 0.45) : nil }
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
                        .shadow(color: .black.opacity(i == 0 || !paging ? 0 : 0.28), radius: 20, x: -18)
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
        // Schatten nur beim Blättern, sonst liegt er als grauer Streifen am rechten Rand.
        .onScrollPhaseChange { _, p in withAnimation(.easeOut(duration: 0.2)) { paging = p != .idle } }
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
        let first = (page ?? 0) == 0, down = ui.scrolledDown.contains(page ?? 0)
        return HStack(spacing: 8) {
            if !down || ui.panel == .settings {
                Button { ui.panel == .settings ? ui.close() : ui.open(.settings) } label: { CogIcon(on: ui.panel == .settings) }
                    .buttonStyle(Press())
                    .accessibilityLabel("Einstellungen")
                    .transition(.scale(scale: 0.6).combined(with: .opacity))
            }
            if first && ui.panel == nil && !down { ThemeToggle().transition(.scale(scale: 0.6, anchor: .leading).combined(with: .opacity)) }
        }
        .animation(Theme.spring, value: first)
        .animation(Theme.spring, value: down)
        .animation(Theme.spring, value: ui.panel == nil)
        .padding(.top, inset.top + 6)
        .padding(.trailing, 20)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
    }

    // Blatt wie Nebel: am Griff oder, wenn der Inhalt oben steht, überall nach unten wegwischen; 30 % oder schnell
    // schließt, sonst federt es zurück. Der Inhalt kommt kurz nach dem Blatt.
    private func panel(_ p: UI.Panel, height: CGFloat) -> some View {
        // Global gemessen: das Blatt wandert mit, lokal gemessen würde die Strecke springen.
        let settle = { (v: DragGesture.Value) in
            if panelDrag > 0 && (panelDrag > height * 0.3 || v.predictedEndTranslation.height > height * 0.55) {
                ui.close()
                withAnimation(Theme.sheetOut) { panelDrag = 0 }
            } else {
                withAnimation(Theme.bounce) { panelDrag = 0 }
            }
        }
        let drag = DragGesture(minimumDistance: 8, coordinateSpace: .global)
            .onChanged { v in
                guard ui.panelAtTop || panelDrag != 0, abs(v.translation.height) > abs(v.translation.width) || panelDrag != 0 else { return }
                // Nur nach unten; nach oben scrollt der Inhalt.
                panelDrag = max(0, v.translation.height)
            }
            .onEnded(settle)
        // Am Balken immer, egal wo der Inhalt gerade steht.
        let grab = DragGesture(minimumDistance: 0, coordinateSpace: .global)
            .onChanged { v in panelDrag = max(0, v.translation.height) }
            .onEnded { v in abs(v.translation.height) < 4 ? ui.close() : settle(v) }
        return VStack(spacing: 0) {
            Capsule().fill(Theme.ink3.opacity(0.5)).frame(width: panelDrag > 0 ? 46 : 38, height: 4)
                .frame(maxWidth: .infinity).padding(.top, 12).padding(.bottom, 14)
                .contentShape(.rect)
                .highPriorityGesture(grab)
                .accessibilityLabel("Schließen").accessibilityAddTraits(.isButton).accessibilityAction { ui.close() }
                .animation(Theme.spring, value: panelDrag > 0)
            PanelContent(id: p) {
                switch p {
                case .settings: SettingsPanel()
                case .consent: ForecastConsent()
                case .detail(let key): DetailPanel(key: key)
                case .ketone: KetoneEntry()
                case .quick: QuickMenu()
                case .mealResult: MealResult()
                case .meal(let id): MealPanel(id: id)
                case .learn(let m): LearnPanel(moment: m)
                }
            }
            .padding(.bottom, 40)
        }
        .frame(maxWidth: .infinity)
        .background(alignment: .top) {
            UnevenRoundedRectangle(topLeadingRadius: 26, topTrailingRadius: 26).fill(p.isLearn ? Theme.learn : Theme.paper)
                .padding(.bottom, -120)
                .shadow(color: .black.opacity(0.18), radius: 24, y: -4)
        }
        .scrollDisabled(panelDrag > 0)
        .simultaneousGesture(drag)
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

// Inhalt eines Blatts: rückt kurz nach dem Blatt ein Stück hoch und blendet ein; Wechsel (Einstellungen → Zustimmung) gleiten.
struct PanelContent<Content: View>: View {
    let id: UI.Panel
    @ViewBuilder var content: Content
    @State private var shown = false

    var body: some View {
        content
            .opacity(shown ? 1 : 0)
            .offset(y: shown ? 0 : 22)
            .id(id)
            .transition(.opacity.combined(with: .offset(y: 10)))
            .onAppear { withAnimation(.spring(duration: 0.5, bounce: 0).delay(0.07)) { shown = true } }
    }
}

// Haptik je Art des Knopfs: kleine Bedienelemente weich, Hauptknöpfe kräftiger, Abmelden hart, Zeilen ganz leicht.
enum Feel {
    case tap, primary, danger, row, none
    var feedback: SensoryFeedback? {
        switch self {
        case .tap: .impact(flexibility: .soft, intensity: 0.55)
        case .primary: .impact(weight: .medium, intensity: 0.9)
        case .danger: .impact(flexibility: .rigid, intensity: 1)
        case .row: .impact(flexibility: .soft, intensity: 0.35)
        case .none: nil
        }
    }
}

// Knopf drückt sich ein wie in Nebel (scale .93) und gibt beim Drücken seine Haptik.
struct Press: ButtonStyle {
    var feel: Feel = .tap
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.93 : 1)
            .animation(.spring(duration: 0.28, bounce: 0), value: configuration.isPressed)
            .sensoryFeedback(trigger: configuration.isPressed) { _, down in down ? feel.feedback : nil }
    }
}

extension View {
    // Tippfläche rundum größer als das Zeichen, ohne den Aufbau zu verschieben.
    func reach(_ by: CGFloat) -> some View { contentShape(Rectangle().inset(by: -by)) }
}

// Uhrzeit als Pille mit Rad im Fenster. Apples kompakter Zeitwähler wuchs beim Neuaufbau zum Kreis und lag auf dem Titel.
struct TimePill: View {
    @Binding var time: Date
    let latest: Date
    @State private var open = false

    var body: some View {
        let shown = time.formatted(date: .omitted, time: .shortened)
        Button { open = true } label: {
            Text(shown).font(.system(size: 17).monospacedDigit()).foregroundStyle(Theme.ink)
                .padding(.horizontal, 12).frame(height: 36)
                .background(Theme.sink, in: .capsule)
        }
        .buttonStyle(Press())
        .accessibilityLabel("Uhrzeit").accessibilityValue(shown)
        .popover(isPresented: $open) {
            DatePicker("Uhrzeit", selection: $time, in: ...latest, displayedComponents: .hourAndMinute)
                .datePickerStyle(.wheel).labelsHidden()
                .padding(.horizontal, 12)
                .presentationCompactAdaptation(.popover)
        }
    }
}

// Zeile hellt beim Drücken auf.
struct RowPress: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(configuration.isPressed ? Theme.sink : Color.clear)
            .animation(.easeOut(duration: 0.15), value: configuration.isPressed)
            .sensoryFeedback(trigger: configuration.isPressed) { _, down in down ? Feel.row.feedback : nil }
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
        .buttonStyle(Press(feel: .none))
        .sensoryFeedback(.impact(flexibility: .solid, intensity: 0.8), trigger: dark)
        .accessibilityLabel(dark ? "Hell" : "Dunkel")
    }
}

// Segment mit federndem Knopf (Nebel .seg).
// Mit `unit` (Runde 7) steht die Einheit nur im gewählten Feld und rutscht beim Wechsel mit der Markierung hinüber („3 Std“ → „12 Std“).
struct Seg<V: Hashable>: View {
    let options: [(label: String, value: V)]
    @Binding var value: V
    var unit: String?
    @Namespace private var ns

    var body: some View {
        HStack(spacing: 0) {
            ForEach(Array(options.enumerated()), id: \.offset) { _, o in
                let selected = o.value == value
                Button { withAnimation(Theme.bounce) { value = o.value } } label: {
                    HStack(spacing: 4) {
                        Text(o.label)
                        // fixedSize: sonst bricht „3 Std“ beim Umschalten um.
                        if selected, let unit { Text(unit).transition(.opacity.combined(with: .scale(scale: 0.6, anchor: .leading))) }
                    }
                    .font(Theme.mono(11.5)).lineLimit(1).fixedSize()
                        .foregroundStyle(selected ? Theme.paper : Theme.ink2)
                        .padding(.horizontal, 10)
                        .frame(minWidth: 36, minHeight: 30)
                        .background { if selected { Capsule().fill(Theme.ink).matchedGeometryEffect(id: "knob", in: ns) } }
                        .contentShape(.capsule)
                }
                .buttonStyle(Press(feel: .none))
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
        .buttonStyle(Press(feel: .none))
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
    @Environment(UI.self) private var ui
    let page: Int
    let inset: EdgeInsets
    let refresh: (@MainActor () async -> Void)?
    let content: Content

    init(page: Int, inset: EdgeInsets, refresh: (@MainActor () async -> Void)? = nil, @ViewBuilder content: () -> Content) {
        self.page = page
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
        .onScrollGeometryChange(for: Bool.self) { $0.contentOffset.y + $0.contentInsets.top > 36 } action: { _, down in
            if down { ui.scrolledDown.insert(page) } else { ui.scrolledDown.remove(page) }
        }
        Group { if let refresh { scroll.refreshable { await refresh() } } else { scroll } }
            // Gescrolltes blendet unter der Statusleiste aus, statt auf der Uhrzeit zu liegen.
            .overlay(alignment: .top) {
                LinearGradient(stops: [.init(color: Theme.paper, location: 0), .init(color: Theme.paper.opacity(0.94), location: 0.7), .init(color: Theme.paper.opacity(0), location: 1)], startPoint: .top, endPoint: .bottom)
                    .frame(height: inset.top + 8).ignoresSafeArea().allowsHitTesting(false)
            }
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
// Scrollt der Inhalt, bekommt die Ziehgeste am Blatt die Bewegung nicht (die Scrollansicht nimmt sie): dann schließt das Blatt,
// wenn man oben weiter als 70 pt nach unten zieht und loslässt.
struct Fitting<Content: View>: View {
    @Environment(UI.self) private var ui
    @ViewBuilder var content: Content
    @State private var pull: CGFloat = 0
    var body: some View {
        ViewThatFits(in: .vertical) {
            content
            ScrollView { content }.scrollIndicators(.hidden)
                .contentMargins(.bottom, 28, for: .scrollContent)
                // Weich auslaufen, statt den Text mitten in der Zeile abzuschneiden; oben erst, wenn gescrollt ist.
                .mask {
                    VStack(spacing: 0) {
                        LinearGradient(colors: [.black.opacity(pull < -1 ? 0 : 1), .black], startPoint: .top, endPoint: .bottom).frame(height: 18)
                        Color.black
                        LinearGradient(colors: [.black, .black.opacity(0)], startPoint: .top, endPoint: .bottom).frame(height: 26)
                    }
                }
                .onScrollGeometryChange(for: CGFloat.self) { -($0.contentOffset.y + $0.contentInsets.top) } action: { _, p in
                    pull = p
                    ui.panelAtTop = p >= -1
                }
                .onScrollPhaseChange { old, _ in if old == .interacting, pull > 70 { ui.close() } }
                .sensoryFeedback(.impact(flexibility: .soft, intensity: 0.5), trigger: pull > 70) { _, over in over }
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
            "pump": "Pumpe", "link": "Verbindung zur Pumpe", "ciq": "Control-IQ vermutlich", "effort": "Belastung", "recovery": "Erholung", "basal": "Basalbedarf",
            "invite-garmin": "Erholung", "invite-tandem": "Pumpe",
            "a:tir": "Zeit im Bereich", "a:profile": "Tagesprofil", "a:nights": "Nächte", "a:training": "Training",
            "a:movement": "Bewegung im Alltag", "a:sites": "Katheter", "a:longterm": "Wochen und Monate",
            "a:patterns": "Was sich wiederholt", "a:body": "Schlaf und Tag", "a:found": "Auffällig", "a:limits": "Wie belastbar ist das?",
        ][key] ?? ""
    }
}
