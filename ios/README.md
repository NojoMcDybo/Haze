# Haze fürs iPhone

SwiftUI-Oberfläche (iOS 26, Liquid Glass). Gerechnet wird mit der Engine aus `shared/analysis`, die unverändert in JavaScriptCore läuft. Gebaut wird nur im CI, denn es gibt keinen Mac.

## Aufbau

- `engine-entry.mjs` ist der Einstieg für JavaScriptCore:
  - `load()` nimmt Health- und Share-Rohdaten.
  - `analyze()` rechnet 14 oder 90 Tage.
- `engine.mjs` bündelt das mit esbuild zu `Haze/engine.js`. Die Datei ist nicht im Repo.
- Umwandlung und Tests liegen in `shared/sync/health.mjs`, `shared/sync/dexcom-share.mjs` und `tests/ios-engine.test.mjs`.
- `Haze/*.swift` enthält:
  - HealthKit: liest nur, 98 Tage.
  - Dexcom Share: Zugangsdaten nur im Schlüsselbund.
  - JavaScriptCore.
  - die Oberfläche (unten).
- `project.yml` beschreibt das Projekt für XcodeGen. Projekt, `Info.plist` und Entitlements entstehen im CI.

## Oberfläche (0.3)

Entworfen in `docs/design/iphone-vorschau-3.html`, Wert, Kurve, Einstellungen und Meldungen nach Nebel (`app/template.html`).

- `Shell.swift`: drei Seiten (Jetzt, Auswertung, Körper) zum Wischen, gestapelt wie Nebel: die neue Seite kommt mit runder Kante, die alte verschwimmt. Punkte unten. Oben rechts Einstellungen (Regler-Symbol) und Hell/Dunkel. Blätter von unten über verschwommenem Hintergrund. Meldung als Pille unten (1,9 s, wegwischbar, mit Haptik), Hinweis als Karte oben.
- `NowView.swift`: Wert mittig mit gedrehtem Pfeil und Differenz, Verlauf als Punkte (logarithmisch 40–400, Zielband, 70/180/250, Dunst rechts vom letzten Wert). Der Zeitraum 3/6/12/24 h gleitet. Darunter Pumpe, Insulin aktiv, Control-IQ, Belastung, Erholung und Basalbedarf als Zeilen oder Kacheln.
- `AnalysisView.swift`: Satz, Zeitraum 14/30/90 Tage, Zeit im Bereich, dann die Karten vom PC (Tagesprofil, Nächte, Training, Bewegung, Katheter, Wochen und Monate, Was sich wiederholt, Schlaf und Tag, Auffällig, Grenzen), ebenfalls als Zeilen oder Kacheln. Seite Körper: HRV, Schlafphasen, Basalbedarf.
- `SettingsView.swift`: Quellen mit Stand (Ring mit Haken, Leiste „x von 4“). Beim Verbinden schließt sich der Ring, die Leiste leuchtet, eine Meldung kommt. Prognose erst nach Zustimmung, sonst bleibt rechts nur der Dunst.
- Einzelheiten als Blatt, Grafik zuerst (`docs/design/iphone-vorschau-4.html`, Variante B): Pumpe mit Basal der letzten 6 h gegen das Profil, Erholung mit HRV über 14 Nächte sowie Body Battery und Stress seit Mitternacht, Nächte mit tiefstem Wert und Mittel, Training mit Abfall je Sportart. Im Verlauf auf Jetzt zeigt Antippen Wert und Uhrzeit, Halten und Ziehen fährt durch die Werte.
- Farben: Grau aus `src/nojo/nojo-ui.css`; Glukose im Zielbereich auf Jetzt und im Widget weiß bzw. schwarz wie Nebel, in Auswertung und Einzelheiten hellblau; Rot unter 70, Gelb über 180; Schlafphasen, Body Battery und Stress wie am PC (`src/analysis.css`).

## Daten am iPhone

| Quelle | Was | Grenze |
|---|---|---|
| Apple Health (Dexcom G7) | Glukose | etwa 3 h Verzug |
| Dexcom Share | aktueller Wert, letzte 24 h | Teilen muss in der Dexcom-App an sein |
| Apple Health (Garmin Connect) | Puls, Ruhepuls, Schritte, Schlafphasen, Trainings | keine HRV |
| Garmin Connect direkt | HRV, Stress, Body Battery, Schlafwert, Trainingsbereitschaft | Anmeldung selbst auf Garmins Seite (Einstellungen); Haze sieht kein Passwort |
| Widget (`HazeWidget/`) | Wert, Pfeil, 30-min-Tendenz, Belastung | holt Share selbst (Schlüsselbund in der App Group), Rest aus der Momentaufnahme der App (`Snapshot.swift`); Neuladen etwa alle 15–30 min |
| Bluetooth (`HeartRate.swift`) | Live-Puls der Uhr (Herzfrequenz übertragen) | Sekunden; nur bei offener App; speist die Belastungs-Vorschau (`shared/analysis/effort.mjs`) |
| Tandem Source (direkt, `Tandem.swift`) | Bolus, Kohlenhydrate, Basal mit Quelle (Profil/Control-IQ), Modus, Pause, Katheter, Kartusche | etwa stündlicher Upload der Tandem-App; inoffizielle Schnittstelle wie tconnectsync 3.0.3, übersetzt in `shared/sync/tandem-source.mjs` |

## Build und TestFlight

Ein Pull Request baut ohne Signatur und prüft so nur, ob alles kompiliert. Ein Upload startet auf zwei Wegen:

- per Tag: `git tag testflight-<irgendwas> && git push origin testflight-<irgendwas>`
- von Hand: Actions › iPhone › Run workflow

Die Buildnummer ist die Laufnummer.

Einmalig einzurichten:

1. **Identifier:** developer.apple.com › Identifiers › `de.nojo.haze` mit HealthKit.
2. **App:** App Store Connect › neue App, Bundle-ID `de.nojo.haze`. Der Name muss im Store eindeutig sein, etwa „Haze Glukose“. Auf dem iPhone heißt die App trotzdem „Haze“.
3. **Secrets in NojoMcDybo/Haze:** `ASC_KEY_ID`, `ASC_ISSUER_ID`, `ASC_KEY_P8` und `APPLE_TEAM_ID`, dieselben Werte wie im Notch-Repo.
4. **Interne TestFlight-Gruppe:** nach dem ersten Upload anlegen und sich selbst eintragen. Neue Apps haben keine, und ohne sie verteilt TestFlight nichts.
