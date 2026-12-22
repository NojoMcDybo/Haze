import SwiftUI
import UIKit

// Verlauf auf „Jetzt“ (Runde 7, docs/design/feinschliff-vorschau.html, „Verlauf wischen + Schlaf, Bolus“).
// Wischen verschiebt den Verlauf bis 48 h zurück; langsam losgelassen gleitet er aus und rastet nahe „jetzt“ mit Haptik ein,
// ein schneller Schwung Richtung jetzt fliegt ganz zurück (kein eigener Knopf dafür). Tippen zeigt einen Wert, Halten (0,18 s)
// fährt durch die Werte. Schlaf liegt als Profil über die ganze Höhe im Graphen, Training als grüner Schleier; Essen und Bolus
// stehen in einer Spur darunter, mit feiner Linie durch den Graphen; Antippen zeigt Name, Menge und Uhrzeit.

struct Timeline: Decodable {
    struct Night: Decodable { let start: Double, end: Double, asleep: Int, stages: [Stage] }
    struct Stage: Decodable { let start: Double, end: Double, stage: String }
    struct Bolus: Decodable, Hashable { let time: Double, insulin: Double, auto: Bool }
    struct Meal: Decodable, Hashable { let id: String, time: Double, name: String, kh: Double? }
    struct Workout: Decodable { let start: Double, end: Double, type: String? }
    let glucose: [[Double]]
    let nights: [Night]
    let boluses: [Bolus]
    let meals: [Meal]
    let workouts: [Workout]

    func decodePoints() -> [Model.Point] { glucose.compactMap { $0.count == 2 ? Model.Point(date: Date(timeIntervalSince1970: $0[0] / 1000), value: $0[1]) : nil } }
    var hasEvents: Bool { !boluses.isEmpty || !meals.isEmpty }
}

extension Engine {
    func timeline(_ logged: [[String: Any]], now: Date = .now) async throws -> Timeline? {
        let data = try await run { try self.call("timeline", ["logged": logged, "now": now.timeIntervalSince1970 * 1000, "hours": 48]) }
        if data == Data("null".utf8) { return nil }
        return try JSONDecoder().decode(Timeline.self, from: data)
    }
}

// Angetippte Mahlzeit oder angetippter Bolus in der Spur.
enum ChartEvent: Hashable {
    case meal(Timeline.Meal), bolus(Timeline.Bolus)
    var time: Double { switch self { case .meal(let m): m.time; case .bolus(let b): b.time } }
    var label: String {
        switch self {
        // Runde 8: immer Uhrzeit · was · Menge.
        case .meal(let m): [m.time.clock, m.name, m.kh.map { "\($0.whole) g KH" }].compactMap { $0 }.joined(separator: " · ")
        case .bolus(let b): "\(b.time.clock) · \(b.auto ? "Automatische Korrektur" : "Bolus") · \(b.insulin.unitsShort) E"
        }
    }
}

extension Double {
    // Einheiten ohne „,0“: 5 E, 6,4 E, 0,25 E.
    var unitsShort: String { formatted(.number.precision(.fractionLength(0...2))) }
}

