import AVFoundation
import os
import RealityKit
import SwiftUI

// Knopf im Glas unten auf „Jetzt“ und die Aufnahme darüber. Halten startet sofort, Loslassen führt direkt zum Ergebnis.
struct MealRecorder: View {
    @Environment(Model.self) private var model
    @Environment(UI.self) private var ui
    let inset: EdgeInsets
    @State private var capture: Capture?
    @State private var phase = RecButton.Phase.idle
    @State private var mode = Capture.Mode.video
    @State private var center = CGPoint.zero
    @State private var starts = 0
    @State private var done = 0

    var body: some View {
        ZStack {
            if let capture { CaptureLayer(capture: capture, from: center).transition(.opacity) }
            VStack(spacing: 8) {
                RecordControl(phase: phase, level: capture?.listener.level ?? 0, progress: capture?.progress ?? 0, mode: $mode, begin: begin, end: end)
                    .onGeometryChange(for: CGPoint.self) { p in let f = p.frame(in: .global); return CGPoint(x: f.midX, y: f.midY) } action: { center = $0 }
                Text("Halten: Video und Ton · nach links ziehen: nur Ton").font(.system(size: 12)).foregroundStyle(Theme.ink3)
                    .opacity(capture == nil ? 1 : 0)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
            .padding(.bottom, max(inset.bottom, 14) + 26)
        }
        .onChange(of: mode) { _, m in capture?.mode = m }
        .sensoryFeedback(.impact(weight: .medium), trigger: starts)
        .sensoryFeedback(.success, trigger: done)
    }

    private func begin() {
        guard Listener.allowed, AVCaptureDevice.authorizationStatus(for: .video) == .authorized else {
            Task {
                let ok = await Listener.ask()
                let cam = await AVCaptureDevice.requestAccess(for: .video)
                ui.say(ok ? (cam ? "Erlaubt. Jetzt halten zum Aufnehmen" : "Ohne Kamera: nach links ziehen für nur Ton") : "Mikrofon und Spracherkennung in den iOS-Einstellungen erlauben")
            }
            return
        }
        let c = Capture()
        let m = model
        c.lookup = { [weak m] code in await m?.meals.barcode(code) }
        c.mode = mode
        c.start()
        starts += 1
        phase = .live
        ui.capturing = true
        withAnimation(.easeOut(duration: 0.2)) { capture = c }
    }

    private func end(_ held: Bool) {
        guard let c = capture else { mode = .video; return }
        guard held else {
            Task { _ = await c.stop() }
            close()
            ui.say("Halten zum Aufnehmen")
            return
        }
        phase = .done
        done += 1
        Task {
            let text = await c.stop()
            model.meals.begin()
            model.meals.time = c.started
            model.meals.plateCm = c.plateCm
            close()
            ui.open(.mealResult)
            await model.meals.assign(text: text, images: c.keyframes, found: c.found)
        }
    }

    private func close() {
        withAnimation(.easeIn(duration: 0.22)) { capture = nil }
        phase = .idle
        mode = .video
        ui.capturing = false
    }
}

// Ergebnis: Bestandteile mit Gramm und Herkunft, − und +, „Etwas ergänzen“, Summen mit Spanne und FPE. Eintragen speichert und schreibt Health.
struct MealResult: View {
    @Environment(Model.self) private var model
    @Environment(UI.self) private var ui
    @AppStorage("mealSpan") private var span = true
    @State private var query = ""
    @State private var hits: [Food] = []
    @State private var searching = false

