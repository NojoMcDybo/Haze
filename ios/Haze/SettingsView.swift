import SwiftUI

// Einstellungen als Blatt von unten (oben rechts geöffnet): Quellen zuerst, mit sichtbarem Stand und einer
// Belohnung beim Verbinden (Ring schließt sich, Haken zeichnet sich, Leiste leuchtet, Meldung, Haptik).
struct Source: Identifiable {
    let id: String
    let name: String
    let what: String
    let on: Bool
    let status: String
    let problem: Bool
    let reward: String
}

struct SettingsPanel: View {
    @Environment(Model.self) private var model
    @Environment(UI.self) private var ui
    @AppStorage("forecast") private var forecastOn = false
    @AppStorage(Model.morningKey) private var morningOn = false
    @AppStorage(DexcomBLE.wantedKey) private var g7On = false
    @State private var open: String?
    // Gerade verbunden: kurz noch als „aus“ zeigen, dann sieht man Ring, Haken und Leiste angehen.
    @State private var pending: String?
    @State private var garminLogin = false

    var body: some View {
        Group {
            if open == "speak" {
                SpeakSettings(back: { withAnimation(Theme.spring) { open = nil } })
                    .transition(.move(edge: .trailing).combined(with: .opacity))
            } else if open == "meal" {
                MealSettings(back: { withAnimation(Theme.spring) { open = nil } })
                    .transition(.move(edge: .trailing).combined(with: .opacity))
            } else if open == "live" {
                LiveSettings(back: { withAnimation(Theme.spring) { open = nil } })
                    .transition(.move(edge: .trailing).combined(with: .opacity))
            } else if let id = open {
                SourceDetail(id: id, back: { withAnimation(Theme.spring) { open = nil } }, connected: { finished(id) })
                    .transition(.move(edge: .trailing).combined(with: .opacity))
            } else {
                list.transition(.move(edge: .leading).combined(with: .opacity))
            }
        }
        .sheet(isPresented: $garminLogin) { GarminLoginView() }
    }