// Alle Berührungen des Graphen in einer UIKit-Ebene (Runde 8; vorher wischte nichts, weil SwiftUI-Tippen und -Halten mit der
// Wischgeste verschachtelt waren). Tippen wählt, Halten (0,18 s) fährt durch die Werte, Wischen beginnt nur waagerecht.
// Die Scroll-Ansichten darum (Seiten, senkrechtes Scrollen) warten, bis Wischen und Halten entschieden sind: senkrecht scrollt die
// Seite wie gewohnt, waagerecht im Graphen wechselt nicht die Seite.
struct ChartTouch: UIViewRepresentable {
    let tap: (CGPoint) -> Void
    let scrub: (CGPoint?) -> Void
    let pan: (CGFloat) -> Void
    let release: (CGFloat) -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> UIView {
        let v = UIView()
        v.backgroundColor = .clear
        v.isAccessibilityElement = false
        v.accessibilityElementsHidden = true
        let c = context.coordinator
        c.parent = self
        let tap = UITapGestureRecognizer(target: c, action: #selector(Coordinator.tapped(_:)))
        let hold = UILongPressGestureRecognizer(target: c, action: #selector(Coordinator.held(_:)))
        hold.minimumPressDuration = 0.18
        hold.allowableMovement = 10
        let pan = UIPanGestureRecognizer(target: c, action: #selector(Coordinator.panned(_:)))
        pan.maximumNumberOfTouches = 1
        c.hold = hold
        c.pan = pan
        for g in [tap, hold, pan] as [UIGestureRecognizer] {
            g.delegate = c
            v.addGestureRecognizer(g)
        }
        return v
    }

    func updateUIView(_ v: UIView, context: Context) { context.coordinator.parent = self }

    @MainActor final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var parent: ChartTouch?
        weak var hold: UILongPressGestureRecognizer?
        weak var pan: UIPanGestureRecognizer?

        @objc func tapped(_ g: UITapGestureRecognizer) { parent?.tap(g.location(in: g.view)) }

        @objc func held(_ g: UILongPressGestureRecognizer) {
            switch g.state {
            case .began, .changed: parent?.scrub(g.location(in: g.view))
            default: parent?.scrub(nil)
            }
        }

        @objc func panned(_ g: UIPanGestureRecognizer) {
            switch g.state {
            case .began, .changed: parent?.pan(g.translation(in: g.view).x)
            case .ended: parent?.release(g.velocity(in: g.view).x)
            case .cancelled, .failed: parent?.release(0)
            default: break
            }
        }

        func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
            guard g === pan, let p = g as? UIPanGestureRecognizer else { return true }
            if let h = hold, h.state == .began || h.state == .changed { return false }
            // Richtung aus Geschwindigkeit und Weg zusammen: auch ganz langsames waagerechtes Ziehen beginnt.
            let v = p.velocity(in: p.view), d = p.translation(in: p.view)
            return abs(v.x) + abs(d.x) * 8 > (abs(v.y) + abs(d.y) * 8) * 1.15
        }

        // Scroll-Ansichten warten auf Wischen und Halten (Tippen hält nichts auf).
        func gestureRecognizer(_ g: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
            (g === pan || g === hold) && other.view is UIScrollView
        }
    }
}

// Verlauf wie Nebel: Messpunkte statt Linie, logarithmische Achse 40–400, Zielband, 70 / 180 / 250 rechts,
// Dunst rechts vom letzten Wert (mit Prognose, wenn eingeschaltet). Zeitraum, Vorschau und Verschiebung gleiten mit der Feder.
struct GlucoseChart: View, Animatable {
    var hours: Double
    var ahead: Double
    // Sekunden vor „jetzt“, um die der Verlauf verschoben ist (0 = jetzt; kurz negativ beim Gummiband).
    var back: Double
    @Binding var setBack: Double
    let points: [Model.Point]
    let forecast: [Forecast.Point]
    let timeline: Timeline?
    let now: Date
    // Angetippter Messwert: antippen wählt (nochmals antippen löst), halten und ziehen fährt durch die Werte.
    @Binding var pick: Model.Point?
    @Binding var event: ChartEvent?
    // Gehaltene Stelle liegt in einer erkannten Situation: ihr Abschnitt wird hell.
    var moment: Moment?
    // Situationen stehen als kleines Zeichen am Hoch oder Tief; antippen öffnet die Karte mit der möglichen Erklärung.
    var moments: [Moment] = []
    // Höhe des Verlaufs ohne Mahlzeitenzeile; auf iPhones mit Home-Taste flacher.
    var graph: CGFloat = 206
    var open: (Moment) -> Void = { _ in }
    @State private var width: CGFloat = 0
    @State private var panFrom: Double?
    @State private var snapped = 0
    static let padL: CGFloat = 8, padR: CGFloat = 30, lane: CGFloat = 38
    static let history: Double = 48 * 3600
    // Essen oder Bolus näher als das stehen als ein Zeichen mit Anzahl und Summe (Runde 8, vorher überlagerten sie sich).
    static let merge: CGFloat = 22

    var animatableData: AnimatablePair<Double, AnimatablePair<Double, Double>> {
        get { AnimatablePair(hours, AnimatablePair(ahead, back)) }
        set { hours = newValue.first; ahead = newValue.second.first; back = newValue.second.second }
    }

    private var laneOn: Bool { timeline?.hasEvents == true }
    private var span: Double { hours * 3600 + ahead * 60 }
    private var t1: Double { now.timeIntervalSince1970 + ahead * 60 - back }
    private var t0: Double { t1 - span }
    private var maxBack: Double { max(0, Self.history - hours * 3600) }

    var body: some View {
        Canvas { ctx, size in draw(ctx, size) } symbols: {
            FolioIcon(icon: .fork, size: 12, color: Theme.ink).tag("fork")
            FolioIcon(icon: .drop, size: 10, color: Theme.range).tag("drop")
            FolioIcon(icon: .drop, size: 7, color: Theme.ink3).tag("auto")
            FolioIcon(icon: .moon, size: 11, color: Self.sleepInk).tag("moon")
            FolioIcon(icon: .run, size: 11, color: MealInk.green).tag("run")
        }
        .frame(height: graph + (laneOn ? Self.lane : 0))
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .overlay {
            ChartTouch(tap: tap, scrub: { p in
                if let p { event = nil; pick = nearest(p.x) }
            }, pan: pan, release: release)
            .accessibilityHidden(true)
        }
        .sensoryFeedback(.impact(weight: .medium, intensity: 0.8), trigger: snapped)
        .accessibilityElement()
        .accessibilityLabel(back < 60 ? "Verlauf der letzten \(Int(hours.rounded())) Stunden" : "Verlauf bis \(Date(timeIntervalSince1970: t1).formatted(date: .omitted, time: .shortened))")
        .accessibilityAdjustableAction { dir in
            switch dir {
            case .decrement: withAnimation(.smooth) { setBack = min(maxBack, back + hours * 1800) }
            case .increment: withAnimation(.smooth) { setBack = max(0, back - hours * 1800) }
            @unknown default: break
            }
        }
    }