    var body: some View {
        @Bindable var m = model.meals
        Fitting {
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Text(MealResult.part(m.time).uppercased()).font(Theme.mono(10)).tracking(1.6).foregroundStyle(Theme.ink3)
                    Spacer()
                    DatePicker("Zeit", selection: $m.time, in: ...Date.now.addingTimeInterval(3600), displayedComponents: [.hourAndMinute]).labelsHidden()
                }
                TextField("Name", text: $m.name, prompt: Text("Mahlzeit"))
                    .font(.system(size: 22, weight: .heavy)).kerning(-0.6).padding(.top, 4)
                totals(m).padding(.top, 12)
                if m.assigning {
                    HStack(spacing: 8) { ProgressView(); Text("Haze ordnet zu …").font(.subheadline).foregroundStyle(Theme.ink2) }.padding(.top, 14)
                }
                if let n = m.note { Text(n).font(.caption).foregroundStyle(Theme.high).padding(.top, 10) }
                VStack(spacing: 0) {
                    ForEach(m.draft) { i in
                        row(i)
                        Divider().opacity(0.5)
                    }
                    add
                }
                .background(Theme.card, in: .rect(cornerRadius: 16))
                .padding(.top, 14)
                .animation(Theme.spring, value: m.draft.map(\.id))
                HStack(spacing: 6) {
                    FolioIcon(icon: .drop, size: 12, color: Theme.ink3)
                    Text("Bolus aus der Pumpe wird zugeordnet, sobald er da ist").font(.caption).foregroundStyle(Theme.ink3)
                }
                .padding(.top, 12)
                Button {
                    Task {
                        await m.save()
                        ui.close()
                        ui.say("Mahlzeit eingetragen")
                    }
                } label: {
                    HStack(spacing: 8) { FolioIcon(icon: .check, size: 18, color: Theme.paper); Text("Eintragen") }
                        .font(.system(size: 16, weight: .bold)).foregroundStyle(Theme.paper)
                        .frame(maxWidth: .infinity, minHeight: 50).background(Theme.ink, in: .rect(cornerRadius: 16))
                }
                .buttonStyle(Press(feel: .primary))
                .disabled(m.draft.isEmpty || m.assigning)
                .opacity(m.draft.isEmpty || m.assigning ? 0.5 : 1)
                .padding(.top, 14)
                Text("Nährwerte: Bundeslebensmittelschlüssel 4.0 (Max Rubner-Institut) und Open Food Facts (ODbL). KH, Fett, Eiweiß und kcal gehen nach Health, FPE bleibt in Haze. Haze sagt nichts zum Insulin.")
                    .font(.caption).foregroundStyle(Theme.ink3).padding(.top, 10)
            }
            .padding(.horizontal, 20)
        }
    }

    static func part(_ d: Date) -> String {
        let h = Calendar.current.component(.hour, from: d)
        let p = h < 10 ? "Frühstück" : h < 15 ? "Mittagessen" : h < 18 ? "Zwischendurch" : "Abendessen"
        return "\(d.formatted(date: .omitted, time: .shortened)) · \(p)"
    }

    private func totals(_ m: Meals) -> some View {
        let t = m.total
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text("Kohlenhydrate").font(.system(size: 15)).foregroundStyle(Theme.ink2)
                Spacer()
                Text("\(t.kh.whole) g").font(.system(size: 30, weight: .heavy)).kerning(-1).monospacedDigit().contentTransition(.numericText(value: t.kh))
            }
            if span && t.hi > t.lo {
                SpanBar(lo: t.lo, mid: t.kh, hi: t.hi)
                Text("Spanne \(t.lo.whole)–\(t.hi.whole) g (Annahme je Herkunft, nicht gemessen)").font(.caption).foregroundStyle(Theme.ink3)
            }
            HStack(spacing: 18) {
                macro("Fett", "\(t.f.whole) g", Theme.high)
                macro("Eiweiß", "\(t.ew.whole) g", Tone.sick)
                macro("kcal", t.kcal.whole, Theme.ink2)
                Spacer()
            }
            HStack {
                Text("Fett-Protein-Einheiten").font(.system(size: 14)).foregroundStyle(Theme.ink2)
                Spacer()
                Text("\(t.fpe.oneDecimal) FPE").font(Theme.mono(14, .medium))
            }
        }
        .padding(14)
        .background(Theme.card, in: .rect(cornerRadius: 18))
        .animation(Theme.spring, value: t)
    }

    private func macro(_ label: String, _ v: String, _ c: Color) -> some View {
        HStack(spacing: 6) {
            Circle().fill(c).frame(width: 7, height: 7)
            Text(label).font(.system(size: 13)).foregroundStyle(Theme.ink2)
            Text(v).font(.system(size: 14, weight: .semibold)).monospacedDigit()
        }
    }

    private func row(_ i: MealItem) -> some View {
        let step = i.menge < 50 ? 5.0 : i.menge < 200 ? 10 : 25
        return HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text(i.name).font(.system(size: 15, weight: .semibold)).lineLimit(1)
                HStack(spacing: 5) {
                    Text(i.srcLabel.uppercased()).font(Theme.mono(9.5)).foregroundStyle(Theme.ink2)
                        .padding(.horizontal, 6).padding(.vertical, 2).background(Theme.sink, in: .rect(cornerRadius: 6))
                    if i.food == nil { Text("nicht im BLS").font(.caption2).foregroundStyle(Theme.high) }
                }
            }
            Spacer(minLength: 4)
            HStack(spacing: 0) {
                Button { model.meals.step(i.id, by: -step) } label: { Text("−").frame(width: 30, height: 30) }
                Text("\(i.menge.whole) \(i.einheit)").font(.system(size: 14, weight: .semibold)).monospacedDigit().frame(minWidth: 54)
                Button { model.meals.step(i.id, by: step) } label: { Text("+").frame(width: 30, height: 30) }
            }
            .font(.system(size: 17)).foregroundStyle(Theme.ink2)
            .background(Theme.sink, in: .rect(cornerRadius: 10))
            .buttonStyle(Press())
            Text("\(i.kh.whole) g").font(Theme.mono(13, .medium)).frame(width: 46, alignment: .trailing)
        }
        .padding(.horizontal, 14).frame(minHeight: 58)
        .contextMenu { Button("Entfernen", systemImage: "trash", role: .destructive) { model.meals.remove(i.id) } }
        .accessibilityElement(children: .combine)
        .accessibilityAction(named: "Entfernen") { model.meals.remove(i.id) }
    }

    @ViewBuilder private var add: some View {
        if searching {
            VStack(spacing: 0) {
                TextField("Lebensmittel suchen", text: $query).textInputAutocapitalization(.sentences).autocorrectionDisabled()
                    .padding(.horizontal, 14).frame(minHeight: 50)
                    .task(id: query) {
                        try? await Task.sleep(for: .milliseconds(200))
                        hits = query.count < 2 ? [] : await model.meals.search(query)
                    }
                ForEach(hits, id: \.code) { f in
                    Button {
                        model.meals.add(f)
                        query = ""; hits = []; searching = false
                    } label: {
                        HStack {
                            Text(f.name).font(.system(size: 14)).lineLimit(1)
                            Spacer()
                            Text("\((f.kh ?? 0).whole) g KH / 100 g").font(Theme.mono(11)).foregroundStyle(Theme.ink3)
                        }
                        .padding(.horizontal, 14).frame(minHeight: 44).contentShape(.rect)
                    }
                    .buttonStyle(RowPress())
                    .foregroundStyle(Theme.ink)
                }
            }
        } else {
            Button { withAnimation(Theme.spring) { searching = true } } label: {
                HStack(spacing: 8) {
                    FolioIcon(icon: .plus, size: 18, color: Theme.range)
                    Text("Etwas ergänzen").font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.range)
                    Spacer()
                }
                .padding(.horizontal, 14).frame(minHeight: 52).contentShape(.rect)
            }
            .buttonStyle(RowPress())
        }
    }
}