    private var list: some View {
        let all = sources, shown = all.map { $0.on && pending != $0.id }
        return Fitting {
            VStack(alignment: .leading, spacing: 0) {
                Text("Einstellungen").font(.system(size: 22, weight: .heavy)).kerning(-0.6).padding(.bottom, 4)
                label("Quellen")
                HStack(spacing: 5) {
                    ForEach(Array(shown.enumerated()), id: \.offset) { _, on in
                        Capsule().fill(on ? Theme.ink : Theme.ink.opacity(0.12)).frame(height: 5)
                            .shadow(color: Theme.ink.opacity(on ? 0.35 : 0), radius: on ? 4 : 0)
                    }
                }
                .animation(Theme.spring.delay(0.3), value: shown)
                .padding(.horizontal, 2).padding(.top, 8).padding(.bottom, 6)
                Text("\(shown.filter { $0 }.count) von 4 Quellen verbunden").font(Theme.mono(11)).foregroundStyle(Theme.ink2)
                    .contentTransition(.numericText()).animation(Theme.spring, value: shown)
                    .padding(.horizontal, 2)
                if model.simulate {
                    Text("Simulation an: Haze zeigt erfundene Daten, die Quellen ruhen.").font(.caption).foregroundStyle(Theme.ink3).padding(.top, 4).padding(.horizontal, 2)
                }
                ForEach(Array(all.enumerated()), id: \.element.id) { i, s in
                    SourceRow(source: s, on: shown[i], open: { withAnimation(Theme.spring) { open = s.id } }, connect: { connect(s) })
                        .padding(.top, 8)
                }
                option("G7 direkt per Bluetooth") {
                    Toggle("G7 direkt per Bluetooth", isOn: Binding(get: { g7On }, set: { on in
                        g7On = on
                        if on { model.g7.start(); ui.say("G7 direkt an") } else { model.g7.stop(); ui.say("G7 direkt aus") }
                    })).labelsHidden()
                }
                Text(g7Text).font(.caption).foregroundStyle(model.g7Check?.mismatch != nil ? Theme.high : Theme.ink3).padding(.top, 6).padding(.horizontal, 2)
                label("Anzeige")
                option("Prognose") {
                    Toggle("Prognose", isOn: Binding(get: { forecastOn }, set: { on in
                        if on { ui.open(.consent) } else { forecastOn = false; ui.say("Prognose aus") }
                    })).labelsHidden()
                }
                Button { withAnimation(Theme.spring) { open = "live" } } label: {
                    HStack(spacing: 10) {
                        FolioIcon(icon: .bolt, size: 18, color: Theme.ink)
                        Text("Live-Aktivitäten").font(.system(size: 15))
                        Spacer()
                        Text(model.live.active?.title ?? "aus").font(Theme.mono(11)).foregroundStyle(Theme.ink2)
                        FolioIcon(icon: .chev, size: 14, color: Theme.ink3)
                    }
                    .padding(.horizontal, 15).padding(.vertical, 12)
                    .background(Theme.card, in: .rect(cornerRadius: 15))
                    .contentShape(.rect)
                }
                .buttonStyle(Press(feel: .row))
                .foregroundStyle(Theme.ink)
                .padding(.top, 8)
                Button { withAnimation(Theme.spring) { open = "speak" } } label: {
                    HStack(spacing: 10) {
                        FolioIcon(icon: .head, size: 18, color: Theme.ink)
                        Text("Siri und AirPods").font(.system(size: 15))
                        Spacer()
                        Text(UserDefaults.standard.bool(forKey: "speakOn") ? "Vorlesen an" : "Vorlesen aus").font(Theme.mono(11)).foregroundStyle(Theme.ink2)
                        FolioIcon(icon: .chev, size: 14, color: Theme.ink3)
                    }
                    .padding(.horizontal, 15).padding(.vertical, 12)
                    .background(Theme.card, in: .rect(cornerRadius: 15))
                    .contentShape(.rect)
                }
                .buttonStyle(Press(feel: .row))
                .foregroundStyle(Theme.ink)
                .padding(.top, 8)
                Button { withAnimation(Theme.spring) { open = "meal" } } label: {
                    HStack(spacing: 10) {
                        FolioIcon(icon: .fork, size: 18, color: Theme.ink)
                        Text("Mahlzeit").font(.system(size: 15))
                        Spacer()
                        Text(Assistant.cloudReady ? "eigener Schlüssel" : Assistant.onDevice ? "Apple Intelligence" : "ohne KI").font(Theme.mono(11)).foregroundStyle(Theme.ink2)
                        FolioIcon(icon: .chev, size: 14, color: Theme.ink3)
                    }
                    .padding(.horizontal, 15).padding(.vertical, 12)
                    .background(Theme.card, in: .rect(cornerRadius: 15))
                    .contentShape(.rect)
                }
                .buttonStyle(Press(feel: .row))
                .foregroundStyle(Theme.ink)
                .padding(.top, 8)
                option("Morgenmeldung") {
                    Toggle("Morgenmeldung", isOn: Binding(get: { morningOn }, set: { on in
                        if !on { morningOn = false; return }
                        Task { morningOn = await Model.allowNotes(); ui.say(morningOn ? "Morgenmeldung an" : "Mitteilungen in den iOS-Einstellungen erlauben") }
                    })).labelsHidden()
                }
                Text("Nach dem Aufstehen einmal HRV, Ruhepuls, Schlaf und Insulin von gestern, je mit der Abweichung von deinen 14 Tagen davor. Kommt, sobald Health die Nacht liefert und Haze läuft.")
                    .font(.caption).foregroundStyle(Theme.ink3).padding(.top, 6).padding(.horizontal, 2)
                label("Entwicklermodus")
                option("Simulierte Daten") {
                    Toggle("Simulierte Daten", isOn: Binding(get: { model.simulate }, set: { on in
                        Task { await model.setSimulation(on); ui.say(on ? "Simulierte Daten an" : "Echte Daten", .sim) }
                    })).labelsHidden()
                }
                Button {
                    Task { if await Model.allowNotes() { await model.notifyMorning(test: true) } else { ui.say("Mitteilungen sind aus") } }
                } label: {
                    option("Morgenmeldung jetzt zeigen") { FolioIcon(icon: .chev, size: 14, color: Theme.ink3) }
                }
                .buttonStyle(Press(feel: .row))
                .foregroundStyle(Theme.ink)
                Text("Zeigt 98 erfundene Tage mit Glukose, Pumpe, Schlaf, Trainings, Garmin-Werten und einer simulierten Uhr (Puls um 140), ganz ohne Konten. Gespeicherte Zugangsdaten bleiben unberührt.")
                    .font(.caption).foregroundStyle(Theme.ink3).padding(.top, 6).padding(.horizontal, 2)
                Text("Haze \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "") (\(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "")) · Beobachtungen in deinen eigenen Daten, kein Medizinprodukt und keine Therapieempfehlung.")
                    .font(.caption).foregroundStyle(Theme.ink3).padding(.top, 18).padding(.horizontal, 2)
            }
            .padding(.horizontal, 20)
        }
    }

