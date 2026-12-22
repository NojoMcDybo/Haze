import SwiftUI

// Situationen und ihre mögliche Erklärung (docs/design/momente-vorschau.html). Haze zeichnet auffällige Stellen als kleines Zeichen in
// den Verlauf auf „Jetzt“; von dort geht es immer los. Die Karte beginnt mit der eigenen Kurve und dem, was gerade war, und schließt
// die Erklärung direkt an. Sie liegt auf warmem Papier: das sagt einmal „Erklärung, keine Messung“, die Texte bleiben kurz.

struct Moment: Decodable, Hashable, Identifiable {
    struct Other: Decodable, Hashable { let id: String, label: String }
    let id: String, kind: String, start: Double, end: Double, at: Double, value: Double, title: String, span: String
    let cause: String?, why: String?, others: [Other]

    // Mit etwas Rand, damit man die Stelle mit dem Finger trifft.
    func contains(_ d: Date) -> Bool { let t = d.timeIntervalSince1970 * 1000; return t >= start - 300_000 && t <= end + 300_000 }
}

struct Topic: Decodable, Identifiable {
    struct Mark: Decodable { let t: Double, value: Double, at: String, title: String, text: String }
    struct Option: Decodable { let name: String, points: [[Double]], marks: [Mark] }
    struct Tick: Decodable { let t: Double, label: String }
    struct Link: Decodable { let title: String, url: String }
    struct Tip: Decodable { let title: String, text: String }
    let id: String, title: String, sub: String, level: String, from: Double, to: Double, ticks: [Tick], why: String, person: String, reports: String?
    let options: [Option], sources: [Link], reportLinks: [Link], tips: [Tip], emergency: Bool
}

extension Engine {
    func learn(_ logged: [[String: Any]], now: Date = .now) async throws -> [Moment] {
        try JSONDecoder().decode([Moment].self, from: try await run { try self.call("learn", ["logged": logged, "now": now.timeIntervalSince1970 * 1000]) })
    }

    func topics() async throws -> [Topic] {
        try JSONDecoder().decode([Topic].self, from: try await run { try self.call("topics", [:]) })
    }
}

// Karte zu einer Situation; „Mehr dazu“ und „Alle Themen“ öffnen sich darin.
struct LearnPanel: View {
    @Environment(Model.self) private var model
    @Environment(UI.self) private var ui
    let moment: Moment
    private static let all = "alle"
    // Zustand liegt hier und nicht in den Zeilen: Fitting baut den Inhalt zweimal (mit und ohne Scrollen).
    @State private var path: [String] = []
    @State private var cause: String?
    @State private var option = 0
    @State private var open: Set<String> = []