// Spanne als Balken: Bereich lo–hi, Punkt bei der Schätzung.
struct SpanBar: View {
    let lo: Double, mid: Double, hi: Double
    var body: some View {
        GeometryReader { g in
            let top = max(hi * 1.15, 1), x = { (v: Double) in g.size.width * v / top }
            ZStack(alignment: .leading) {
                Capsule().fill(Theme.sink)
                Capsule().fill(Theme.range.opacity(0.35)).frame(width: max(4, x(hi) - x(lo))).offset(x: x(lo))
                Circle().fill(Theme.range).frame(width: 10, height: 10).offset(x: x(mid) - 5)
            }
        }
        .frame(height: 10)
        .accessibilityHidden(true)
    }
}

// Mahlzeiten der letzten 24 Stunden als Zeilen unter dem Verlauf auf „Jetzt“.
struct MealRows: View {
    @Environment(Model.self) private var model
    @Environment(UI.self) private var ui

    var body: some View {
        let recent = model.meals.list.filter { $0.date > .now.addingTimeInterval(-24 * 3600) }.prefix(4)
        if !recent.isEmpty {
            Head(label: "Mahlzeiten") { EmptyView() }
            VStack(spacing: 0) {
                ForEach(Array(recent)) { m in
                    Button { ui.open(.meal(m.id)) } label: { MealLine(meal: m).contentShape(.rect) }
                        .buttonStyle(RowPress())
                        .foregroundStyle(Theme.ink)
                    if m.id != recent.last?.id { Divider().padding(.leading, 59) }
                }
            }
            .background(Theme.card, in: .rect(cornerRadius: 18))
        }
    }
}