    // Stand des Mitlesens und des Abgleichs mit Share; Messwerte decodiert Haze selbst, darum steht die Abweichung hier offen.
    private var g7Text: String {
        let base = "Liest den Wert direkt vom Sensor, sobald er sendet, auch ohne Netz. Die Dexcom-App muss installiert und gekoppelt bleiben; ihre Alarme kommen weiter von ihr. Mit Netz gleicht Haze jeden Wert mit Share ab."
        guard g7On else { return base }
        if let m = model.g7Check?.mismatch {
            let t = Date(timeIntervalSince1970: m.time / 1000).formatted(date: .omitted, time: .shortened)
            return "Abweichung um \(t): Sensor \(Int(m.g7)), Share \(Int(m.share)) mg/dL. Haze zeigt 2 h lang nur Share-Werte."
        }
        let state: String = switch model.g7.state {
        case .off: "aus"
        case .searching: "sucht den Sensor"
        case .listening(let name): "liest mit (\(name))"
        case .unavailable(let why): why
        }
        let last = model.g7.lastReading.map { " · letzter Wert \($0.formatted(date: .omitted, time: .shortened))" } ?? ""
        let check = (model.g7Check?.matched ?? 0) > 0 ? " · \(model.g7Check!.matched) mit Share bestätigt" : ""
        return state + last + check
    }

    private func label(_ s: String) -> some View {
        Text(s.uppercased()).font(Theme.mono(10)).tracking(1.6).foregroundStyle(Theme.ink3).padding(.horizontal, 2).padding(.top, 18)
    }

    private func option<C: View>(_ title: String, @ViewBuilder _ control: () -> C) -> some View {
        HStack { Text(title).font(.system(size: 15)); Spacer(); control() }
            .padding(.horizontal, 15).padding(.vertical, 11)
            .background(Theme.card, in: .rect(cornerRadius: 15))
            .padding(.top, 8)
    }

    private func connect(_ s: Source) {
        switch s.id {
        case "garmin": garminLogin = true
        case "health": Task { try? await Health.authorize(); await model.refresh(health: true) }
        default: withAnimation(Theme.spring) { open = s.id }
        }
    }

    private func finished(_ id: String) {
        pending = id
        withAnimation(Theme.spring) { open = nil }
        Task {
            try? await Task.sleep(for: .milliseconds(350))
            pending = nil
        }
    }

    private var sources: [Source] {
        let c = model.counts
        let shareStatus: String = {
            if let e = model.shareError { return "Problem · \(e)" }
            if let cur = model.current, cur.source == "share" { return "verbunden · Wert von \(cur.date.formatted(date: .omitted, time: .shortened))" }
            return "verbunden"
        }()
        let tandemStatus: String = {
            if let e = model.tandemError { return "Problem · \(e)" }
            if let p = model.pump { return "verbunden · Stand \(p.time.clock)" }
            return "verbunden · \(c?.treatments ?? 0) Einträge"
        }()
        let garminStatus = model.garminError.map { "Problem · \($0)" } ?? (model.garminSyncing ? "verbunden · lädt …" : "verbunden · \(model.garminDayCount) Tage")
        let health = !model.simulate && ((c?.glucose ?? 0) + (c?.hr ?? 0)) > 0
        return [
            Source(id: "dexcom", name: "Dexcom Share", what: "Aktueller Wert alle 5 min, ohne Verzug", on: model.credentials != nil, status: shareStatus,
                   problem: model.shareError != nil, reward: "Dexcom verbunden · Wert ohne Verzug"),
            Source(id: "tandem", name: "Tandem Source", what: "Basal, Bolus, Control-IQ-Modus", on: model.tandemCredentials != nil, status: tandemStatus,
                   problem: model.tandemError != nil, reward: "Tandem verbunden · Basal und Bolus"),
            Source(id: "garmin", name: "Garmin Connect", what: "HRV, Stress, Body Battery, Schlafwert", on: model.garminName != nil, status: garminStatus,
                   problem: model.garminError != nil, reward: "Garmin verbunden · HRV, Stress, Body Battery"),
            Source(id: "health", name: "Apple Health", what: "Glukose (3 h verzögert), Puls, Schlaf, Trainings", on: health,
                   status: "liefert · \(c?.glucose ?? 0) Glukosewerte", problem: false, reward: "Apple Health liefert Daten"),
        ]
    }
}