    static let sleepInk = Color(red: 0.663, green: 0.612, blue: 1) // #a99cff

    // MARK: Gesten

    private var perPoint: Double { span / Double(max(1, width - Self.padL - Self.padR)) }

    private func pan(_ dx: CGFloat) {
        if panFrom == nil { panFrom = back; pick = nil; event = nil }
        var b = (panFrom ?? 0) + Double(dx) * perPoint
        // Über „jetzt“ hinaus: Gummiband.
        if b < 0 { b = -min(span * 0.08, -b * 0.35) }
        b = min(b, maxBack)
        var t = Transaction(); t.disablesAnimations = true
        withTransaction(t) { setBack = b }
    }

    // Loslassen: schneller Schwung Richtung jetzt fliegt ganz zurück; sonst Ausgleiten mit Reibung, nahe jetzt einrasten.
    private func release(_ vx: CGFloat) {
        panFrom = nil
        if back <= 0 { withAnimation(.spring(duration: 0.32, bounce: 0)) { setBack = 0 }; return }
        if vx < -1300 { toNow(from: back); return }
        let v = -Double(vx) * perPoint             // Sekunden Verlauf je Sekunde, + = Richtung jetzt
        let target = min(maxBack, back - v / 6)    // Reibung: Geschwindigkeit fällt mit e^(−6 t)
        if target <= span * 0.12 { toNow(from: back); return }
        guard abs(target - back) > 1 else { return }
        withAnimation(.timingCurve(0.2, 0.75, 0.3, 1, duration: 0.7)) { setBack = target }
    }

    private func toNow(from b: Double) {
        let d = min(0.52, 0.26 + b / span * 0.12)
        withAnimation(.timingCurve(0.25, 0.8, 0.3, 1, duration: d)) { setBack = 0 } completion: { snapped += 1 }
    }

    // Runde 8: Ist eine Blase offen, schließt Tippen daneben sie nur (wählt nichts Neues); ein anderes Zeichen wechselt direkt.
    private func tap(_ loc: CGPoint) {
        if let m = signs().map({ ($0.0, hypot($0.1.x - loc.x, $0.1.y - loc.y)) }).filter({ $0.1 < 24 }).min(by: { $0.1 < $1.1 })?.0 {
            pick = nil
            event = nil
            open(m)
            return
        }
        if laneOn, loc.y > graph - 2, let e = nearestEvent(loc) {
            pick = nil
            event = event.map(cluster)?.contains(e) == true ? nil : e
            return
        }
        if event != nil || pick != nil {
            event = nil
            pick = nil
            return
        }
        guard !laneOn || loc.y <= graph - 2 else { return }
        pick = nearest(loc.x)
    }

    private func x(_ t: Double, _ w: CGFloat) -> CGFloat { Self.padL + CGFloat((t - t0) / (t1 - t0)) * w }

    private func nearest(_ px: CGFloat) -> Model.Point? {
        let w = width - Self.padL - Self.padR
        guard w > 0 else { return nil }
        let t = t0 + Double((px - Self.padL) / w) * (t1 - t0), a = t0, b = t1
        return points.filter { $0.date.timeIntervalSince1970 >= a && $0.date.timeIntervalSince1970 <= b }
            .min { abs($0.date.timeIntervalSince1970 - t) < abs($1.date.timeIntervalSince1970 - t) }
    }

    // Alles bis 12 min um ein angetipptes Ereignis (meist Essen und der Bolus dazu): steht gemeinsam in der Blase,
    // man muss also nicht genau das eine Zeichen treffen.
    private func cluster(_ e: ChartEvent) -> [ChartEvent] {
        guard let tl = timeline else { return [e] }
        // Bis 12 min oder bis 24 pt daneben (so weit fasst die Spur Zeichen zusammen).
        let w = width - Self.padL - Self.padR, ex = x(e.time / 1000, w)
        let near = { (t: Double) in abs(t - e.time) <= 720_000 || abs(self.x(t / 1000, w) - ex) < Self.merge + 2 }
        let all = tl.meals.filter { near($0.time) }.map(ChartEvent.meal) + tl.boluses.filter { near($0.time) && (!$0.auto || e == .bolus($0)) }.map(ChartEvent.bolus)
        return all.sorted { $0.time < $1.time }
    }