struct MealLine: View {
    let meal: MealSummary
    var body: some View {
        HStack(spacing: 11) {
            FolioIcon(icon: .fork, size: 18, color: Theme.ink)
                .frame(width: 34, height: 34).background(Theme.sink, in: .rect(cornerRadius: 10))
            VStack(alignment: .leading, spacing: 2) {
                Text(meal.name).font(.system(size: 15, weight: .semibold)).lineLimit(1)
                Text(MealLine.sub(meal)).font(.system(size: 12)).foregroundStyle(Theme.ink2)
            }
            Spacer()
            FolioIcon(icon: .chev, size: 14, color: Theme.ink3)
        }
        .padding(.horizontal, 14).frame(minHeight: 58)
    }

    static func sub(_ m: MealSummary) -> String {
        var s = [m.date.formatted(date: .omitted, time: .shortened)]
        if let kh = m.kh { s.append("KH \(kh.whole) g") }
        if let b = m.bolus { s.append("\(b.insulin.oneDecimal) E") }
        if m.source == "pump" { s.append("Pumpe") }
        return s.joined(separator: " · ")
    }
}

// Mahlzeit im Verlauf: Glukose ab 30 min vorher, Gabel = Essen, Tropfen = Bolus, Aufnahme-Schema, Mittel ähnlicher Mahlzeiten, Kacheln.
struct MealPanel: View {
    @Environment(Model.self) private var model
    @Environment(UI.self) private var ui
    let id: String
    @State private var hours = 3
    @State private var detail: MealDetail?

    var body: some View {
        Fitting {
            VStack(alignment: .leading, spacing: 0) {
                if let d = detail {
                    Text(MealPanel.day(d.meal.date).uppercased()).font(Theme.mono(10)).tracking(1.6).foregroundStyle(Theme.ink3)
                    Text(d.meal.name).font(.system(size: 22, weight: .heavy)).kerning(-0.6).padding(.top, 4)
                    chips(d).padding(.top, 8)
                    MealChart(detail: d).frame(height: 206).padding(.horizontal, 8).padding(.vertical, 6)
                        .background(Theme.card, in: .rect(cornerRadius: 22)).padding(.top, 12)
                    Seg(options: [("2 Std", 2), ("3", 3), ("4", 4)], value: $hours).frame(maxWidth: .infinity).padding(.top, 11)
                    legend(d).padding(.top, 10)
                    tiles(d).padding(.top, 14)
                    if let l = model.meals.loggedMeal(id) { parts(l) }
                    Text("Kurven: Aufnahme ins Blut als Schema zum Verstehen (Gamma-Form wie in Daedalos), keine Messung. Haze zeigt nur, was war.")
                        .font(.caption).foregroundStyle(Theme.ink3).padding(.top, 14)
                } else {
                    ProgressView().frame(maxWidth: .infinity, minHeight: 200)
                }
            }
            .padding(.horizontal, 20)
        }
        .task(id: hours) { detail = await model.meals.detail(id, hours: hours) }
    }

