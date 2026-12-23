import AVFoundation
import os
import RealityKit
import SwiftUI

// Glas-Leiste unten auf „Jetzt“ (Runde 5): großer Aufnahmeknopf (Video + Ton, nach links ziehen = nur Ton) und rechts das Mikro
// fürs Diktat. Halten startet sofort, Loslassen führt in beiden Fällen direkt zum Ergebnis.
struct MealRecorder: View {
    @Environment(Model.self) private var model
    @Environment(UI.self) private var ui
    let inset: EdgeInsets
    @State private var capture: Capture?
    @State private var phase = RecButton.Phase.idle
    @State private var mode = Capture.Mode.video
    @State private var center = CGPoint.zero
    @State private var dictation: Capture?
    @State private var mic = MicControl.Phase.idle
    @State private var locked = false
    @State private var pull = 0.0
    @State private var locks = 0
    @State private var full = false
    @State private var starts = 0
    @State private var done = 0
    // Zurück aus dem Ergebnis (Runde 10): Kamera läuft gleich eingerastet, das Bisherige bleibt und wird ergänzt.
    @State private var kept: (items: [MealItem], editing: String?, name: String)?

    var body: some View {
        let idle = capture == nil && dictation == nil
        ZStack {
            // Knopf und Mikro schweben frei (Runde 7, ohne Kapsel): die Seite blendet darunter sanft aus, damit beide lesbar bleiben.
            if idle {
                LinearGradient(stops: [.init(color: Theme.paper.opacity(0), location: 0), .init(color: Theme.paper.opacity(0.86), location: 0.55), .init(color: Theme.paper.opacity(0.92), location: 1)],
                               startPoint: .top, endPoint: .bottom)
                    .frame(height: 190 + max(inset.bottom, 14))
                    .frame(maxHeight: .infinity, alignment: .bottom)
                    .ignoresSafeArea()
                    .allowsHitTesting(false)
                    .transition(.opacity)
            }
            if let capture { CaptureLayer(capture: capture, from: center, locked: locked).transition(.opacity) }
            if let d = dictation {
                Color.black.opacity(0.55).ignoresSafeArea().transition(.opacity)
                DictationCard(capture: d, locked: mic == .locked, full: full, inset: inset).transition(.move(edge: .bottom))
            }
            VStack(spacing: 8) {
                HStack(spacing: 12) {
                    RecordControl(phase: phase, listener: capture?.listener, progress: mode == .video ? capture?.progress ?? 0 : 0, locked: locked, pull: $pull,
                                  begin: begin, lock: { if !locked { locked = true; locks += 1 } }, end: end)
                        .onGeometryChange(for: CGPoint.self) { p in let f = p.frame(in: .global); return CGPoint(x: f.midX, y: f.midY) } action: { center = $0 }
                        .opacity(dictation == nil ? 1 : 0).allowsHitTesting(dictation == nil)
                    MicControl(state: mic, begin: beginMic, lock: { if mic == .hold { mic = .locked } }, end: endMic, finish: finishMic)
                        .opacity(capture == nil && !full ? 1 : 0).allowsHitTesting(capture == nil)
                        // Während der Aufnahme rutscht das Mikro nach außen und wird zum Ziel zum Einrasten, danach zum Umschalter.
                        .overlay {
                            if capture != nil && phase != .done {
                                LockTarget(locked: locked, pull: pull, mode: $mode).offset(x: 12).transition(.offset(x: -12).combined(with: .opacity))
                            }
                        }
                }
                .padding(7)
                .shadow(color: .black.opacity(idle ? 0.45 : 0), radius: 14, y: 6)
                Text("Halten: Aufnahme · zum Mikro ziehen: einrasten").font(.system(size: 12)).foregroundStyle(Theme.ink3)
                    .opacity(idle ? 1 : 0)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
            .padding(.bottom, max(inset.bottom, 14) + 26)
        }
        .animation(.spring(duration: 0.38, bounce: 0), value: dictation != nil)
        .animation(.spring(duration: 0.5, bounce: 0), value: full)
        .onChange(of: mode) { _, m in capture?.mode = m }
        .onChange(of: ui.recapture) { _, _ in
            // Ohne Kamera-Erlaubnis bleibt das Ergebnis, wie es ist.
            guard Capture.allowed else { ui.open(.mealResult); return }
            let k = model.meals.again()
            kept = k
            begin(fresh: false)
            if capture != nil { locked = true }
        }
        .sensoryFeedback(.impact(weight: .medium), trigger: starts)
        .sensoryFeedback(.success, trigger: done)
        .sensoryFeedback(.impact(weight: .heavy), trigger: locks)
        .animation(Theme.spring, value: capture != nil)
    }

    // MARK: Video und Ton

    private func begin() { begin(fresh: true) }

    private func begin(fresh: Bool) {
        if fresh { kept = nil }
        guard Capture.allowed else {
            Task {
                let ok = await Listener.ask()
                let cam = await AVCaptureDevice.requestAccess(for: .video)
                ui.say(ok ? (cam ? "Erlaubt. Jetzt halten zum Aufnehmen" : "Ohne Kamera: Mikro rechts halten") : "Mikrofon und Spracherkennung in den iOS-Einstellungen erlauben")
            }
            return
        }
        if fresh { model.meals.begin() }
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
        // Ergebnis gleich öffnen („Haze ordnet zu“); das letzte Wort der Erkennung kommt währenddessen (bis 2 s).
        model.meals.time = c.started
        model.meals.plateCm = c.plateCm
        model.meals.prepare(said: c.listener.text)
        let k = kept
        kept = nil
        if let k { model.meals.resume(editing: k.editing, name: k.name) }
        Task {
            try? await Task.sleep(for: .milliseconds(260))
            close()
            ui.open(.mealResult)
            let parts = await c.stop()
            await model.meals.assign(said: parts, shots: c.shots, found: c.found, kept: k?.items ?? [], missed: c.missed, label: c.label, labelCode: c.labelCode,
                                     speech: c.listener.engineName)
        }
    }

    private func close() {
        withAnimation(.easeIn(duration: 0.22)) { capture = nil }
        phase = .idle
        mode = .video
        locked = false
        pull = 0
        ui.capturing = false
    }

    // MARK: Diktat (Mikro rechts)

    private func beginMic() {
        guard Listener.allowed else {
            Task { ui.say(await Listener.ask() ? "Erlaubt. Jetzt Mikro halten" : "Mikrofon und Spracherkennung in den iOS-Einstellungen erlauben") }
            return
        }
        model.meals.begin()
        let c = Capture()
        c.mode = .ton
        c.start(video: false)
        starts += 1
        mic = .hold
        ui.capturing = true
        dictation = c
    }

    private func endMic(_ held: Bool) {
        guard let c = dictation else { mic = .idle; return }
        guard held else {
            Task { _ = await c.stop() }
            closeMic()
            ui.say("Halten zum Diktieren")
            return
        }
        finishMic()
    }

    // Fertig: Mikro grün mit Haken, die Karte zieht über den ganzen Bildschirm und geht ins Ergebnis über.
    private func finishMic() {
        guard let c = dictation, mic != .done else { return }
        mic = .done
        done += 1
        Task {
            try? await Task.sleep(for: .milliseconds(250))
            full = true
            model.meals.time = c.started
            model.meals.prepare(said: c.listener.text)
            try? await Task.sleep(for: .milliseconds(420))
            ui.open(.mealResult)
            closeMic()
            let parts = await c.stop()
            await model.meals.assign(said: parts, shots: [], found: [], speech: c.listener.engineName)
        }
    }

    private func closeMic() {
        dictation = nil
        mic = .idle
        full = false
        ui.capturing = false
    }
}

// Ergebnis: Bestandteile mit Gramm und Herkunft, − und +, „Etwas ergänzen“, Summen mit Spanne und FPE. Eintragen speichert und schreibt Health.
// Runde 7 (docs/design/feinschliff-vorschau.html, „Ergebnis ohne Scrollen“): Nährwerte als vier Kacheln in einer Reihe, nur die
// Liste der Bestandteile scrollt, „Eintragen“ sitzt fest unten, Quellen hinter dem ⓘ, KH-Faktor erst im Verlauf. Während der
// Zuordnung steht oben, was gerade passiert; liefert sie nichts, stehen Treffer der gesagten Wörter aus dem BLS zum Antippen da.
struct MealResult: View {
    @Environment(Model.self) private var model
    @Environment(UI.self) private var ui
    @AppStorage("mealSpan") private var span = true
    @State private var query = ""
    @State private var hits: [Food] = []
    @State private var searching = false
    // Übergang aus der Aufnahme (Runde 6): Marken fliegen nacheinander an ihre Zeilen, dann zählen die Summen hoch.
    @State private var flying: Set<UUID> = []
    @State private var landed: Set<UUID> = []
    @State private var flash: Set<UUID> = []
    @State private var revealed = false
    @State private var counted = false
    @State private var fpeShown = false
    @State private var saved = false
    @State private var info = false
    @State private var protocolShown = false
    @State private var editing: MealItem?