    // Runde 8: bis 26 pt neben dem Finger (vorher 17), in der ganzen Spur; das nächste Ereignis zählt, automatische Korrekturen nur,
    // wenn nichts anderes in der Nähe ist.
    private func nearestEvent(_ loc: CGPoint) -> ChartEvent? {
        guard let tl = timeline else { return nil }
        let w = width - Self.padL - Self.padR, a = t0 * 1000, b = t1 * 1000
        let meals = tl.meals.filter { $0.time > a && $0.time < b }.map { (ChartEvent.meal($0), $0.time) }
        let bol = tl.boluses.filter { $0.time > a && $0.time < b }.map { (ChartEvent.bolus($0), $0.time) }
        let top = loc.y < graph + 16
        var best: ChartEvent?, bd: CGFloat = 26
        for (e, t) in meals + bol {
            let pref: CGFloat = (top ? meals.contains { $0.0 == e } : bol.contains { $0.0 == e }) ? 4 : 0
            var auto: CGFloat = 0
            if case .bolus(let b) = e, b.auto { auto = 10 }
            let d = abs(x(t / 1000, w) - loc.x) - pref + auto
            if d < bd { bd = d; best = e }
        }
        return best
    }

    // Zeichen über dem Hoch oder unter dem Tief; liegen zwei zu dicht, rückt das spätere weiter weg.
    private func signs() -> [(Moment, CGPoint)] {
        let w = width - Self.padL - Self.padR, h = graph - 32
        var out: [(Moment, CGPoint)] = []
        for m in moments where m.at / 1000 > t0 && m.at / 1000 < t1 {
            let side: CGFloat = m.kind == "low" ? 1 : -1
            var p = CGPoint(x: x(m.at / 1000, w), y: 12 + h - CGFloat(log(min(max(m.value, 40), 400) / 40) / log(10)) * h + side * 18)
            while out.contains(where: { hypot($0.1.x - p.x, $0.1.y - p.y) < 20 }) { p.y += side * 5 }
            p.y = min(max(p.y, 9), graph - 26)
            out.append((m, p))
        }
        return out
    }

    // MARK: Zeichnen