    static func day(_ d: Date) -> String {
        let c = Calendar.current, t = d.formatted(date: .omitted, time: .shortened)
        return c.isDateInToday(d) ? "Heute · \(t)" : c.isDateInYesterday(d) ? "Gestern · \(t)" : d.formatted(.dateTime.weekday(.wide).day().month()) + " · \(t)"
    }

    private func chips(_ d: MealDetail) -> some View {
        let m = d.meal
        return HStack(spacing: 6) {
            if let kh = m.kh { chip("KH", "\(kh.whole) g", Theme.range) }
            if let f = m.f { chip("F", f.whole, Theme.high) }
            if let e = m.ew { chip("E", e.whole, Tone.sick) }
            if let b = m.bolus {
                HStack(spacing: 4) {
                    FolioIcon(icon: .drop, size: 11, color: Theme.range)
                    Text("\(b.insulin.oneDecimal) E · \(b.time.clock)").font(Theme.mono(11.5))
                }
                .padding(.horizontal, 9).padding(.vertical, 5).background(Theme.sink, in: .rect(cornerRadius: 10))
            }
        }
    }

    private func chip(_ l: String, _ v: String, _ c: Color) -> some View {
        HStack(spacing: 4) {
            Circle().fill(c).frame(width: 7, height: 7)
            Text(l).font(Theme.mono(11)).foregroundStyle(Theme.ink2)
            Text(v).font(.system(size: 13, weight: .semibold)).monospacedDigit()
        }
        .padding(.horizontal, 9).padding(.vertical, 5).background(Theme.sink, in: .rect(cornerRadius: 10))
    }

    private func legend(_ d: MealDetail) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 12) {
                key(Theme.range, "KH"); key(Tone.sick, "Eiweiß"); key(Theme.high, "Fett")
                Text("Aufnahme, Schema").font(.caption2).foregroundStyle(Theme.ink3)
            }
            HStack(spacing: 6) {
                Circle().strokeBorder(Theme.ink3, lineWidth: 1.2).frame(width: 8, height: 8)
                Text(d.similar.n >= 2 ? "Mittel aus \(d.similar.n) ähnlichen Mahlzeiten (\(d.similar.names.joined(separator: ", ")))" : "Noch keine zwei ähnlichen Mahlzeiten mit Glukose")
                    .font(.caption).foregroundStyle(Theme.ink2)
            }
        }
    }

    private func key(_ c: Color, _ t: String) -> some View {
        HStack(spacing: 4) { RoundedRectangle(cornerRadius: 2).fill(c.opacity(0.5)).frame(width: 12, height: 7); Text(t).font(.caption2).foregroundStyle(Theme.ink2) }
    }

    private func tiles(_ d: MealDetail) -> some View {
        let t = d.tiles, hm = { (m: Double) in let i = Int(m); return "\(i / 60):\(String(format: "%02d", i % 60))" }
        return LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible())], spacing: 8) {
            tile("Anstieg", t.rise.map { ($0 >= 0 ? "+" : "−") + abs($0).whole } ?? "–", "mg/dL ab dem Essen")
            tile("Spitze", t.peak.map { $0.value.whole } ?? "–", t.peak.map { "nach \(hm($0.after))" } ?? "keine Werte", t.peak.map { Ink.now($0.value) })
            if let l = t.late {
                tile("Später Anstieg", l.value.whole, "nach \(hm(l.after))", Ink.now(l.value))
            } else {
                tile("Später Anstieg", "–", hours < 3 ? "erst ab 3 Std zu sehen" : "keiner im Fenster")
            }
            tile("Im Ziel", t.inRange.map { "\($0.whole) %" } ?? "–", "in \(hours) Std")
        }
    }

    private func tile(_ l: String, _ v: String, _ s: String, _ c: Color? = nil) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(l.uppercased()).font(Theme.mono(10)).tracking(1).foregroundStyle(Theme.ink3)
            Spacer(minLength: 6)
            Text(v).font(.system(size: 26, weight: .heavy)).kerning(-0.8).monospacedDigit().foregroundStyle(c ?? Theme.ink)
            Text(s).font(.caption).foregroundStyle(Theme.ink2)
        }
        .frame(maxWidth: .infinity, minHeight: 96, alignment: .leading)
        .padding(.horizontal, 13).padding(.vertical, 12)
        .background(Theme.card, in: .rect(cornerRadius: 18))
    }

    private func parts(_ l: LoggedMeal) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Head(label: "Bestandteile") { Text("\(l.total.fpe.oneDecimal) FPE").font(Theme.mono(11)).foregroundStyle(Theme.ink2) }
            VStack(spacing: 0) {
                ForEach(l.items) { i in
                    HStack {
                        Text(i.name).font(.system(size: 14)).lineLimit(1)
                        Spacer()
                        Text("\(i.menge.whole) \(i.einheit)").font(.system(size: 13)).foregroundStyle(Theme.ink2).monospacedDigit()
                        Text("\(i.kh.whole) g").font(Theme.mono(12)).frame(width: 46, alignment: .trailing)
                    }
                    .padding(.horizontal, 14).frame(minHeight: 44)
                }
            }
            .background(Theme.card, in: .rect(cornerRadius: 16))
            Button(role: .destructive) {
                Task { await model.meals.delete(l.id); ui.close(); ui.say("Mahlzeit gelöscht") }
            } label: {
                Text("Löschen").font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.low).frame(maxWidth: .infinity, minHeight: 46)
            }
            .buttonStyle(Press(feel: .danger))
            .padding(.top, 8)
        }
    }
}