    var body: some View {
        Fitting {
            VStack(alignment: .leading, spacing: 0) {
                if path.last == Self.all { list } else if let id = path.last { topic(id) } else { situation(moment) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 20)
        }
        .id(path.last)
        .transition(.opacity)
        .task { await model.meals.loadTopics() }
    }

    private func go(_ id: String?) {
        ui.panelAtTop = true
        withAnimation(.easeOut(duration: 0.2)) {
            option = 0
            open = []
            if let id { path.append(id) } else { path.removeLast() }
        }
    }

    private func find(_ id: String) -> Topic? { model.topics.first { $0.id == id } }

    // MARK: Situation

    @ViewBuilder private func situation(_ m: Moment) -> some View {
        Text(m.title).font(.system(size: 22, weight: .heavy)).kerning(-0.6)
        Text("\(day(m)) \(m.span)").font(.system(size: 13)).foregroundStyle(Theme.learnInk).monospacedDigit().padding(.top, 2)
        own(m, height: 150).padding(.top, 10)
        if let w = m.why { Text(w).font(.system(size: 14.5)).fixedSize(horizontal: false, vertical: true).padding(.top, 10).padding(.horizontal, 2) }
        LearnCard {
            LearnLabel().padding(.bottom, 6)
            if let id = cause ?? m.cause, let t = find(id) {
                Text(t.title).font(Theme.serif(21, .bold))
                Text(t.sub).font(.system(size: 14.5)).foregroundStyle(Theme.learnInk).fixedSize(horizontal: false, vertical: true)
                tips(t).padding(.top, 8)
                line
                row("Mehr dazu") { go(id) }
                line
                fold("other", "Andere Gründe") {
                    if cause != nil, let c = m.cause, let t = find(c) { row(t.title, small: true) { pick(nil) } }
                    ForEach(m.others.filter { $0.id != cause }, id: \.id) { o in row(o.label, small: true) { pick(o.id) } }
                }
            } else {
                Text("Was war da los?").font(Theme.serif(21, .bold)).padding(.bottom, 6)
                ForEach(m.others, id: \.id) { o in
                    line
                    row(o.label) { pick(o.id) }
                }
                if m.kind == "rise", Calendar.current.isDateInToday(Date(timeIntervalSince1970: m.start / 1000)) {
                    line
                    Text("Essen vergessen? Auf „Jetzt“ aufnehmen und im Ergebnis die Uhrzeit stellen.").font(.system(size: 13)).foregroundStyle(Theme.learnInk)
                        .fixedSize(horizontal: false, vertical: true).padding(.top, 10)
                }
            }
        }
        .padding(.top, 14)
        LearnCard { row("Alle Themen") { go(Self.all) } }.padding(.top, 10)
    }

    private func pick(_ id: String?) {
        ui.panelAtTop = true
        withAnimation(.easeOut(duration: 0.2)) { cause = id; open = [] }
    }

    private func day(_ m: Moment) -> String {
        let d = Date(timeIntervalSince1970: m.start / 1000), c = Calendar.current
        return c.isDateInToday(d) ? "Heute," : c.isDateInYesterday(d) ? "Gestern," : d.formatted(.dateTime.weekday(.wide)) + ","
    }

    // Eigene Kurve: die Situation mit 90 Minuten davor und danach.
    private func own(_ m: Moment, height: CGFloat) -> some View {
        let a: Double = m.start / 1000 - 5400, b: Double = min(m.end / 1000 + 5400, Date.now.timeIntervalSince1970)
        let pts = model.history.map { ($0.date.timeIntervalSince1970, $0.value) }.filter { $0.0 >= a && $0.0 <= b }
        let step: Double = b - a > 6 * 3600 ? 7200 : 3600, off = Double(TimeZone.current.secondsFromGMT())
        let first: Double = ((a + off) / step).rounded(.up) * step - off
        let ticks: [Topic.Tick] = stride(from: first, through: b, by: step).map { Topic.Tick(t: $0, label: ($0 * 1000).clock) }
        return LearnCurve(from: a, to: b, points: pts, ticks: ticks, band: (m.start / 1000)...(m.end / 1000)).frame(height: height)
            .accessibilityElement().accessibilityLabel("Eigene Kurve, \(m.title), \(m.span)")
            .padding(8).background(Theme.learnCard, in: .rect(cornerRadius: 18))
    }

    // MARK: Thema

    @ViewBuilder private func topic(_ id: String) -> some View {
        if let t = find(id) {
            let o = t.options[min(option, t.options.count - 1)]
            let other: Topic.Option? = t.options.count > 1 ? t.options[option == 0 ? 1 : 0] : nil
            let main = o.points.map { ($0[0], $0[1]) }, ghost = (other?.points ?? []).map { ($0[0], $0[1]) }
            head { Text(t.level).font(Theme.mono(10)).foregroundStyle(Theme.learnInk) }
            Text(t.title).font(Theme.serif(26, .bold)).fixedSize(horizontal: false, vertical: true)
            Text(t.sub).font(.system(size: 15)).foregroundStyle(Theme.learnInk).fixedSize(horizontal: false, vertical: true).padding(.top, 2)
            // Die eigene Kurve bleibt dabei, das Beispiel steht darunter zum Vergleichen.
            if id == (cause ?? moment.cause) {
                caption("Bei dir · \(moment.title)")
                own(moment, height: 118)
            }
            caption("Typisch")
            if t.options.count > 1 { Seg(options: t.options.enumerated().map { (label: $0.element.name, value: $0.offset) }, value: $option).padding(.bottom, 10) }
            LearnCard {
                LearnCurve(from: t.from, to: t.to, points: main, other: ghost, ticks: t.ticks, marks: o.marks.map { ($0.t, $0.value) })
                    .frame(height: 190).accessibilityElement().accessibilityLabel("Beispielkurve: \(o.name)")
                if let other { Text("● \(o.name)   ○ \(other.name)").font(.system(size: 12)).foregroundStyle(Theme.learnInk).padding(.top, 2) }
                ForEach(Array(o.marks.enumerated()), id: \.offset) { i, m in
                    line.padding(.top, i == 0 ? 8 : 0)
                    HStack(alignment: .top, spacing: 10) {
                        Text("\(i + 1)").font(.system(size: 12, weight: .bold)).foregroundStyle(Theme.learn).frame(width: 20, height: 20).background(Theme.ink, in: .circle)
                        VStack(alignment: .leading, spacing: 1) {
                            HStack(alignment: .firstTextBaseline) {
                                Text(m.title).font(.system(size: 14.5, weight: .semibold))
                                Spacer(minLength: 8)
                                Text(m.at).font(Theme.mono(11)).foregroundStyle(Theme.learnInk).fixedSize()
                            }
                            Text(m.text).font(.system(size: 13.5)).foregroundStyle(Theme.learnInk).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .padding(.vertical, 9)
                    .accessibilityElement(children: .combine)
                }
            }
            if t.emergency {
                Text("**Bewusstlos:** nichts in den Mund geben, Glukagon (Nasenspray oder Spritze), 112 rufen.").font(.system(size: 14))
                    .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading).padding(14)
                    .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(Theme.low, lineWidth: 1.5)).padding(.top, 10)
            }
            LearnCard {
                Text("Warum").font(Theme.serif(17, .bold))
                Text(t.why).font(.system(size: 15)).fixedSize(horizontal: false, vertical: true).padding(.top, 2)
                Text("Was man anpassen kann").font(Theme.serif(17, .bold)).padding(.top, 16)
                tips(t).padding(.top, 2)
            }
            .padding(.top, 10)
            LearnCard {
                fold("person", "Von Person zu Person") { text(t.person) }
                if let r = t.reports { line; fold("reports", "Was andere berichten") { text(r); links(t.reportLinks) } }
                line
                fold("sources", "Belege") { links(t.sources) }
            }
            .padding(.top, 10)
        } else {
            ProgressView().frame(maxWidth: .infinity, minHeight: 200)
        }
    }

    // MARK: Liste

    @ViewBuilder private var list: some View {
        head { EmptyView() }
        Text("Alle Themen").font(Theme.serif(26, .bold))
        LearnCard {
            ForEach(Array(model.topics.enumerated()), id: \.element.id) { i, t in
                if i > 0 { line }
                row(t.title) { go(t.id) }
            }
        }
        .padding(.top, 12)
    }

    // MARK: Bausteine

    private func head(@ViewBuilder _ trailing: () -> some View) -> some View {
        HStack {
            Button { go(nil) } label: { FolioIcon(icon: .back, size: 20, color: Theme.learnInk).frame(width: 34, height: 34).contentShape(.rect) }
                .buttonStyle(Press()).accessibilityLabel("Zurück").padding(.leading, -8)
            Spacer()
            trailing()
        }
        .frame(height: 34)
    }

    private func caption(_ s: String) -> some View {
        Text(s.uppercased()).font(Theme.mono(10)).tracking(1.4).foregroundStyle(Theme.learnInk).padding(.top, 16).padding(.bottom, 7).padding(.horizontal, 2)
    }

    private var line: some View { Rectangle().fill(Theme.hair).frame(height: 1) }

    private func text(_ s: String) -> some View {
        Text(s).font(.system(size: 14.5)).foregroundStyle(Theme.learnInk).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading).padding(.bottom, 10)
    }