    private func draw(_ ctx: GraphicsContext, _ size: CGSize) {
        let padL = Self.padL, padR = Self.padR, padT: CGFloat = 12, padB: CGFloat = 20, gH = graph
        let t0 = self.t0, t1 = self.t1, nowS = now.timeIntervalSince1970
        let w = size.width - padL - padR, h = gH - padT - padB
        let x = { (t: Double) -> CGFloat in padL + CGFloat((t - t0) / (t1 - t0)) * w }
        let xm = { (ms: Double) -> CGFloat in x(ms / 1000) }
        let y = { (v: Double) -> CGFloat in padT + h - CGFloat(log(min(max(v, 40), 400) / 40) / log(10)) * h }
        var plot = ctx
        plot.clip(to: Path(CGRect(x: padL - 3, y: 0, width: w + 6, height: size.height)))

        // Schlaf: Nacht ganz schwach violett, Profil in vier Reihen über die ganze Höhe, gedämpft hinter den Punkten.
        for n in timeline?.nights ?? [] where n.end / 1000 > t0 && n.start / 1000 < t1 {
            let a = xm(n.start), b = xm(n.end)
            plot.fill(Path(CGRect(x: a, y: padT, width: b - a, height: h)), with: .color(Color(red: 0.49, green: 0.424, blue: 0.941).opacity(0.035)))
            hypnogram(&plot, n, xm, top: padT + 14, height: h - 14)
            let lx = max(a, padL) + 4
            if let s = plot.resolveSymbol(id: "moon") { plot.draw(s, at: CGPoint(x: lx + 5, y: padT + 9)) }
            plot.draw(Text("Schlaf \(n.asleep / 60):\(String(format: "%02d", n.asleep % 60)) h").font(Theme.mono(9.5, .semibold)).foregroundStyle(Self.sleepInk),
                      at: CGPoint(x: lx + 13, y: padT + 9), anchor: .leading)
        }
        // Training: grüner Schleier über die ganze Höhe, oben Art und Dauer.
        for wo in timeline?.workouts ?? [] where wo.end / 1000 > t0 && wo.start / 1000 < t1 {
            let a = xm(wo.start), b = xm(wo.end)
            plot.fill(Path(CGRect(x: a, y: padT, width: b - a, height: h)), with: .color(MealInk.green.opacity(0.14)))
            if let s = plot.resolveSymbol(id: "run") { plot.draw(s, at: CGPoint(x: a + 9, y: padT + 9)) }
            if b - a > 52 {
                plot.draw(Text("\(Load.kind(wo.type)) \(Int((wo.end - wo.start) / 60_000))′").font(Theme.mono(9.5, .semibold)).foregroundStyle(MealInk.green),
                          at: CGPoint(x: a + 17, y: padT + 9), anchor: .leading)
            }
        }

        ctx.fill(Path(CGRect(x: padL, y: y(180), width: w, height: y(70) - y(180))), with: .color(Theme.ink.opacity(0.06)))
        let rules: [(Double, Color, [CGFloat], Double)] = [(70, Theme.low, [], 0.9), (180, Theme.high, [], 0.78), (250, Theme.high, [3, 4], 0.3)]
        for (v, c, dash, o) in rules {
            var p = Path()
            p.move(to: CGPoint(x: padL, y: y(v)))
            p.addLine(to: CGPoint(x: padL + w, y: y(v)))
            ctx.stroke(p, with: .color(c.opacity(o)), style: StrokeStyle(lineWidth: 1.2, dash: dash))
            ctx.draw(Text("\(Int(v))").font(Theme.mono(10, .medium)).foregroundStyle(c.opacity(o)), at: CGPoint(x: padL + w + 8, y: y(v)), anchor: .leading)
        }

        let lastT = points.last?.date.timeIntervalSince1970 ?? nowS
        let xf = x(lastT), xn = padL + w
        let ahead = forecast.filter { $0.time / 1000 > lastT && $0.time / 1000 <= t1 }
        if let lastV = points.last?.value, !ahead.isEmpty {
            var band = Path()
            band.move(to: CGPoint(x: xf, y: y(lastV)))
            for p in ahead { band.addLine(to: CGPoint(x: x(p.time / 1000), y: y(p.hi))) }
            for p in ahead.reversed() { band.addLine(to: CGPoint(x: x(p.time / 1000), y: y(p.lo))) }
            band.closeSubpath()
            plot.fill(band, with: .color(Theme.ink.opacity(0.12)))
        }
        if xn - xf > 1 {
            let fog = Gradient(colors: [Theme.card.opacity(0), Theme.card.opacity(0.74), Theme.card.opacity(0.98)])
            let fx = max(padL, xf)
            ctx.fill(Path(CGRect(x: fx, y: padT - 8, width: xn - fx, height: h + 10)),
                     with: .linearGradient(fog, startPoint: CGPoint(x: xf, y: 0), endPoint: CGPoint(x: xn, y: 0)))
        }
        for p in ahead {
            let c = CGPoint(x: x(p.time / 1000), y: y(p.value))
            plot.stroke(Path(ellipseIn: CGRect(x: c.x - 2.2, y: c.y - 2.2, width: 4.4, height: 4.4)), with: .color(Ink.now(p.value).opacity(0.75)), lineWidth: 1.2)
        }
        if xf >= padL && xf <= xn {
            var line = Path()
            line.move(to: CGPoint(x: xf + 0.5, y: padT - 6))
            line.addLine(to: CGPoint(x: xf + 0.5, y: padT + h))
            ctx.stroke(line, with: .color(Theme.ink.opacity(0.22)), style: StrokeStyle(lineWidth: 1, dash: [2, 3]))
        }
        if xn - xf > 14 && xf >= padL {
            var label = ctx
            label.translateBy(x: (xf + xn) / 2 + 1, y: padT + 34)
            label.rotate(by: .degrees(-90))
            label.draw(Text(ahead.isEmpty ? "HAZE" : "PROGNOSE").font(Theme.mono(8.5, .medium)).tracking(3).foregroundStyle(Theme.ink.opacity(0.5)), at: .zero)
        }

        // Essen (weiß) und Bolus (blau): feine Linie vom Graphen bis zur Spur; ausgewählt kräftig.
        if laneOn, let tl = timeline {
            let sel = event.map(cluster) ?? []
            // Je Gruppe eine Linie (dicht beieinander sah sie sonst doppelt aus), ausgewählte immer.
            var lastRule = -CGFloat.infinity
            for m in tl.meals.sorted(by: { $0.time < $1.time }) where m.time / 1000 > t0 && m.time / 1000 < t1 {
                let px = xm(m.time), on = sel.contains(.meal(m))
                guard on || px - lastRule >= Self.merge else { continue }
                lastRule = px
                rule(&plot, px, from: padT, to: gH + 2, Theme.ink, selected: on, dim: 0.3)
            }
            for b in tl.boluses where b.time / 1000 > t0 && b.time / 1000 < t1 && (!b.auto || sel.contains(.bolus(b))) {
                rule(&plot, xm(b.time), from: padT, to: gH + 17, b.auto ? Theme.ink2 : Theme.range, selected: sel.contains(.bolus(b)), dim: 0.4)
            }
        }

        if let m = moment, pick != nil {
            plot.fill(Path(roundedRect: CGRect(x: xm(m.start) - 5, y: padT - 4, width: xm(m.end) - xm(m.start) + 10, height: h + 4), cornerRadius: 8), with: .color(Theme.learnInk.opacity(0.2)))
        }

        // Punkte mit Rand in der Kartenfarbe, damit sie über Schlaf und Training lesbar bleiben.
        let dim = pick != nil || event != nil
        for p in points where p.date.timeIntervalSince1970 >= t0 - 300 && p.date.timeIntervalSince1970 <= t1 + 300 {
            let c = CGPoint(x: x(p.date.timeIntervalSince1970), y: y(p.value))
            plot.fill(Path(ellipseIn: CGRect(x: c.x - 3.1, y: c.y - 3.1, width: 6.2, height: 6.2)), with: .color(Theme.card))
            plot.fill(Path(ellipseIn: CGRect(x: c.x - 2.5, y: c.y - 2.5, width: 5, height: 5)), with: .color(Ink.now(p.value).opacity(dim ? 0.45 : 1)))
        }

        // Situationen: Punkt = Haze kennt einen möglichen Grund, Fragezeichen = keiner gefunden.
        for (m, c) in signs() {
            let on = pick != nil && moment == m
            let ring = Path(ellipseIn: CGRect(x: c.x - 8, y: c.y - 8, width: 16, height: 16))
            plot.fill(ring, with: .color(on ? Theme.learnInk : Theme.learn))
            plot.stroke(ring, with: .color(Theme.learnInk), lineWidth: 1.5)
            if m.cause != nil {
                plot.fill(Path(ellipseIn: CGRect(x: c.x - 2.8, y: c.y - 2.8, width: 5.6, height: 5.6)), with: .color(on ? Theme.learn : Theme.learnInk))
            } else {
                plot.draw(Text("?").font(.system(size: 10.5, weight: .bold)).foregroundStyle(on ? Theme.learn : Theme.learnInk), at: c)
            }
        }

        // Spur darunter: oben Gabel mit KH, unten Tropfen mit Einheiten; klein und grau = automatische Korrektur.
        if laneOn, let tl = timeline {
            let l1 = gH + 4
            var sep = Path(); sep.move(to: CGPoint(x: padL, y: l1 - 2)); sep.addLine(to: CGPoint(x: padL + w, y: l1 - 2))
            ctx.stroke(sep, with: .color(Theme.ink.opacity(0.08)), lineWidth: 1)
            // Runde 8: Dicht beieinander wird ein Zeichen mit Summe (bei mehreren „3 · 71 g“); Zahlen nur, wo Platz ist, am rechten
            // Rand links vom Zeichen. Antippen zeigt jeden Eintrag einzeln.
            let picked = event.map(cluster) ?? []
            let right = padL + w
            func groups(_ times: [Double]) -> [[Int]] {
                var out: [[Int]] = []
                var startX = -CGFloat.infinity
                for (i, t) in times.enumerated() {
                    let px = xm(t)
                    if px - startX < Self.merge, !out.isEmpty { out[out.count - 1].append(i) } else { out.append([i]); startX = px }
                }
                return out
            }
            // Zahl rechts vom Zeichen, sonst links; nie über einem anderen Zeichen oder einer anderen Zahl derselben Reihe.
            func label(_ text: Text, at px: CGFloat, y: CGFloat, used: inout [ClosedRange<CGFloat>]) {
                let t = plot.resolve(text)
                let tw = t.measure(in: CGSize(width: 120, height: 20)).width
                for x0 in [px + 7.5, px - 7.5 - tw] {
                    let span = (x0 - 1)...(x0 + tw + 1)
                    guard x0 >= padL - 2, x0 + tw <= right, !used.contains(where: { $0.overlaps(span) }) else { continue }
                    plot.draw(t, at: CGPoint(x: x0, y: y), anchor: .leading)
                    used.append(span)
                    return
                }
            }
            let meals = tl.meals.filter { $0.time / 1000 > t0 - 1800 && $0.time / 1000 < t1 }.sorted { $0.time < $1.time }
            let mealGroups = groups(meals.map(\.time))
            var mealUsed = mealGroups.map { g -> ClosedRange<CGFloat> in let px = xm(meals[g[0]].time); return (px - 6)...(px + 6) }
            for g in mealGroups {
                let ms = g.map { meals[$0] }, px = xm(ms[0].time)
                if ms.contains(where: { picked.contains(.meal($0)) }) {
                    plot.fill(Path(ellipseIn: CGRect(x: px - 10, y: l1 - 2, width: 20, height: 20)), with: .color(Theme.ink.opacity(0.16)))
                }
                if let s = plot.resolveSymbol(id: "fork") { plot.draw(s, at: CGPoint(x: px, y: l1 + 8)) }
                let kh = ms.compactMap(\.kh).reduce(0, +)
                let text = ms.count > 1 ? "\(ms.count) · \(kh.whole) g" : ms[0].kh.map { "\($0.whole) g" } ?? ""
                if !text.isEmpty { label(Text(text).font(.system(size: 10, weight: .semibold)).foregroundStyle(Theme.ink), at: px, y: l1 + 8, used: &mealUsed) }
            }
            // Automatische Korrekturen nur als kleine graue Tropfen ohne Zahl.
            for b in tl.boluses where b.auto && b.time / 1000 > t0 - 1800 && b.time / 1000 < t1 {
                let px = xm(b.time)
                if picked.contains(.bolus(b)) { plot.fill(Path(ellipseIn: CGRect(x: px - 8, y: l1 + 15, width: 16, height: 16)), with: .color(Theme.ink.opacity(0.14))) }
                if let s = plot.resolveSymbol(id: "auto") { plot.draw(s, at: CGPoint(x: px, y: l1 + 23)) }
            }
            let bol = tl.boluses.filter { !$0.auto && $0.time / 1000 > t0 - 1800 && $0.time / 1000 < t1 }.sorted { $0.time < $1.time }
            let bolGroups = groups(bol.map(\.time))
            var bolUsed = bolGroups.map { g -> ClosedRange<CGFloat> in let px = xm(bol[g[0]].time); return (px - 5)...(px + 5) }
                + tl.boluses.filter { $0.auto && $0.time / 1000 > t0 - 1800 && $0.time / 1000 < t1 }.map { b -> ClosedRange<CGFloat> in let px = xm(b.time); return (px - 3.5)...(px + 3.5) }
            for g in bolGroups {
                let bs = g.map { bol[$0] }, px = xm(bs[0].time)
                if bs.contains(where: { picked.contains(.bolus($0)) }) {
                    plot.fill(Path(ellipseIn: CGRect(x: px - 9, y: l1 + 14, width: 18, height: 18)), with: .color(Theme.range.opacity(0.22)))
                }
                if let s = plot.resolveSymbol(id: "drop") { plot.draw(s, at: CGPoint(x: px, y: l1 + 23)) }
                let units = bs.map(\.insulin).reduce(0, +).unitsShort
                let text = bs.count > 1 ? "\(bs.count) · \(units) E" : "\(units) E"
                label(Text(text).font(.system(size: 10, weight: .semibold)).foregroundStyle(Theme.range), at: px, y: l1 + 23, used: &bolUsed)
            }
        }

        // Uhrzeiten zur vollen Stunde in Ortszeit, Abstand je nach Zeitraum.
        let step = (hours <= 3.5 ? 1.0 : hours <= 7 ? 2 : hours <= 13 ? 3 : 6) * 3600
        let off = Double(TimeZone.current.secondsFromGMT(for: now))
        var t = ((t0 + off) / step).rounded(.up) * step - off
        while t <= min(t1, nowS) {
            let px = x(t)
            if px > padL + 14 && px < padL + w - 8 {
                let hh = Calendar.current.component(.hour, from: Date(timeIntervalSince1970: t))
                ctx.draw(Text(String(format: "%02d:00", hh)).font(Theme.mono(10)).foregroundStyle(Theme.ink.opacity(0.55)),
                         at: CGPoint(x: px, y: gH - 5), anchor: .bottom)
            }
            t += step
        }
        // Mitternacht als feine Linie mit Tag.
        let cal = Calendar.current
        var day = cal.startOfDay(for: Date(timeIntervalSince1970: t0)).addingTimeInterval(86_400)
        while day.timeIntervalSince1970 < t1 {
            let px = x(day.timeIntervalSince1970)
            if px > padL && px < padL + w {
                var l = Path(); l.move(to: CGPoint(x: px, y: padT - 6)); l.addLine(to: CGPoint(x: px, y: size.height - 4))
                ctx.stroke(l, with: .color(Theme.ink.opacity(0.16)), lineWidth: 1)
                let label = cal.isDateInToday(day) ? "HEUTE" : cal.isDateInYesterday(day) ? "GESTERN" : day.formatted(.dateTime.weekday(.abbreviated)).uppercased()
                ctx.draw(Text(label).font(Theme.mono(9)).tracking(0.6).foregroundStyle(Theme.ink3), at: CGPoint(x: px + 4, y: padT - 1), anchor: .bottomLeading)
            }
            day = day.addingTimeInterval(86_400)
        }

        if let p = pick, p.date.timeIntervalSince1970 >= t0 - 300, p.date.timeIntervalSince1970 <= t1 {
            let c = CGPoint(x: x(p.date.timeIntervalSince1970), y: y(p.value)), tone = Ink.now(p.value)
            var rule = Path()
            rule.move(to: CGPoint(x: c.x, y: padT - 6))
            rule.addLine(to: CGPoint(x: c.x, y: size.height - 4))
            ctx.stroke(rule, with: .color(Theme.ink.opacity(0.35)), lineWidth: 1)
            ctx.fill(Path(ellipseIn: CGRect(x: c.x - 7, y: c.y - 7, width: 14, height: 14)), with: .color(Theme.card))
            ctx.stroke(Path(ellipseIn: CGRect(x: c.x - 6, y: c.y - 6, width: 12, height: 12)), with: .color(tone), lineWidth: 2.5)
            ctx.fill(Path(ellipseIn: CGRect(x: c.x - 3, y: c.y - 3, width: 6, height: 6)), with: .color(tone))
            // Essen und Bolus bis 10 min daneben gleich mit nennen.
            let ms = p.date.timeIntervalSince1970 * 1000
            var parts: [String] = [p.date.formatted(date: .omitted, time: .shortened), "\(p.value.whole) mg/dL"]
            for m in timeline?.meals ?? [] where abs(m.time - ms) <= 600_000 {
                parts.append(m.kh.map { "\(m.name) \($0.whole) g" } ?? m.name)
            }
            for b in timeline?.boluses ?? [] where !b.auto && abs(b.time - ms) <= 600_000 {
                parts.append("\(b.insulin.unitsShort) E")
            }
            let text = parts.joined(separator: " · ")
            pill(ctx, text, at: c.x, y: { bh in c.y - 14 - bh >= 0 ? c.y - 14 - bh : c.y + 14 }, size: size, padL: padL, w: w)
        }
        if let e = event, e.time / 1000 > t0, e.time / 1000 < t1 {
            pill(ctx, cluster(e).map(\.label).joined(separator: "\n"), at: xm(e.time), y: { _ in padT + 2 }, size: size, padL: padL, w: w)
        }
    }