// Graph wie auf „Jetzt“ (Bereich 70–180, Punkte in der Wertfarbe), linear 50–250 mg/dL; darunter das Aufnahme-Schema.
struct MealChart: View {
    let detail: MealDetail

    var body: some View {
        Canvas { ctx, size in draw(ctx, size) } symbols: {
            FolioIcon(icon: .fork, size: 16, color: Theme.ink).tag("fork")
            FolioIcon(icon: .drop, size: 13, color: Theme.range).tag("drop")
            FolioIcon(icon: .drop, size: 10, color: Theme.ink3).tag("auto")
        }
        .accessibilityElement()
        .accessibilityLabel("Glukose ab 30 Minuten vor dem Essen bis \(Int(detail.hours)) Stunden danach")
    }

    private func draw(_ ctx: GraphicsContext, _ size: CGSize) {
        let padL: CGFloat = 6, padR: CGFloat = 30, padT: CGFloat = 24, padB: CGFloat = 20
        let t0 = detail.meal.time - 30 * 60_000, t1 = detail.meal.time + detail.hours * 3_600_000
        let w = size.width - padL - padR, h = size.height - padT - padB
        let x = { (t: Double) -> CGFloat in padL + CGFloat((t - t0) / (t1 - t0)) * w }
        let y = { (v: Double) -> CGFloat in padT + h * CGFloat(1 - (min(max(v, 50), 250) - 50) / 200) }

        ctx.fill(Path(CGRect(x: padL, y: y(180), width: w, height: y(70) - y(180))), with: .color(Theme.ink.opacity(0.06)))
        for (v, c, o) in [(70.0, Theme.low, 0.9), (180.0, Theme.high, 0.78)] {
            var p = Path(); p.move(to: CGPoint(x: padL, y: y(v))); p.addLine(to: CGPoint(x: padL + w, y: y(v)))
            ctx.stroke(p, with: .color(c.opacity(o)), lineWidth: 1.2)
            ctx.draw(Text("\(Int(v))").font(Theme.mono(10, .medium)).foregroundStyle(c.opacity(o)), at: CGPoint(x: padL + w + 8, y: y(v)), anchor: .leading)
        }

        // Aufnahme-Schema als Flächen am Boden, gemeinsam skaliert (höchste Rate = 42 % der Höhe).
        let top = max(1, detail.curves.flatMap { $0.dropFirst() }.max() ?? 1), base = padT + h
        for (k, c) in [(1, Theme.range), (2, Tone.sick), (3, Theme.high)] {
            let pts = detail.curves.filter { $0.count == 4 }
            guard pts.contains(where: { $0[k] > 0 }) else { continue }
            var a = Path()
            a.move(to: CGPoint(x: x(pts[0][0]), y: base))
            for p in pts { a.addLine(to: CGPoint(x: x(p[0]), y: base - CGFloat(p[k] / top) * h * 0.42)) }
            a.addLine(to: CGPoint(x: x(pts[pts.count - 1][0]), y: base))
            a.closeSubpath()
            ctx.fill(a, with: .color(c.opacity(0.16)))
            ctx.stroke(a, with: .color(c.opacity(0.55)), lineWidth: 1.2)
        }

        for p in detail.similar.points where p.count == 2 {
            ctx.stroke(Path(ellipseIn: CGRect(x: x(p[0]) - 2.6, y: y(p[1]) - 2.6, width: 5.2, height: 5.2)), with: .color(Theme.ink3.opacity(0.8)), lineWidth: 1.1)
        }
        for p in detail.points where p.count == 2 {
            ctx.fill(Path(ellipseIn: CGRect(x: x(p[0]) - 2.5, y: y(p[1]) - 2.5, width: 5, height: 5)), with: .color(Ink.now(p[1])))
        }

        // Gabel = Essen, Tropfen = Bolus (klein und grau: automatische Korrektur).
        var rule = Path(); rule.move(to: CGPoint(x: x(detail.meal.time), y: padT - 4)); rule.addLine(to: CGPoint(x: x(detail.meal.time), y: base))
        ctx.stroke(rule, with: .color(Theme.ink.opacity(0.25)), style: StrokeStyle(lineWidth: 1, dash: [2, 3]))
        if let s = ctx.resolveSymbol(id: "fork") { ctx.draw(s, at: CGPoint(x: x(detail.meal.time), y: 10)) }
        for b in detail.boluses {
            if let s = ctx.resolveSymbol(id: b.auto ? "auto" : "drop") { ctx.draw(s, at: CGPoint(x: x(b.time), y: b.auto ? 9 : 10)) }
        }

        for hh in stride(from: 0.0, through: detail.hours, by: 1) {
            let px = x(detail.meal.time + hh * 3_600_000)
            let label = hh == 0 ? detail.meal.time.clock : "+\(Int(hh)) h"
            ctx.draw(Text(label).font(Theme.mono(10)).foregroundStyle(Theme.ink.opacity(0.55)), at: CGPoint(x: min(px, padL + w - 14), y: size.height - 5), anchor: .bottom)
        }
    }
}