    var body: some View {
        @Bindable var m = model.meals
        VStack(alignment: .leading, spacing: 0) {
            // Zurück = vorige Seite (Runde 10): zur Aufnahme, das Bisherige bleibt.
            StepNav(step: 1) { ui.back() }.padding(.bottom, 6)
            HStack {
                Text(MealResult.part(m.time).uppercased()).font(Theme.mono(10)).tracking(1.6).foregroundStyle(Theme.ink3)
                Spacer()
                TimePill(time: $m.time, latest: Date.now.addingTimeInterval(3600))
            }
            TextField("Name", text: $m.name, prompt: Text(m.assigning && m.draft.isEmpty && !m.said.isEmpty ? m.said : "Mahlzeit"))
                .font(.system(size: 22, weight: .heavy)).kerning(-0.6).padding(.top, 4)
            // Beim Suchen gehört der Platz über der Tastatur den Treffern.
            if !searching, m.assigning || !m.steps.isEmpty { pipeline(m).padding(.top, 10).transition(.opacity) }
            if !searching { totals(m).padding(.top, 12).opacity(saved ? 0 : 1) }
            if m.note != nil || !m.fallback.isEmpty { nothing(m).padding(.top, 10).transition(.opacity) }
            // Runde 11: Die Liste nimmt den ganzen restlichen Platz bis zur Fußzeile.
            list(m)
                .padding(.top, 10)
                .opacity(saved ? 0 : 1).scaleEffect(saved ? 0.97 : 1)
                .padding(.bottom, 8)
            if !searching { HStack(spacing: 6) {
                FolioIcon(icon: .drop, size: 12, color: Theme.ink3)
                Text("Bolus kommt aus der Pumpe dazu").font(.caption).foregroundStyle(Theme.ink3)
                Spacer()
                Button { info = true } label: { Image(systemName: "info.circle").font(.system(size: 16)).foregroundStyle(Theme.ink3).frame(width: 32, height: 28).reach(8) }
                    .buttonStyle(Press())
                    .accessibilityLabel("Quellen und Hinweise")
                    .popover(isPresented: $info) {
                        Text("Nährwerte: Bundeslebensmittelschlüssel 4.0 (Max Rubner-Institut) und Open Food Facts (ODbL). KH, Fett, Eiweiß und kcal gehen nach Health, FPE bleibt in Haze. Die Spanne der KH folgt festen Annahmen je Herkunft. Haze sagt nichts zum Insulin.")
                            .font(.footnote).padding(16).frame(width: 300)
                            .presentationCompactAdaptation(.popover)
                    }
            }
            .padding(.bottom, 8) }
            Button {
                // „Eintragen“ (Runde 6): kurz grün, die Listen blenden aus, dann Verlauf mit Einflug der Nährwerte.
                withAnimation(.easeOut(duration: 0.2)) { saved = true }
                Task {
                    let id = await m.save()
                    try? await Task.sleep(for: .milliseconds(320))
                    ui.introMeal = id
                    ui.open(.meal(id))
                }
            } label: {
                let ink = saved ? Color(red: 0.043, green: 0.102, blue: 0.165) : Theme.paper
                HStack(spacing: 8) { FolioIcon(icon: .check, size: 18, color: ink); Text(saved ? "Eingetragen" : "Eintragen") }
                    .font(.system(size: 16, weight: .bold)).foregroundStyle(ink)
                    .frame(maxWidth: .infinity, minHeight: 50)
                    .background(saved ? Color(red: 0.188, green: 0.82, blue: 0.345) : Theme.ink, in: .rect(cornerRadius: 16))
            }
            .sensoryFeedback(.success, trigger: saved)
            .buttonStyle(Press(feel: .primary))
            .disabled(m.draft.isEmpty || m.assigning || saved)
            .opacity(m.draft.isEmpty || m.assigning ? 0.35 : 1)
        }
        .padding(.horizontal, 20)
        .frame(maxHeight: .infinity, alignment: .top)
        .animation(Theme.spring, value: m.assigning)
        .animation(Theme.spring, value: m.fallback.map(\.code))
        .onAppear { if !model.meals.assigning { reveal() } }
        .onChange(of: model.meals.assigning) { was, now in if was && !now { reveal() } }
        .sensoryFeedback(.impact(weight: .light), trigger: landed.count)
        .sensoryFeedback(.impact(weight: .medium), trigger: fpeShown)
        .sheet(item: $editing) { i in NutritionEditor(item: i) { model.meals.setItem($0, remember: $1) } }
    }