    private func pill(_ ctx: GraphicsContext, _ text: String, at cx: CGFloat, y: (CGFloat) -> CGFloat, size: CGSize, padL: CGFloat, w: CGFloat) {
        let label = ctx.resolve(Text(text).font(Theme.mono(11.5, .semibold)).foregroundStyle(Theme.paper))
        let s = label.measure(in: CGSize(width: w - 18, height: 160)), bw = min(w, s.width + 18), bh = s.height + 8
        let box = CGRect(x: min(max(cx - bw / 2, padL), padL + w - bw), y: y(bh), width: bw, height: bh)
        ctx.fill(Path(roundedRect: box, cornerRadius: min(bh / 2, 13)), with: .color(Theme.ink))
        ctx.draw(label, in: box.insetBy(dx: 9, dy: 4))
    }

    // Mit Lücke über der Zeile der Uhrzeiten (Runde 8: die Linien strichen sie durch).
    private func rule(_ ctx: inout GraphicsContext, _ px: CGFloat, from: CGFloat, to: CGFloat, _ c: Color, selected: Bool, dim: Double) {
        let gapTop = graph - 19, gapBottom = graph - 2
        var p = Path()
        p.move(to: CGPoint(x: px, y: from)); p.addLine(to: CGPoint(x: px, y: min(to, gapTop)))
        if to > gapBottom { p.move(to: CGPoint(x: px, y: gapBottom)); p.addLine(to: CGPoint(x: px, y: to)) }
        ctx.stroke(p, with: .color(c.opacity(selected ? 0.85 : dim)), style: StrokeStyle(lineWidth: selected ? 1.5 : 1, dash: selected ? [] : [2, 3]))
    }