// Einstellungen › Mahlzeit: Spanne, Zuordnung (Apple auf dem Gerät oder eigener Schlüssel), Gerätefähigkeiten, Quellen.
struct MealSettings: View {
    let back: () -> Void
    @AppStorage("mealSpan") private var span = true
    @State private var key = ""
    @State private var saved = ApiKey.load() != nil
    @State private var note: String?
    private static let log = Logger(subsystem: "de.nojo.haze", category: "meal")

    var body: some View {
        Fitting {
            VStack(alignment: .leading, spacing: 0) {
                Button(action: back) {
                    Label("Einstellungen", systemImage: "chevron.left").font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.ink2)
                }
                .buttonStyle(Press())
                Text("Mahlzeit").font(.system(size: 22, weight: .heavy)).kerning(-0.6).padding(.top, 10)
                head("ANZEIGE")
                line("Spanne der KH zeigen") { Toggle("Spanne", isOn: $span).labelsHidden() }
                cap("Die Spanne folgt festen Annahmen je Herkunft (Barcode ±5 %, gesagt ±10 %, Video ±20 %), gemessen ist sie nicht.")
                head("ZUORDNEN")
                line("Apple Intelligence") { Text(Assistant.onDevice ? "bereit" : "nicht verfügbar").font(Theme.mono(11)).foregroundStyle(Theme.ink2) }
                cap("Das Modell auf dem iPhone ordnet das Gesagte zu, ohne dass etwas das Gerät verlässt. Bilder nimmt es erst ab iOS 27.")
                if saved {
                    line("Eigener Claude-Schlüssel") {
                        Button("Löschen", role: .destructive) { ApiKey.delete(); saved = false }.font(.system(size: 14, weight: .semibold))
                    }
                } else {
                    VStack(spacing: 8) {
                        SecureField("Eigener Claude-Schlüssel", text: $key).textInputAutocapitalization(.never).autocorrectionDisabled()
                            .padding(.horizontal, 15).frame(minHeight: 46).background(Theme.card, in: .rect(cornerRadius: 15))
                        if !key.isEmpty {
                            PrimaryButton(title: "Im Schlüsselbund sichern") {
                                do { try ApiKey.save(key.trimmingCharacters(in: .whitespacesAndNewlines)); key = ""; saved = true } catch { note = error.localizedDescription }
                            }
                        }
                    }
                    .padding(.top, 8)
                }
                if let note { Text(note).font(.caption).foregroundStyle(Theme.high).padding(.top, 6) }
                cap("Nur für die Bilder der Aufnahme (und wenn Apple Intelligence fehlt). Der Schlüssel bleibt im Schlüsselbund dieses iPhones, nur entsperrt lesbar, ohne iCloud. Zu Anthropic gehen nur Bilder ohne Metadaten, das Gesagte und der Tellerdurchmesser, keine Glukose-, Bolus- oder Diagnosedaten. Kosten laufen über dein eigenes Konto; dort eine Budgetgrenze setzen.")
                head("DIESES IPHONE")
                line("Object Capture") { Text(ObjectCaptureSession.isSupported ? "ja" : "nein").font(Theme.mono(11)).foregroundStyle(Theme.ink2) }
                line("Photogrammetrie") { Text(PhotogrammetrySession.isSupported ? "ja" : "nein").font(Theme.mono(11)).foregroundStyle(Theme.ink2) }
                cap("Für später (Volumen aus Tiefe und Posen): Apples Rekonstruktion läuft laut Entwicklerberichten nur auf Pro-Modellen. Hier steht, was dieses Gerät meldet.")
                head("QUELLEN")
                cap("Nährwerte: Max Rubner-Institut (2025), Bundeslebensmittelschlüssel (BLS) 4.0, kostenfrei nutzbar mit Quellenangabe. Barcodes: Open Food Facts, Daten unter ODbL. Aufnahme-Kurven: Schema wie in Daedalos, keine Messung.")
                cap("Haze schätzt Lebensmittel und Mengen und zeigt den Verlauf. Es nennt keine Dosis, gibt keine Hinweise zum Insulin und gibt nichts an Pumpe oder Bolusrechner weiter.")
            }
            .padding(.horizontal, 20)
        }
        .onAppear {
            Self.log.info("ObjectCaptureSession.isSupported=\(ObjectCaptureSession.isSupported, privacy: .public) PhotogrammetrySession.isSupported=\(PhotogrammetrySession.isSupported, privacy: .public)")
        }
    }

    private func head(_ s: String) -> some View { Text(s).font(Theme.mono(10)).tracking(1.6).foregroundStyle(Theme.ink3).padding(.horizontal, 2).padding(.top, 18) }
    private func cap(_ s: String) -> some View { Text(s).font(.caption).foregroundStyle(Theme.ink3).padding(.top, 6).padding(.horizontal, 2) }
    private func line<C: View>(_ t: String, @ViewBuilder _ c: () -> C) -> some View {
        HStack { Text(t).font(.system(size: 15)); Spacer(); c() }
            .padding(.horizontal, 15).padding(.vertical, 11).background(Theme.card, in: .rect(cornerRadius: 15)).padding(.top, 8)
    }
}