    // Runde 11: Die Auswertung läuft als Reihe von links nach rechts (die Reihe rückt mit), darunter in einer Zeile nur der Schritt,
    // der gerade arbeitet. Danach steht dort „Fertig“; Antippen öffnet das ganze Protokoll. So bleibt das Ergebnis im Vordergrund.
    private static let short = [
        "Letzte Wörter abwarten": "Zuhören", "Gehört": "Gehört", "Bisher": "Bisher", "Bilder ausgewählt": "Bilder",
        "Claude sieht Bilder und Gesagtes": "Claude", "Claude ordnet das Gesagte zu": "Claude", "Nährwerte aus dem BLS": "BLS",
        "Online gesucht (Open Food Facts)": "Online", "Etikett gelesen": "Etikett", "Apple sucht andere Begriffe": "Apple",
        "Claude schätzt Nährwerte": "Schätzung", "Haze wertet aus": "Start",
    ]

    private func pipeline(_ m: Meals) -> some View {
        let steps = m.steps.isEmpty ? [MealStep(title: "Haze wertet aus")] : m.steps
        var n = 0
        let labels = steps.map { s -> String in
            if s.title.hasPrefix("„") { n += 1; return "Satz \(n)" }
            return Self.short[s.title] ?? (s.title.hasPrefix("Barcode") ? "Barcode" : String(s.title.split(separator: " ").first ?? ""))
        }
        let current = m.assigning ? (steps.last { $0.state == .running } ?? steps.last) : nil
        let failed = steps.contains { $0.state == .failed }
        return Button { if !m.assigning { protocolShown = true } } label: {
            VStack(alignment: .leading, spacing: 6) {
                ScrollViewReader { proxy in
                    ScrollView(.horizontal) {
                        HStack(spacing: 0) {
                            ForEach(Array(steps.enumerated()), id: \.element.id) { k, s in
                                if k > 0 { Capsule().fill(Theme.ink3.opacity(0.4)).frame(width: 8, height: 1.5) }
                                StepChip(step: s, label: labels[k], active: s.id == current?.id).id(s.id)
                            }
                        }
                        .padding(.vertical, 1)
                    }
                    .scrollIndicators(.hidden)
                    .onChange(of: steps.map(\.id)) { _, ids in withAnimation(.spring(duration: 0.35, bounce: 0)) { proxy.scrollTo(ids.last, anchor: .trailing) } }
                }
                Group {
                    if let c = current {
                        Text("\(Text(c.title).fontWeight(.semibold).foregroundStyle(Theme.ink))\(Text(c.detail.map { " · \($0)" } ?? " · \(Meals.assigner)"))")
                            .contentTransition(.opacity)
                    } else {
                        Text("\(Text(failed ? "Fertig, mit Hinweisen" : "Fertig").fontWeight(.semibold).foregroundStyle(failed ? Theme.high : Theme.ink)) · \(steps.count) Schritte · Details \(Image(systemName: "chevron.right"))")
                    }
                }
                .font(.system(size: 12.5)).foregroundStyle(Theme.ink2).lineLimit(1).truncationMode(.middle)
                .padding(.leading, 2)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .animation(.spring(duration: 0.32, bounce: 0), value: m.steps)
        .accessibilityElement(children: .combine)
        .sheet(isPresented: $protocolShown) {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text("Auswertung").font(.system(size: 20, weight: .heavy))
                    ForEach(m.steps) { s in StepRow(step: s) }
                }
                .padding(20)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .presentationDetents([.medium, .large])
            .presentationBackground(Theme.paper)
        }
    }

    // Zuordnung leer oder fehlgeschlagen: Hinweis und Treffer aus dem BLS (der erste als „wahrscheinlich“).
    private func nothing(_ m: Meals) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if let n = m.note {
                Text(n).font(.system(size: 14, weight: .semibold)).foregroundStyle(Theme.high)
                    .padding(.horizontal, 14).padding(.vertical, 10)
            }
            ForEach(Array(m.fallback.enumerated()), id: \.element.code) { i, f in
                Divider().opacity(0.5)
                Button { model.meals.take(f) } label: {
                    HStack(spacing: 8) {
                        Text(f.name).font(.system(size: 14)).lineLimit(1)
                        Spacer(minLength: 4)
                        Text("\((f.kh ?? 0).whole) g KH / 100 g").font(Theme.mono(11)).foregroundStyle(Theme.ink3)
                        if i == 0 {
                            Text("WAHRSCHEINLICH").font(Theme.mono(9)).foregroundStyle(Color(red: 0.043, green: 0.102, blue: 0.165))
                                .padding(.horizontal, 6).padding(.vertical, 2).background(Theme.range, in: .rect(cornerRadius: 6))
                        }
                        FolioIcon(icon: .plus, size: 16, color: Theme.range)
                    }
                    .padding(.horizontal, 14).frame(minHeight: 44).contentShape(.rect)
                }
                .buttonStyle(RowPress())
                .foregroundStyle(Theme.ink)
                .accessibilityLabel("\(f.name) mit 100 g übernehmen")
            }
        }
        .background(Theme.card, in: .rect(cornerRadius: 16))
    }