    // Vier Reihen wie Health (Wach oben, REM, Kern, Tief unten), Übergänge als farbiger Verlauf, alles gedämpft.
    private func hypnogram(_ ctx: inout GraphicsContext, _ n: Timeline.Night, _ x: (Double) -> CGFloat, top: CGFloat, height: CGFloat) {
        let rh = height / 4, bh = max(4, rh * 0.4), dim = 0.42
        func cy(_ s: String) -> CGFloat { top + CGFloat(SleepTone.row(s)) * rh + rh / 2 }
        let st = n.stages
        for (k, s) in st.enumerated() where k + 1 < st.count {
            let nx = st[k + 1], xe = x(s.end)
            guard nx.stage != s.stage else { continue }
            var p = Path(); p.move(to: CGPoint(x: xe, y: cy(s.stage))); p.addLine(to: CGPoint(x: xe, y: cy(nx.stage)))
            ctx.stroke(p, with: .linearGradient(Gradient(colors: [SleepTone.of(s.stage).opacity(0.8 * dim), SleepTone.of(nx.stage).opacity(0.8 * dim)]),
                                                startPoint: CGPoint(x: xe, y: cy(s.stage)), endPoint: CGPoint(x: xe, y: cy(nx.stage))), lineWidth: 2)
        }
        for s in st {
            let a = x(s.start), w = max(2, x(s.end) - a - 0.8)
            ctx.fill(Path(roundedRect: CGRect(x: a + 0.4, y: cy(s.stage) - bh / 2, width: w, height: bh), cornerRadius: min(4, w / 2)),
                     with: .color(SleepTone.of(s.stage).opacity(dim)))
        }
    }
}