    @ViewBuilder private func links(_ l: [Topic.Link]) -> some View {
        ForEach(l, id: \.url) { s in
            if let u = URL(string: s.url) {
                Link(destination: u) { Text(s.title).font(.system(size: 13.5)).underline().multilineTextAlignment(.leading).frame(maxWidth: .infinity, minHeight: 34, alignment: .leading) }
                    .foregroundStyle(Theme.ink)
            }
        }
    }

    private func tips(_ t: Topic) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(t.tips.enumerated()), id: \.offset) { i, tip in
                if i > 0 { line }
                VStack(alignment: .leading, spacing: 1) {
                    Text(tip.title).font(.system(size: 15, weight: .semibold))
                    Text(tip.text).font(.system(size: 13.5)).foregroundStyle(Theme.learnInk)
                }
                .fixedSize(horizontal: false, vertical: true).padding(.vertical, 9)
                .accessibilityElement(children: .combine)
            }
        }
    }

    private func row(_ title: String, small: Bool = false, _ act: @escaping () -> Void) -> some View {
        Button(action: act) {
            HStack {
                Text(title).font(.system(size: small ? 14.5 : 15, weight: small ? .regular : .semibold))
                Spacer(minLength: 8)
                FolioIcon(icon: .chev, size: 14, color: Theme.learnInk)
            }
            .frame(minHeight: 44).contentShape(.rect)
        }
        .buttonStyle(Press(feel: .row)).foregroundStyle(Theme.ink)
    }

    @ViewBuilder private func fold(_ key: String, _ title: String, @ViewBuilder content: () -> some View) -> some View {
        let on = open.contains(key)
        Button { withAnimation(Theme.spring) { if on { open.remove(key) } else { open.insert(key) } } } label: {
            HStack {
                Text(title).font(.system(size: 15, weight: .semibold))
                Spacer(minLength: 8)
                FolioIcon(icon: .plus, size: 14, color: Theme.learnInk).rotationEffect(.degrees(on ? 45 : 0))
            }
            .frame(minHeight: 44).contentShape(.rect)
        }
        .buttonStyle(Press(feel: .row)).foregroundStyle(Theme.ink).accessibilityValue(on ? "offen" : "zu")
        if on { content() }
    }
}