struct SourceRow: View {
    @Environment(UI.self) private var ui
    let source: Source
    let on: Bool
    let open: () -> Void
    let connect: () -> Void
    @State private var pulse = false

    var body: some View {
        HStack(spacing: 12) {
            Ring(on: on)
            VStack(alignment: .leading, spacing: 1) {
                Text(source.name).font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.ink)
                Text(source.what).font(.system(size: 12)).foregroundStyle(Theme.ink3).lineLimit(2)
                HStack(spacing: 6) {
                    if on {
                        Circle().fill(source.problem ? Theme.high : Theme.ink).frame(width: 7, height: 7)
                            .shadow(color: (source.problem ? Theme.high : Theme.ink).opacity(0.6), radius: 3)
                    }
                    Text(on ? source.status : "nicht verbunden").font(Theme.mono(11))
                        .foregroundStyle(on && source.problem ? Theme.high : Theme.ink2).lineLimit(1)
                }
                .padding(.top, 4)
            }
            Spacer(minLength: 8)
            if on {
                Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.ink3)
            } else {
                Button(action: connect) {
                    Text("Verbinden").font(.system(size: 13.5, weight: .bold)).foregroundStyle(Theme.paper)
                        .padding(.horizontal, 14).padding(.vertical, 9)
                        .background(Theme.ink, in: .capsule)
                }
                .buttonStyle(Press(feel: .primary))
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 13)
        .background(on ? Theme.card : Color.clear, in: .rect(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(pulse ? Theme.ink : on ? Color.clear : Theme.hair, lineWidth: pulse ? 2 : 1.5))
        .shadow(color: Theme.ink.opacity(pulse ? 0.25 : 0), radius: 13)
        .scaleEffect(pulse ? 1.025 : 1)
        .contentShape(.rect)
        .onTapGesture(perform: open)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityHint(on ? "Einzelheiten" : "Verbinden")
        .animation(Theme.spring, value: on)
        .onChange(of: on) { old, new in if !old && new { win() } }
    }

    private func win() {
        withAnimation(.spring(duration: 0.35, bounce: 0.4)) { pulse = true }
        ui.say(source.reward, .link)
        Task {
            try? await Task.sleep(for: .milliseconds(500))
            withAnimation(Theme.spring) { pulse = false }
        }
    }
}

// Ring schließt sich, dann zeichnet sich der Haken; ohne Verbindung ein Plus.
struct Ring: View {
    let on: Bool

    var body: some View {
        ZStack {
            Circle().stroke(Theme.ink.opacity(0.14), lineWidth: 2.5)
            Circle().trim(from: 0, to: on ? 1 : 0)
                .stroke(Theme.ink, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(.spring(duration: 0.7, bounce: 0), value: on)
            Check().trim(from: 0, to: on ? 1 : 0)
                .stroke(Theme.ink, style: StrokeStyle(lineWidth: 2.6, lineCap: .round, lineJoin: .round))
                .animation(.spring(duration: 0.45, bounce: 0).delay(on ? 0.38 : 0), value: on)
            Image(systemName: "plus").font(.system(size: 14, weight: .semibold)).foregroundStyle(Theme.ink3)
                .opacity(on ? 0 : 1)
                .animation(.easeOut(duration: 0.3), value: on)
        }
        .frame(width: 40, height: 40)
        .accessibilityHidden(true)
    }
}

struct Check: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: r.minX + r.width * 0.325, y: r.minY + r.height * 0.5125))
        p.addLine(to: CGPoint(x: r.minX + r.width * 0.4375, y: r.minY + r.height * 0.625))
        p.addLine(to: CGPoint(x: r.minX + r.width * 0.6625, y: r.minY + r.height * 0.3875))
        return p
    }
}

