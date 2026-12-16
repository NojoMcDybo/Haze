import SwiftUI

struct SettingsView: View {
    @Environment(Model.self) private var model
    @State private var user = ""
    @State private var password = ""
    @State private var region = ShareRegion.eu
    @State private var saving = false
    @State private var email = ""
    @State private var tandemPassword = ""
    @State private var tandemRegion = TandemRegion.eu
    @State private var savingTandem = false
    @State private var garminLogin = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    if let c = model.credentials {
                        LabeledContent("Angemeldet", value: c.user)
                        LabeledContent("Region", value: c.region.label)
                        if let e = model.shareError { Text(e).foregroundStyle(Ink.high) }
                        Button("Abmelden", role: .destructive) { Task { await model.removeShare() } }
                    } else {
                        TextField("Benutzername oder E-Mail", text: $user)
                            .textContentType(.username).textInputAutocapitalization(.never).autocorrectionDisabled()
                        SecureField("Passwort", text: $password).textContentType(.password)
                        Picker("Region", selection: $region) { ForEach(ShareRegion.allCases) { Text($0.label).tag($0) } }
                        Button(saving ? "Prüfe …" : "Speichern") {
                            saving = true
                            Task {
                                await model.saveShare(ShareCredentials(user: user.trimmingCharacters(in: .whitespaces), password: password, region: region))
                                password = ""
                                saving = false
                            }
                        }
                        .disabled(user.isEmpty || password.isEmpty || saving)
                    }
                } header: {
                    Text("Dexcom Share")
                } footer: {
                    Text("Für den aktuellen Wert ohne Verzug. In der Dexcom-App muss Teilen eingeschaltet sein. Zugangsdaten liegen nur im Schlüsselbund dieses iPhones und gehen nur an Dexcom.")
                }

                Section {
                    if let c = model.tandemCredentials {
                        LabeledContent("Angemeldet", value: c.email)
                        LabeledContent("Region", value: c.region.label)
                        if let n = model.counts?.treatments { LabeledContent("Pumpeneinträge", value: "\(n)") }
                        if let e = model.tandemError { Text(e).foregroundStyle(Ink.high) }
                        Button("Abmelden", role: .destructive) { Task { await model.removeTandem() } }
                    } else {
                        TextField("E-Mail", text: $email)
                            .textContentType(.username).keyboardType(.emailAddress).textInputAutocapitalization(.never).autocorrectionDisabled()
                        SecureField("Passwort", text: $tandemPassword).textContentType(.password)
                        Picker("Region", selection: $tandemRegion) { ForEach(TandemRegion.allCases) { Text($0.label).tag($0) } }
                        Button(savingTandem ? "Prüfe …" : "Speichern") {
                            savingTandem = true
                            Task {
                                await model.saveTandem(TandemCredentials(email: email.trimmingCharacters(in: .whitespaces), password: tandemPassword, region: tandemRegion))
                                tandemPassword = ""
                                savingTandem = false
                            }
                        }
                        .disabled(email.isEmpty || tandemPassword.isEmpty || savingTandem)
                    }
                } header: {
                    Text("Tandem Source")
                } footer: {
                    Text("Für Bolus, Basal und Control-IQ-Modus deiner t:slim X2, ohne PC. Die Tandem-App lädt etwa stündlich hoch, so aktuell sind auch die Pumpendaten hier. Inoffizielle Schnittstelle wie bei tconnectsync. Zugangsdaten liegen nur im Schlüsselbund und gehen nur an Tandem.")
                }

                Section {
                    if let name = model.garminName {
                        LabeledContent("Angemeldet", value: name)
                        LabeledContent("Tage", value: model.garminSyncing ? "lädt …" : "\(model.garminDayCount)")
                        if let e = model.garminError { Text(e).foregroundStyle(Ink.high) }
                        Button("Neu anmelden") { garminLogin = true }
                        Button("Abmelden", role: .destructive) { Task { await model.removeGarmin() } }
                    } else {
                        Button("Bei Garmin anmelden") { garminLogin = true }
                    }
                } header: {
                    Text("Garmin Connect")
                } footer: {
                    Text("Für HRV, Stress, Body Battery, Schlafwert und Trainingsbereitschaft: Das gibt Garmin nicht an Apple Health weiter. Du meldest dich auf Garmins eigener Seite an; Haze liest und speichert kein Passwort, nur Garmins Sitzung bleibt auf diesem iPhone. Inoffizielle Schnittstelle wie am Desktop. Puls, Schritte und Trainings kommen weiter aus Health.")
                }
                .sheet(isPresented: $garminLogin) { GarminLoginView() }

                Section {
                    Button("Zugriff auf Apple Health erlauben") {
                        Task { try? await Health.authorize(); await model.refresh(health: true) }
                    }
                    if let c = model.counts {
                        LabeledContent("Glukosewerte", value: "\(c.glucose)")
                        LabeledContent("Pulswerte", value: "\(c.hr)")
                        LabeledContent("Nächte", value: "\(c.sleeps)")
                        LabeledContent("Trainings", value: "\(c.activities)")
                    }
                } header: {
                    Text("Apple Health")
                } footer: {
                    Text("Haze liest die letzten 98 Tage: Glukose (Dexcom G7, etwa 3 Stunden verzögert), Puls, Ruhepuls, Schritte, Schlaf und Trainings (Garmin Connect). Fehlt etwas, in Health › Teilen › Apps › Haze nachsehen.")
                }

                Section {
                    Toggle("Simulierte Daten", isOn: Binding(get: { model.simulate }, set: { on in Task { await model.setSimulation(on) } }))
                } header: {
                    Text("Entwicklermodus")
                } footer: {
                    Text("Zeigt 98 erfundene Tage mit Glukose, Pumpe, Schlaf, Trainings und einer simulierten Uhr (Puls um 140), ganz ohne Konten. Gespeicherte Zugangsdaten bleiben unberührt. Keine echten Messwerte.")
                }

                Section {
                    LabeledContent("Version", value: "\(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "") (\(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? ""))")
                } footer: {
                    Text("Beobachtungen in deinen eigenen Daten, kein Medizinprodukt und keine Therapieempfehlung.")
                }
            }
            .scrollContentBackground(.hidden)
            .background(Backdrop())
            .navigationTitle("Einstellungen")
        }
    }
}