    // Bestandteile: passen sie, stehen sie einfach da; sonst scrollt nur diese Liste. „Etwas ergänzen“ bleibt unten sichtbar.
    private func list(_ m: Meals) -> some View {
        let rows = VStack(spacing: 0) {
            // Beim Suchen nur die Treffer: unter den Bestandteilen lägen sie hinter der Tastatur.
            if searching { hitRows } else {
                ForEach(m.draft) { i in
                    row(i)
                    Divider().opacity(0.5)
                }
            }
        }
        return VStack(spacing: 0) {
            ViewThatFits(in: .vertical) {
                rows
                ScrollView { rows }.scrollIndicators(.hidden).scrollBounceBehavior(.basedOnSize)
                    .mask(LinearGradient(stops: [.init(color: .black, location: 0), .init(color: .black, location: 0.88), .init(color: .black.opacity(0), location: 1)], startPoint: .top, endPoint: .bottom))
            }
            add(count: m.draft.count)
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .background(Theme.card, in: .rect(cornerRadius: 16))
        .animation(Theme.spring, value: m.draft.map(\.id))
        .redacted(reason: m.assigning && m.draft.isEmpty ? .placeholder : [])
    }

    private func reveal() {
        guard !revealed else { return }
        let ids = model.meals.draft.map(\.id)
        Task {
            for (i, id) in ids.enumerated() {
                try? await Task.sleep(for: .milliseconds(i == 0 ? 140 : 130))
                withAnimation(.timingCurve(0.3, 0.8, 0.2, 1, duration: 0.56)) { _ = flying.insert(id) }
                Task {
                    try? await Task.sleep(for: .milliseconds(560))
                    withAnimation(.easeOut(duration: 0.25)) { _ = landed.insert(id); _ = flash.insert(id) }
                    withAnimation(.easeOut(duration: 0.7).delay(0.1)) { _ = flash.remove(id) }
                }
            }
            try? await Task.sleep(for: .milliseconds(560 + 250))
            revealed = true
            withAnimation(.timingCurve(0.2, 0.7, 0.3, 1, duration: 0.7)) { counted = true }
            try? await Task.sleep(for: .milliseconds(700))
            withAnimation(.easeOut(duration: 0.3)) { fpeShown = true }
        }
    }

    static func part(_ d: Date) -> String {
        let h = Calendar.current.component(.hour, from: d)
        let p = h < 10 ? "Frühstück" : h < 15 ? "Mittagessen" : h < 18 ? "Zwischendurch" : "Abendessen"
        return "\(d.formatted(date: .omitted, time: .shortened)) · \(p)"
    }

    // Nährwerte als vier Kacheln in einer Reihe (Runde 7): KH breiter mit Spanne, dann Fett, Eiweiß, FPE. Schimmern, solange zugeordnet wird.
    private func totals(_ m: Meals) -> some View {
        let t = m.total, wait = m.assigning && t.kh == 0 && t.f == 0
        return HStack(spacing: 8) {
            tile("KH", Theme.range, " g", value: counted ? t.kh : 0) {
                if span && t.hi > t.lo {
                    HStack(spacing: 6) {
                        SpanBar(lo: t.lo, mid: t.kh, hi: t.hi)
                        Text("\(t.lo.whole)–\(t.hi.whole)").font(Theme.mono(10)).monospacedDigit().foregroundStyle(Theme.ink2).fixedSize()
                    }
                    .padding(.top, 3)
                }
            }
            .frame(maxWidth: .infinity)
            tile("Fett", Theme.high, " g", value: counted ? t.f : 0) { EmptyView() }.frame(width: 70)
            tile("Eiweiß", Tone.sick, " g", value: counted ? t.ew : 0) { EmptyView() }.frame(width: 70)
            tile("FPE", Theme.ink2, "", value: t.fpe, decimal: true) { EmptyView() }.frame(width: 62).opacity(fpeShown || wait ? 1 : 0)
        }
        .redacted(reason: wait ? .placeholder : [])
        .opacity(wait ? 0.6 : 1)
        .animation(Theme.spring, value: t)
    }

    private func tile<Sub: View>(_ l: String, _ c: Color, _ unit: String, value: Double, decimal: Bool = false, @ViewBuilder sub: () -> Sub) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(l).font(.caption.weight(.semibold)).foregroundStyle(c)
            Counting(value: value, decimal: decimal, unit: unit).font(.system(size: 20, weight: .heavy)).kerning(-0.5).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
            sub()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 11).padding(.vertical, 9)
        .frame(minHeight: 64, alignment: .top)
        .background(Theme.card, in: .rect(cornerRadius: 14))
        .accessibilityElement(children: .combine)
    }

    private func row(_ i: MealItem) -> some View {
        let step = i.menge < 50 ? 5.0 : i.menge < 200 ? 10 : 25
        return HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text(i.name).font(.system(size: 15, weight: .semibold)).lineLimit(1)
                HStack(spacing: 5) {
                    Text(i.srcLabel.uppercased()).font(Theme.mono(9.5)).foregroundStyle(Theme.ink2)
                        .padding(.horizontal, 6).padding(.vertical, 2).background(Theme.sink, in: .rect(cornerRadius: 6))
                    if i.food == nil && model.meals.assigning {
                        Text("sucht …").font(.caption2).foregroundStyle(Theme.ink3)
                    } else if i.food == nil {
                        // Nur hier sichtbar: sonst steckt das Eintragen im Menü beim langen Drücken.
                        Button { editing = i } label: { Text("nicht gefunden · Werte eintragen").font(.caption2).underline() }
                            .buttonStyle(.plain).foregroundStyle(Theme.high)
                    } else if i.food?.code.hasPrefix("ki:") == true {
                        Text("Werte geschätzt").font(.caption2).foregroundStyle(Theme.ink3)
                    }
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
        // Während der Zuordnung stehen beim Sprechen erkannte Zeilen schon da (Menge und KH füllen sich danach).
        .opacity(revealed || landed.contains(i.id) || model.meals.assigning ? 1 : 0)
        .background(MealInk.kh.opacity(flash.contains(i.id) ? 0.22 : 0))
        .overlay(alignment: .leading) {
            if !revealed && !landed.contains(i.id) && !model.meals.assigning {
                HStack(spacing: 6) {
                    Circle().fill(i.f * 9 > i.kh * 4 ? MealInk.fat : MealInk.kh).frame(width: 8, height: 8)
                    Text(i.name).font(.system(size: 12.5, weight: .semibold)).lineLimit(1)
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 10).padding(.vertical, 6)
                .background(Color(white: 0.086).opacity(0.82), in: .rect(cornerRadius: 12))
                .padding(.leading, 10)
                .offset(y: flying.contains(i.id) ? 0 : 340)
                .scaleEffect(flying.contains(i.id) ? 1 : 0.9, anchor: .leading)
                .opacity(flying.contains(i.id) ? 1 : 0)
                .allowsHitTesting(false)
            }
        }
        .contextMenu {
            Button("Nährwerte bearbeiten", systemImage: "pencil") { editing = i }
            Button("Entfernen", systemImage: "trash", role: .destructive) { model.meals.remove(i.id) }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAction(named: "Nährwerte bearbeiten") { editing = i }
        .accessibilityAction(named: "Entfernen") { model.meals.remove(i.id) }
    }

    private var hitRows: some View {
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

    @ViewBuilder private func add(count: Int) -> some View {
        if searching {
            HStack {
                TextField("Lebensmittel suchen", text: $query).textInputAutocapitalization(.sentences).autocorrectionDisabled()
                    .task(id: query) {
                        try? await Task.sleep(for: .milliseconds(200))
                        hits = query.count < 2 ? [] : await model.meals.search(query)
                    }
                Button { withAnimation(Theme.spring) { searching = false; query = ""; hits = [] } } label: {
                    FolioIcon(icon: .close, size: 16, color: Theme.ink3).frame(width: 32, height: 32)
                }
                .buttonStyle(Press())
                .accessibilityLabel("Suche schließen")
            }
            .padding(.leading, 14).padding(.trailing, 6).frame(minHeight: 50)
        } else {
            Button { withAnimation(Theme.spring) { searching = true } } label: {
                HStack(spacing: 8) {
                    FolioIcon(icon: .plus, size: 18, color: Theme.range)
                    Text("Etwas ergänzen").font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.range)
                    Spacer()
                    if count > 0 { Text("\(count) Bestandteil\(count == 1 ? "" : "e")").font(Theme.mono(11)).foregroundStyle(Theme.ink3) }
                }
                .padding(.horizontal, 14).frame(minHeight: 52).contentShape(.rect)
            }
            .buttonStyle(RowPress())
        }
    }
}

// Zahl, die beim Animieren von 0 hochzählt (statt nur die Ziffern zu tauschen).
struct Counting: View, Animatable {
    var value: Double
    var decimal = false
    var unit = ""
    var animatableData: Double { get { value } set { value = newValue } }
    var body: some View { Text((decimal ? value.oneDecimal : value.whole) + unit) }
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
// Runde 7 (docs/design/feinschliff-vorschau.html, „Verlauf schneller, ohne Scrollen“): Kennzahlen als 2 × 2 Kacheln, Legende neben der
// Zeitwahl, KH-Faktor hier (im Ergebnis nicht mehr), Bestandteile als Zeile mit Blatt, Löschen im Menü ··· neben „Fertig“,
// Hinweis zu den Kurven hinter dem ⓘ. Der Aufbau überlappt statt nacheinander: fertig nach rund 0,9 s statt 2,6 s.
struct MealPanel: View {
    @Environment(Model.self) private var model
    @Environment(UI.self) private var ui
    let id: String
    @State private var hours = 3
    @State private var detail: MealDetail?
    @State private var introPending = false
    @State private var chipsIn = 3
    @State private var grow: Date?
    @State private var listIn = true
    @State private var curvesHaptic = 0
    @State private var factorHaptic = 0
    @State private var showParts = false
    @State private var editing: MealItem?
    @State private var info = false
    @State private var confirmDelete = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Zurück = vorige Seite (Runde 10): die Mahlzeit wieder im Ergebnis, „Eintragen“ ersetzt sie.
            StepNav(step: 2) { model.meals.reopen(id); ui.open(.mealResult) }.padding(.bottom, 6)
            if let d = detail {
                let pending = MealPanel.pending(d)
                if !pending { Text(MealPanel.day(d.meal.date).uppercased()).font(Theme.mono(10)).tracking(1.6).foregroundStyle(Theme.ink3) }
                Text(d.meal.name).font(.system(size: 22, weight: .heavy)).kerning(-0.6).lineLimit(1).padding(.top, 4)
                chips(d, pending: pending).padding(.top, 8)
                // Auf kleinen Displays scrollt die Mitte; sonst schob das Blatt die Schrittleiste unter die Uhr.
                Fitting {
                    VStack(alignment: .leading, spacing: 0) {
                        MealChart(detail: d, pending: pending, grow: grow).frame(height: 160).padding(.horizontal, 8).padding(.vertical, 6)
                            .background(Theme.card, in: .rect(cornerRadius: 22)).padding(.top, 12)
                        HStack {
                            Seg(options: [("2", 2), ("3", 3), ("4", 4)], value: $hours, unit: "Std")
                            Spacer(minLength: 6)
                            legend(d, pending: pending)
                        }
                        .padding(.top, 10)
                        Group {
                            tiles(d, pending: pending).padding(.top, 12)
                            group(d, pending: pending).padding(.top, 8)
                        }
                        .opacity(listIn ? 1 : 0).offset(y: listIn ? 0 : 12)
                    }
                }
                .layoutPriority(1)
                Spacer(minLength: 10)
                HStack(spacing: 10) {
                    PrimaryButton(title: "Fertig") { ui.close() }
                    if model.meals.loggedMeal(id) != nil {
                        Menu {
                            Button("Mahlzeit löschen", systemImage: "trash", role: .destructive) { confirmDelete = true }
                        } label: {
                            Image(systemName: "ellipsis").font(.system(size: 18, weight: .semibold)).foregroundStyle(Theme.ink)
                                .frame(width: 50, height: 50).background(Theme.sink, in: .rect(cornerRadius: 16))
                        }
                        .accessibilityLabel("Weitere Aktionen")
                    }
                }
                .opacity(listIn ? 1 : 0)
            } else {
                ProgressView().frame(maxWidth: .infinity, minHeight: 200)
            }
        }
        .padding(.horizontal, 20)
        .frame(maxHeight: .infinity, alignment: .top)
        .onAppear {
            if ui.introMeal == id { ui.introMeal = nil; introPending = true; chipsIn = 0; listIn = false }
        }
        .task(id: hours) {
            detail = await model.meals.detail(id, hours: hours)
            if introPending { introPending = false; await intro() }
        }
        .sheet(isPresented: $showParts) { if let l = model.meals.loggedMeal(id) { parts(l).presentationDetents([.medium, .large]) } }
        .confirmationDialog("Mahlzeit löschen?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Löschen", role: .destructive) { Task { await model.meals.delete(id); ui.close(); ui.say("Mahlzeit gelöscht") } }
        } message: { Text("Auch die Nährwerte in Health werden entfernt.") }
        .sensoryFeedback(.impact(weight: .medium), trigger: curvesHaptic)
        .sensoryFeedback(.impact(weight: .light), trigger: factorHaptic)
    }

    // Direkt nach dem Eintragen, bevor der Bolus aus der Pumpe kommt: Zukunft mit Schema und ähnlichen Mahlzeiten.
    static func pending(_ d: MealDetail) -> Bool { d.meal.bolus == nil && Date.now.timeIntervalSince(d.meal.date) < 3 * 3600 }

    // Nährwerte mit 45 ms Abstand (je 0,32 s), Kurven ab 0,18 s, Ringe ab 0,3 s, Kacheln ab 0,52 s; fertig nach rund 0,9 s.
    private func intro() async {
        for i in 1...3 {
            if i > 1 { try? await Task.sleep(for: .milliseconds(45)) }
            withAnimation(.timingCurve(0.3, 0.8, 0.2, 1, duration: 0.32)) { chipsIn = i }
        }
        try? await Task.sleep(for: .milliseconds(90))
        grow = .now
        curvesHaptic += 1
        try? await Task.sleep(for: .milliseconds(340))
        withAnimation(.easeOut(duration: 0.24)) { listIn = true }
        try? await Task.sleep(for: .milliseconds(80))
        factorHaptic += 1
        try? await Task.sleep(for: .milliseconds(500))
        grow = nil
    }

    static func day(_ d: Date) -> String {
        let c = Calendar.current, t = d.formatted(date: .omitted, time: .shortened)
        return c.isDateInToday(d) ? "Heute · \(t)" : c.isDateInYesterday(d) ? "Gestern · \(t)" : d.formatted(.dateTime.weekday(.wide).day().month()) + " · \(t)"
    }

    private func chips(_ d: MealDetail, pending: Bool) -> some View {
        let m = d.meal
        return HStack(spacing: 6) {
            if let kh = m.kh { chip("KH", "\(kh.whole) g", Theme.range).modifier(FlyIn(on: chipsIn >= 1)) }
            if let f = m.f { chip("F", f.whole, Theme.high).modifier(FlyIn(on: chipsIn >= 2)) }
            if let e = m.ew { chip("P", e.whole, Tone.sick).modifier(FlyIn(on: chipsIn >= 3)) }
            if pending {
                Text("jetzt · \(m.time.clock)").font(Theme.mono(11.5)).foregroundStyle(Theme.ink2)
                    .padding(.horizontal, 9).padding(.vertical, 5).background(Theme.sink, in: .rect(cornerRadius: 10))
            } else if let b = m.bolus {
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

    // Legende neben der Zeitwahl; der lange Hinweis zu den Kurven liegt hinter dem ⓘ.
    private func legend(_ d: MealDetail, pending: Bool) -> some View {
        HStack(spacing: 9) {
            key(Theme.range, "KH"); key(Tone.sick, "P"); key(Theme.high, "F")
            HStack(spacing: 4) { Circle().strokeBorder(Theme.ink3, lineWidth: 1.2).frame(width: 8, height: 8); Text("ähnlich").font(.caption2).foregroundStyle(Theme.ink2) }
            Button { info = true } label: { Image(systemName: "info.circle").font(.system(size: 15)).foregroundStyle(Theme.ink3).frame(width: 26, height: 28).reach(9) }
                .buttonStyle(Press())
                .accessibilityLabel("Was die Kurven zeigen")
                .popover(isPresented: $info) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Kurven: Aufnahme ins Blut als Schema zum Verstehen (Gamma-Form wie in Daedalos), keine Messung.")
                        Text(d.similar.n >= 2 ? "Ringe: Mittel aus \(d.similar.n) ähnlichen Mahlzeiten (\(d.similar.names.joined(separator: ", ")))." : "Ringe: noch keine zwei ähnlichen Mahlzeiten mit Glukose.")
                        Text(pending ? "Vor dem Bolus: Werte bis jetzt, danach Schema und ähnliche Mahlzeiten. Daraus entscheidest du selbst; Haze rechnet keine Einheiten aus. Nur privat." : "Haze zeigt nur, was war.")
                    }
                    .font(.footnote).padding(16).frame(width: 300)
                    .presentationCompactAdaptation(.popover)
                }
        }
    }

    private func key(_ c: Color, _ t: String) -> some View {
        HStack(spacing: 4) { RoundedRectangle(cornerRadius: 2).fill(c.opacity(0.5)).frame(width: 10, height: 6); Text(t).font(.caption2).foregroundStyle(Theme.ink2) }
    }

    // Vier Kacheln (2 × 2): nach dem Bolus Anstieg, Spitze, später, im Ziel; davor dasselbe aus ähnlichen Mahlzeiten und „Bolus kommt“.
    private func tiles(_ d: MealDetail, pending: Bool) -> some View {
        let hm = { (m: Double) in let i = Int(m); return "\(i / 60):\(String(format: "%02d", i % 60))" }
        let cols = [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)]
        return LazyVGrid(columns: cols, spacing: 8) {
            if pending {
                let t = d.similar.tiles
                tile("Spitze", t?.peak.map { "ähnliche · \(hm($0.after))" } ?? "noch keine", t?.peak.map { $0.value.whole } ?? "–", t?.peak.map { Ink.now($0.value) })
                let none = hours < 3 ? "ab 3 Std" : "nicht im Fenster"
                let lateSub: String = t?.late.map { "ähnliche · \(hm($0.after))" } ?? none
                tile("Später", lateSub, t?.late.map { $0.value.whole } ?? "–", t?.late.map { Ink.now($0.value) })
                tile("Im Ziel", "ähnliche · \(hours) Std", t?.inRange.map { "\($0.whole) %" } ?? "–")
                tile("Bolus", "aus der Pumpe", "–", Theme.ink3)
            } else {
                let t = d.tiles
                tile("Anstieg", "ab dem Essen", t.rise.map { ($0 >= 0 ? "+" : "−") + abs($0).whole } ?? "–")
                tile("Spitze", t.peak.map { "nach \(hm($0.after))" } ?? "keine Werte", t.peak.map { $0.value.whole } ?? "–", t.peak.map { Ink.now($0.value) })
                let none = hours < 3 ? "ab 3 Std" : "nicht im Fenster"
                let lateSub: String = t.late.map { "nach \(hm($0.after))" } ?? none
                tile("Später", lateSub, t.late.map { $0.value.whole } ?? "–", t.late.map { Ink.now($0.value) })
                tile("Im Ziel", "in \(hours) Std", t.inRange.map { "\($0.whole) %" } ?? "–")
            }
        }
    }

    private func tile(_ l: String, _ sub: String, _ v: String, _ c: Color? = nil) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 4) {
                Text(l.uppercased()).font(Theme.mono(9.5)).tracking(0.6).foregroundStyle(Theme.ink3)
                Spacer(minLength: 2)
                Text(sub).font(Theme.mono(9.5)).foregroundStyle(Theme.ink3).lineLimit(1).minimumScaleFactor(0.8)
            }
            Text(v).font(.system(size: 21, weight: .heavy)).kerning(-0.5).monospacedDigit().foregroundStyle(c ?? Theme.ink).lineLimit(1).minimumScaleFactor(0.7)
        }
        .padding(.horizontal, 11).padding(.vertical, 9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.card, in: .rect(cornerRadius: 14))
        .accessibilityElement(children: .combine)
    }

    // KH-Faktor (nur Anzeige, nur privat) und Bestandteile als Zeile, die ein Blatt öffnet.
    private func group(_ d: MealDetail, pending: Bool) -> some View {
        let f = model.meals.factor, logged = model.meals.loggedMeal(id)
        return VStack(spacing: 0) {
            if (pending ? f != nil : d.factor != nil) {
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(pending ? "KH-Faktor jetzt" : "KH-Faktor").font(.system(size: 15, weight: .semibold))
                        if let l = pending ? f?.load : d.factor?.load {
                            HStack(spacing: 0) {
                                Text(l.value).foregroundStyle(l.high ? MealInk.green : Theme.ink2)
                                if let r = l.reason { Text(" · \(r)").foregroundStyle(Theme.ink2) }
                            }
                            .font(.caption).lineLimit(1)
                        }
                    }
                    Spacer(minLength: 4)
                    VStack(alignment: .trailing, spacing: 1) {
                        if pending {
                            Text(f?.value.map { "\($0.oneDecimal) g/E" } ?? "–").font(.system(size: 17, weight: .heavy)).monospacedDigit()
                            if let p = f?.pump { Text("Pumpe \(p.oneDecimal)").font(.caption).foregroundStyle(Theme.ink2) }
                        } else if let x = d.factor {
                            Text("\(x.bolused.oneDecimal) → \(x.after.map { $0.oneDecimal } ?? "–") g").font(.system(size: 16, weight: .heavy)).monospacedDigit()
                            Text("gebolt → laut Verlauf").font(.caption).foregroundStyle(Theme.ink2)
                        }
                    }
                }
                .padding(.horizontal, 14).padding(.vertical, 7).frame(minHeight: 50)
                .accessibilityElement(children: .combine)
                if logged != nil { Divider().opacity(0.5) }
            }
            if let l = logged {
                Button { showParts = true } label: {
                    HStack(spacing: 8) {
                        Text("\(l.items.count) Bestandteil\(l.items.count == 1 ? "" : "e")").font(.system(size: 15, weight: .semibold))
                        Spacer()
                        Text("\(l.total.kh.whole) g KH · \(l.total.fpe.oneDecimal) FPE").font(.caption).foregroundStyle(Theme.ink2)
                        FolioIcon(icon: .chev, size: 14, color: Theme.ink3)
                    }
                    .padding(.horizontal, 14).frame(minHeight: 48).contentShape(.rect)
                }
                .buttonStyle(RowPress())
                .foregroundStyle(Theme.ink)
            }
        }
        .background(Theme.card, in: .rect(cornerRadius: 16))
    }

    private func parts(_ l: LoggedMeal) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Bestandteile").font(.system(size: 20, weight: .heavy)).kerning(-0.4).padding(.bottom, 12)
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(l.items) { i in
                        HStack {
                            Text(i.name).font(.system(size: 14)).lineLimit(1)
                            Spacer()
                            Text("\(i.menge.whole) \(i.einheit)").font(.system(size: 13)).foregroundStyle(Theme.ink2).monospacedDigit()
                            Text("\(i.kh.whole) g").font(Theme.mono(12)).frame(width: 46, alignment: .trailing)
                        }
                        .padding(.horizontal, 14).frame(minHeight: 44)
                        .contentShape(.rect)
                        .contextMenu { Button("Nährwerte bearbeiten", systemImage: "pencil") { editing = i } }
                        .accessibilityAction(named: "Nährwerte bearbeiten") { editing = i }
                        if i.id != l.items.last?.id { Divider().opacity(0.5) }
                    }
                }
                .background(Theme.card, in: .rect(cornerRadius: 16))
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .padding(20)
        .presentationBackground(Theme.paper)
        .sheet(item: $editing) { i in
            NutritionEditor(item: i) { item, keep in
                Task {
                    await model.meals.update(meal: l.id, item: item, remember: keep)
                    detail = await model.meals.detail(id, hours: hours)
                    ui.say("Nährwerte geändert")
                }
            }
        }
    }
}