// Zustimmung zur Prognose: erst zeigen, was sie kann und was nicht.
struct ForecastConsent: View {
    @Environment(UI.self) private var ui
    @AppStorage("forecast") private var forecastOn = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Prognose zeigen?").font(.system(size: 22, weight: .heavy)).kerning(-0.6)
            Text("Haze schreibt den Verlauf der letzten Stunden bis zu 60 min fort, gelernt aus deinen eigenen Werten. Sie kennt weder Insulin noch Essen noch Bewegung und erscheint nur, wenn sie rückwärts besser war als einfaches Fortschreiben.")
                .font(.subheadline).foregroundStyle(Theme.ink2)
            Text("Sie ist eine Einordnung, keine Grundlage für Insulin oder Essen.").font(.subheadline).foregroundStyle(Theme.ink2)
            PrimaryButton(title: "Prognose zeigen") {
                forecastOn = true
                ui.close()
                ui.say("Prognose an")
            }
            .padding(.top, 4)
            Button { ui.open(.settings) } label: {
                Text("Nicht jetzt").font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.ink)
                    .frame(maxWidth: .infinity, minHeight: 48)
                    .background(Theme.card, in: .rect(cornerRadius: 15))
            }
            .buttonStyle(Press())
        }
        .padding(.horizontal, 20)
    }
}

// Eine Quelle im Einzelnen: anmelden, Stand, abmelden.
struct SourceDetail: View {
    @Environment(Model.self) private var model
    let id: String
    let back: () -> Void
    let connected: () -> Void
    @State private var user = ""
    @State private var password = ""
    @State private var region = ShareRegion.eu
    @State private var email = ""
    @State private var tandemRegion = TandemRegion.eu
    @State private var busy = false
    @State private var garminLogin = false

    var body: some View {
        Fitting {
            VStack(alignment: .leading, spacing: 10) {
                Button(action: back) {
                    Label("Quellen", systemImage: "chevron.left").font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.ink2)
                }
                .buttonStyle(Press())
                Text(title).font(.system(size: 22, weight: .heavy)).kerning(-0.6).padding(.bottom, 4)
                switch id {
                case "dexcom": dexcom
                case "tandem": tandem
                case "garmin": garmin
                default: health
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 20)
        }
        .sheet(isPresented: $garminLogin) { GarminLoginView() }
        .onChange(of: model.garminName) { old, new in if id == "garmin", old == nil, new != nil { connected() } }
    }

    private var title: String { ["dexcom": "Dexcom Share", "tandem": "Tandem Source", "garmin": "Garmin Connect"][id] ?? "Apple Health" }

    @ViewBuilder private var dexcom: some View {
        if let c = model.credentials {
            info("Angemeldet", c.user)
            info("Region", c.region.label)
            if let e = model.shareError { Text(e).font(.footnote).foregroundStyle(Ink.high) }
            signOut { await model.removeShare() }
        } else {
            field { TextField("Benutzername oder E-Mail", text: $user).textContentType(.username).textInputAutocapitalization(.never).autocorrectionDisabled() }
            field { SecureField("Passwort", text: $password).textContentType(.password) }
            field { Picker("Region", selection: $region) { ForEach(ShareRegion.allCases) { Text($0.label).tag($0) } }.pickerStyle(.menu) }
            if let e = model.shareError { Text(e).font(.footnote).foregroundStyle(Ink.high) }
            PrimaryButton(title: busy ? "Prüfe …" : "Verbinden") {
                guard !user.isEmpty, !password.isEmpty, !busy else { return }
                busy = true
                Task {
                    await model.saveShare(ShareCredentials(user: user.trimmingCharacters(in: .whitespaces), password: password, region: region))
                    password = ""
                    busy = false
                    if model.credentials != nil, model.shareError == nil { connected() }
                }
            }
            .opacity(user.isEmpty || password.isEmpty ? 0.5 : 1)
        }
        note("Für den aktuellen Wert ohne Verzug. In der Dexcom-App muss Teilen eingeschaltet sein. Zugangsdaten liegen nur im Schlüsselbund dieses iPhones und gehen nur an Dexcom.")
    }