// Einmal je Karte, statt Absicherung in jedem Satz.
struct LearnLabel: View {
    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "book.fill").font(.system(size: 11, weight: .semibold))
            Text("MÖGLICHE ERKLÄRUNG").font(Theme.mono(10, .semibold)).tracking(1.4)
        }
        .foregroundStyle(Theme.learnInk)
        .accessibilityElement(children: .ignore).accessibilityLabel("Mögliche Erklärung")
    }
}

struct LearnCard<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 0) { content }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 14).padding(.vertical, 12)
            .background(Theme.learnCard, in: .rect(cornerRadius: 18))
    }
}

// Punktkurve wie auf „Jetzt“, klein: eigene Werte mit markiertem Abschnitt oder Beispiel mit Vergleich (hohl) und nummerierten Stellen.
struct LearnCurve: View {
    let from: Double, to: Double
    let points: [(Double, Double)]
    var other: [(Double, Double)] = []
    let ticks: [Topic.Tick]
    var marks: [(Double, Double)] = []
    var band: ClosedRange<Double>?

    var body: some View {
        Canvas { ctx, size in
            let padL: CGFloat = 4, padR: CGFloat = 28, padT: CGFloat = 20, padB: CGFloat = 20
            let w = size.width - padL - padR, h = size.height - padT - padB
            let top = max(300, points.map(\.1).max() ?? 0), lo = min(45, points.map(\.1).min() ?? 45)
            let x = { (t: Double) -> CGFloat in padL + CGFloat((t - from) / max(to - from, 1)) * w }
            let y = { (v: Double) -> CGFloat in padT + h - CGFloat(log(v / lo) / log(top / lo)) * h }
            ctx.fill(Path(CGRect(x: padL, y: y(180), width: w, height: y(70) - y(180))), with: .color(Theme.ink.opacity(0.06)))
            if let b = band {
                ctx.fill(Path(roundedRect: CGRect(x: x(b.lowerBound) - 4, y: padT - 12, width: x(b.upperBound) - x(b.lowerBound) + 8, height: h + 12), cornerRadius: 8), with: .color(Theme.learnInk.opacity(0.2)))
            }
            for (v, c) in [(70.0, Theme.low), (180.0, Theme.high)] {
                var p = Path(); p.move(to: CGPoint(x: padL, y: y(v))); p.addLine(to: CGPoint(x: padL + w, y: y(v)))
                ctx.stroke(p, with: .color(c.opacity(0.85)), lineWidth: 1.2)
                ctx.draw(Text("\(Int(v))").font(Theme.mono(10)).foregroundStyle(c), at: CGPoint(x: padL + w + 6, y: y(v)), anchor: .leading)
            }
            for t in ticks where x(t.t) > padL + 14 && x(t.t) < padL + w - 14 {
                ctx.draw(Text(t.label).font(Theme.mono(10)).foregroundStyle(Theme.ink2), at: CGPoint(x: x(t.t), y: size.height - 2), anchor: .bottom)
            }
            for p in other { ctx.stroke(Path(ellipseIn: CGRect(x: x(p.0) - 1.7, y: y(p.1) - 1.7, width: 3.4, height: 3.4)), with: .color(Theme.ink3), lineWidth: 1) }
            for p in points { ctx.fill(Path(ellipseIn: CGRect(x: x(p.0) - 2.5, y: y(p.1) - 2.5, width: 5, height: 5)), with: .color(Ink.now(p.1))) }
            // Nummern dorthin, wo sie am wenigsten Punkte und keine andere Nummer verdecken.
            var placed: [CGPoint] = []
            let dots = (points + other).map { CGPoint(x: x($0.0), y: y($0.1)) }
            for (i, m) in marks.enumerated() {
                let at = CGPoint(x: min(max(x(m.0), padL + 9), padL + w - 9), y: y(m.1))
                var c = at, best = CGFloat.infinity
                let steps: [CGFloat] = [-17, 17, -28, 28, -40, 40]
                for dy in steps where at.y + dy >= 9 && at.y + dy <= padT + h - 6 {
                    let q = CGPoint(x: at.x, y: at.y + dy)
                    let hidden = dots.filter { hypot($0.x - q.x, $0.y - q.y) < 11 }.count
                    let clash = placed.contains { hypot($0.x - q.x, $0.y - q.y) < 19 }
                    let cost = CGFloat(hidden) + (clash ? 100 : 0) + abs(dy) / 100
                    if cost < best { best = cost; c = q }
                }
                placed.append(c)
                var l = Path(); l.move(to: at); l.addLine(to: c)
                ctx.stroke(l, with: .color(Theme.ink.opacity(0.4)), lineWidth: 1)
                ctx.fill(Path(ellipseIn: CGRect(x: c.x - 8.5, y: c.y - 8.5, width: 17, height: 17)), with: .color(Theme.ink))
                ctx.draw(Text("\(i + 1)").font(.system(size: 11, weight: .bold)).foregroundStyle(Theme.learn), at: c)
            }
        }
    }
}