// Graph wie auf „Jetzt“ (Bereich 70–180, Punkte in der Wertfarbe), linear 50–250 mg/dL; darunter das Aufnahme-Schema.
// Nährwert fliegt von unten in die Zeile (Übergang aus dem Ergebnis).
struct FlyIn: ViewModifier {
    let on: Bool
    func body(content: Content) -> some View { content.offset(y: on ? 0 : 260).scaleEffect(on ? 1 : 1.3).opacity(on ? 1 : 0) }
}

struct MealChart: View {
    let detail: MealDetail
    var pending = false
    // Startzeit des Aufbaus: Kurven wachsen von unten (KH, Eiweiß, Fett versetzt, je 0,42 s), Ringe erscheinen in 0,3 s von links nach rechts.
    var grow: Date?

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 60, paused: grow == nil)) { tl in
            let t = grow.map { tl.date.timeIntervalSince($0) } ?? 10
            Canvas { ctx, size in draw(ctx, size, t) } symbols: {
                FolioIcon(icon: .fork, size: 16, color: Theme.ink).tag("fork")
                FolioIcon(icon: .drop, size: 13, color: Theme.range).tag("drop")
                FolioIcon(icon: .drop, size: 10, color: Theme.ink3).tag("auto")
            }
        }
        .accessibilityElement()
        .accessibilityLabel("Glukose ab 30 Minuten vor dem Essen bis \(Int(detail.hours)) Stunden danach")
    }

    private func draw(_ ctx: GraphicsContext, _ size: CGSize, _ t: Double) {
        let ease = { (v: Double) in 1 - pow(1 - min(1, max(0, v)), 3) }
        let padL: CGFloat = 6, padR: CGFloat = 30, padT: CGFloat = 24, padB: CGFloat = 20
        let t0 = detail.meal.time - 30 * 60_000, t1 = detail.meal.time + detail.hours * 3_600_000
        let w = size.width - padL - padR, h = size.height - padT - padB
        let x = { (t: Double) -> CGFloat in padL + CGFloat((t - t0) / (t1 - t0)) * w }
        let y = { (v: Double) -> CGFloat in padT + h * CGFloat(1 - (min(max(v, 50), 250) - 50) / 200) }

        ctx.fill(Path(CGRect(x: padL, y: y(180), width: w, height: y(70) - y(180))), with: .color(Theme.ink.opacity(0.06)))
        // Vor dem Bolus: die Zukunft leicht abgesetzt, Linie „jetzt“.
        let nowMs = Date.now.timeIntervalSince1970 * 1000
        if pending && nowMs < t1 {
            let nx = max(padL, x(nowMs))
            ctx.fill(Path(CGRect(x: nx, y: 0, width: padL + w - nx, height: padT + h)), with: .color(Theme.ink.opacity(0.03)))
            var nl = Path(); nl.move(to: CGPoint(x: nx, y: 0)); nl.addLine(to: CGPoint(x: nx, y: padT + h))
            ctx.stroke(nl, with: .color(Theme.ink2.opacity(0.6)), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
            ctx.draw(Text("jetzt").font(Theme.mono(10)).foregroundStyle(Theme.ink2), at: CGPoint(x: nx + 5, y: 4), anchor: .topLeading)
        }
        for (v, c, o) in [(70.0, Theme.low, 0.9), (180.0, Theme.high, 0.78)] {
            var p = Path(); p.move(to: CGPoint(x: padL, y: y(v))); p.addLine(to: CGPoint(x: padL + w, y: y(v)))
            ctx.stroke(p, with: .color(c.opacity(o)), lineWidth: 1.2)
            ctx.draw(Text("\(Int(v))").font(Theme.mono(10, .medium)).foregroundStyle(c.opacity(o)), at: CGPoint(x: padL + w + 8, y: y(v)), anchor: .leading)
        }

        // Aufnahme-Schema als Flächen am Boden, gemeinsam skaliert (höchste Rate = 42 % der Höhe).
        let top = max(1, detail.curves.flatMap { $0.dropFirst() }.max() ?? 1), base = padT + h
        for (k, c) in [(1, Theme.range), (2, Tone.sick), (3, Theme.high)] {
            let pts = detail.curves.filter { $0.count == 4 }, g = CGFloat(ease((t - 0.07 * Double(k - 1)) / 0.42))
            guard pts.contains(where: { $0[k] > 0 }), g > 0 else { continue }
            var a = Path()
            a.move(to: CGPoint(x: x(pts[0][0]), y: base))
            for p in pts { a.addLine(to: CGPoint(x: x(p[0]), y: base - CGFloat(p[k] / top) * h * 0.42 * g)) }
            a.addLine(to: CGPoint(x: x(pts[pts.count - 1][0]), y: base))
            a.closeSubpath()
            ctx.fill(a, with: .color(c.opacity(0.16)))
            ctx.stroke(a, with: .color(c.opacity(0.55)), lineWidth: 1.2)
        }

        let ghost = detail.similar.points.filter { $0.count == 2 }
        for p in ghost.prefix(Int(Double(ghost.count) * min(1, max(0, (t - 0.12) / 0.3)))) {
            ctx.stroke(Path(ellipseIn: CGRect(x: x(p[0]) - 2.6, y: y(p[1]) - 2.6, width: 5.2, height: 5.2)), with: .color(Theme.ink3.opacity(0.8)), lineWidth: 1.1)
        }
        for p in detail.points where p.count == 2 {
            ctx.fill(Path(ellipseIn: CGRect(x: x(p[0]) - 2.5, y: y(p[1]) - 2.5, width: 5, height: 5)), with: .color(Ink.now(p[1])))
        }

        // Gabel = Essen, Tropfen = Bolus (klein und grau: automatische Korrektur).
        var rule = Path(); rule.move(to: CGPoint(x: x(detail.meal.time), y: padT - 4)); rule.addLine(to: CGPoint(x: x(detail.meal.time), y: base))
        ctx.stroke(rule, with: .color(Theme.ink.opacity(0.25)), style: StrokeStyle(lineWidth: 1, dash: [2, 3]))
        if let s = ctx.resolveSymbol(id: "fork") { ctx.draw(s, at: CGPoint(x: x(detail.meal.time), y: 10)) }
        for b in detail.boluses where !pending {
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

// Ein Schritt der Auswertung als kleine Kapsel in der Reihe (Runde 11): arbeitet = Kreisel und dunkel umrandet, fertig = grüner Haken, Fehler = orange.
struct StepChip: View {
    let step: MealStep
    let label: String
    let active: Bool
    var body: some View {
        HStack(spacing: 4) {
            switch step.state {
            case .running: ProgressView().controlSize(.mini)
            case .done: Image(systemName: "checkmark").font(.system(size: 9, weight: .bold)).foregroundStyle(MealInk.green)
            case .failed: Image(systemName: "exclamationmark").font(.system(size: 9, weight: .bold)).foregroundStyle(Theme.high)
            }
            Text(label).font(.system(size: 11.5, weight: active ? .semibold : .medium)).foregroundStyle(active ? Theme.ink : Theme.ink2).lineLimit(1)
        }
        .padding(.horizontal, 8).frame(height: 24)
        .background(Theme.card, in: .capsule)
        .overlay(Capsule().strokeBorder(Theme.ink.opacity(active ? 0.5 : 0), lineWidth: 1))
        .transition(.scale(scale: 0.8, anchor: .leading).combined(with: .opacity))
    }
}