    @ViewBuilder private var tandem: some View {
        if let c = model.tandemCredentials {
            info("Angemeldet", c.email)
            info("Region", c.region.label)
            if let n = model.counts?.treatments { info("Pumpeneinträge", "\(n)") }
            if let e = model.tandemError { Text(e).font(.footnote).foregroundStyle(Ink.high) }
            signOut { await model.removeTandem() }
        } else {
            field { TextField("E-Mail", text: $email).textContentType(.username).keyboardType(.emailAddress).textInputAutocapitalization(.never).autocorrectionDisabled() }
            field { SecureField("Passwort", text: $password).textContentType(.password) }
            field { Picker("Region", selection: $tandemRegion) { ForEach(TandemRegion.allCases) { Text($0.label).tag($0) } }.pickerStyle(.menu) }
            if let e = model.tandemError { Text(e).font(.footnote).foregroundStyle(Ink.high) }
            PrimaryButton(title: busy ? "Prüfe …" : "Verbinden") {
                guard !email.isEmpty, !password.isEmpty, !busy else { return }
                busy = true
                Task {
                    await model.saveTandem(TandemCredentials(email: email.trimmingCharacters(in: .whitespaces), password: password, region: tandemRegion))
                    password = ""
                    busy = false
                    if model.tandemCredentials != nil, model.tandemError == nil { connected() }
                }
            }
            .opacity(email.isEmpty || password.isEmpty ? 0.5 : 1)
        }
        note("Für Bolus, Basal und Control-IQ-Modus deiner t:slim X2, ohne PC. Die Tandem-App lädt etwa stündlich hoch, so aktuell sind auch die Pumpendaten hier. Inoffizielle Schnittstelle wie bei tconnectsync. Zugangsdaten liegen nur im Schlüsselbund und gehen nur an Tandem.")
    }

    @ViewBuilder private var garmin: some View {
        if let name = model.garminName {
            info("Angemeldet", name)
            info("Tage", model.garminSyncing ? "lädt …" : "\(model.garminDayCount)")
            if let e = model.garminError { Text(e).font(.footnote).foregroundStyle(Ink.high) }
            PrimaryButton(title: "Neu anmelden") { garminLogin = true }
            signOut { await model.removeGarmin() }
        } else {
            PrimaryButton(title: "Bei Garmin anmelden") { garminLogin = true }
        }
        note("Für HRV, Stress, Body Battery, Schlafwert und Trainingsbereitschaft: Das gibt Garmin nicht an Apple Health weiter. Du meldest dich auf Garmins eigener Seite an; Haze liest und speichert kein Passwort, nur Garmins Sitzung bleibt auf diesem iPhone. Inoffizielle Schnittstelle wie am Desktop.")
    }

    @ViewBuilder private var health: some View {
        PrimaryButton(title: "Zugriff auf Apple Health erlauben") {
            Task { try? await Health.authorize(); await model.refresh(health: true) }
        }
        if let c = model.counts {
            info("Glukosewerte", "\(c.glucose)")
            info("Pulswerte", "\(c.hr)")
            info("Nächte", "\(c.sleeps)")
            info("Trainings", "\(c.activities)")
        }
        note("Haze liest die letzten 98 Tage: Glukose (Dexcom G7, etwa 3 Stunden verzögert), Puls, Ruhepuls, Schritte, Schlaf und Trainings (Garmin Connect). Fehlt etwas, in Health › Teilen › Apps › Haze nachsehen.")
    }

    private func field<C: View>(@ViewBuilder _ c: () -> C) -> some View {
        c().padding(.horizontal, 14).padding(.vertical, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.card, in: .rect(cornerRadius: 12))
    }

    private func info(_ k: String, _ v: String) -> some View {
        HStack { Text(k).foregroundStyle(Theme.ink2); Spacer(); Text(v).font(Theme.mono(13)) }
            .font(.system(size: 15))
            .padding(.horizontal, 14).padding(.vertical, 11)
            .background(Theme.card, in: .rect(cornerRadius: 12))
    }

    private func signOut(_ action: @escaping () async -> Void) -> some View {
        Button { Task { await action() } } label: {
            Text("Abmelden").font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.low)
                .frame(maxWidth: .infinity, minHeight: 46)
                .background(Theme.card, in: .rect(cornerRadius: 15))
        }
        .buttonStyle(Press(feel: .danger))
    }

    private func note(_ s: String) -> some View {
        Text(s).font(.caption).foregroundStyle(Theme.ink3).padding(.top, 4).padding(.horizontal, 2)
    }
}
