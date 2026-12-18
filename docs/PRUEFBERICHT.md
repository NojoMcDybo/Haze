# Prüfbericht – Haze 1.1.0 – 20. September 2026

## Umgebung

Windows 11, Build 26200, x64. Node.js 24.19.0 für Tests, Electron 44.4.3. Entwicklung unter eingeschränktem Codex-Sandbox-Desktop. Browseransicht im Codex-Browser geprüft.

## Bestanden

- TypeScript-Prüfung ohne Fehler und produktiver Frontend-Build.
- Sechs automatisierte Testgruppen (`tests/model.test.mjs`): Grenzwerte 69/70/71/179/180/181; identische Einstufung trotz Einheitenwechsel; Rundung 70→3,9 und 180→10,0; fehlende Werte als Gedankenstrich; Sortierung und Deduplizierung; Sensorfehler; Zukunftszeitstempel; Alter ausschließlich aus Messzeit; strikt mehr als zehn Minuten; Delta mit tatsächlichem Abstand; große Datenlücke ohne erfundene Änderungsrate; sichtbare Fensterkoordinaten nach simuliertem Monitorverlust; Authentifizierungsfehler, Netzwerkfehler und leere Serverantwort getrennt.
- Nightscout-Liveabruf gegen die vorhandene Instanz: 304 gültige Messungen, neuester Messwert bei Prüfung ungefähr fünf Minuten alt, keine verworfenen oder zukünftigen Zeitstempel. Messwerte werden nicht im Bericht gespeichert.
- Browser: Dark und Light visuell kontrolliert; Themewechsel; mmol/L-Umrechnung auch an Diagrammgrenzen; Messpunktauswahl mit Maus und Pfeiltaste; Fokus wechselte dabei auf den vorherigen Messpunkt.
- Browser: Minimal-Overlay bei 230×190 CSS-Pixeln visuell geprüft. Haupttext, Sekundärtext und Statusfarben erreichen auf ihren Kartenhintergründen rechnerisch mindestens 5,49:1 Kontrast; dies ersetzt keinen vollständigen Audit aller Zustände.
- Browser: schmale Dashboard-Ansicht bei 390×844 CSS-Pixeln ohne horizontales Überlaufen.
- Browser: Overlay-Verlaufsansicht bei 260×260 CSS-Pixeln zeigt Wert, Trend, Einheit, Messwertalter und Punktkurve. Die ausgelieferte Mindestgröße ist für zusätzliche Fehlerhinweise großzügiger (Verlauf 260×300, Minimal 230×190).
- NSIS-Installer erfolgreich erzeugt. Bezogene NSIS-Binärdatei anhand des in electron-builder hinterlegten SHA-256 geprüft.
- Haze-Testbuild auf dem normalen Windows-Desktop geöffnet: Das reduzierte Widget zeigt Wert, Trend, Einheit und Messwertalter ohne Werkzeugleiste. Die Browser-Konturprüfung zeigt die echte Bézierform in Dark/Light und Klar/Liquid-Glass-Ersatzdarstellung an allen vier Kanten. Die neue Logik verwendet `BrowserWindow.setShape`; transparente Randbereiche bleiben dadurch für Anwendungen darunter durchlässig.
- Normaler Start über die Verknüpfung öffnet das Dashboard; „nur Widget“ wird nur beim `--autostart`-Start berücksichtigt. Ein laufendes Profil mit Sperre/Durchklicken kann über den Infobereich oder das Profil „Arbeit“ wieder bearbeitbar gemacht werden.
- Acht neue Widget-Testgruppen: idempotente Migration der alten `nebel-glucose`-Ablage, hit-test-freie transparente Ecken, vier Kanten/Monitorübergänge/Taskleistenabstand, Layout-Hysterese, direkte Größenanpassung, reduzierte Bewegung und unterbrochene Animationen.

## Implementiert, in dieser Umgebung nicht vollständig abnehmbar

Der Electron-Hauptprozess konnte gestartet werden und stellte die zentrale Webansicht bereit. Electron-Renderer/Tray scheiterten im isolierten Windows-Desktop an `mojo platform_channel: Zugriff verweigert` bzw. den Windows-Sandbox-Zugriffsrechten. Die Schutzmaßnahmen wurden nicht deaktiviert.

Daher nicht als bestanden ausgeben:

- Sichtbares natives Dashboard/Overlay und echtes stufenloses Ziehen an Windows-Fensterrändern.
- Durchklicken, globale Tastenkombination, Tray-Zugriff und Rücksetzen bei tatsächlicher Sperre.
- Fokusbeibehaltung bei Rocket League bzw. einem anderen Spiel, Fenster und randloses Vollbild.
- Gleichzeitiger Themewechsel über mehrere native Fenster.
- Autostart nach echter Windows-Anmeldung; Installation und Deinstallation im normalen Benutzerkonto.
- Reale Monitorwechsel, unterschiedliche DPI-Skalierungen, Standby und Langzeitbetrieb.
- Netzwerkunterbrechung während des laufenden nativen Overlays: Datenlogik geprüft, vollständiges Szenario offen.
- Upgrade einer installierten älteren Version und Erhalt ihrer Einstellungen.
- Vollständiger Screenreader-/Kontrastaudit aller Fehlerzustände. Sichtbare Fokusmarkierungen und textliche Statusmeldungen sind implementiert; grundlegende Tastaturbedienung wurde geprüft.
- Die konkrete Abnahme des neuen nativen Randziehens, der vier Windows-Kanten, der Taskleistenposition und von Rocket League bleibt auf dem Zielrechner erforderlich; der separate Haze-Testbuild konnte nur geöffnet und visuell geprüft werden, nicht in einer echten Spielsitzung.

## Leistung

Eine Stichprobe des Electron-Hauptprozesses ohne funktionierende Renderer ergab ungefähr **102 MiB Arbeitsspeicher** und etwa **eine CPU-Sekunde kumuliert** nach rund 25 Minuten. Das ist **keine valide Messung der vollständigen App** und erlaubt keine Aussage über Gaming oder GPU-Verbrauch.

Verwertbare CPU-, GPU- und Speicherwerte für die komplette App im Leerlauf und während eines Spiels stehen aus. Keine Effizienzwerte erfunden. `desktop/Leistung-messen.ps1` zeichnet nach der Installation CPU und Arbeitsspeicher der Haze-Prozesse über 60 Sekunden auf; GPU und Spielfokus sind zusätzlich über Windows zu prüfen.

## Updates und Veröffentlichung

Keine Veröffentlichungsquelle und kein Codesignatur-Zertifikat vorhanden. Online-Updateprüfung meldet diesen Zustand ausdrücklich. Installer nicht signiert. Keine automatische Veröffentlichung und kein Upload von Gesundheitsdaten.

## Abnahme auf dem Benutzerdesktop

1. Installer starten; Demo ansehen, beide Themes wechseln.
2. Nightscout testen und den Zeitstempel mit der Dexcom-App vergleichen.
3. Overlay in beiden Ansichten ziehen und skalieren, Dashboard schließen; neuen Messwert abwarten.
4. Gaming-Profil wählen, Durchklicken mit Strg+Umschalt+G aus- und einschalten. Im Tray zurücksetzen.
5. Rocket League randlos starten, Alt-Tab prüfen und einen neuen Datenabruf abwarten; Fokus darf nicht wechseln.
6. Startoptionen aktivieren und tatsächliche Windows-Anmeldung prüfen. Nightscout separat starten.
7. Bei Monitorwechsel und Standby die Rückkehr sowie das Messwertalter prüfen.


## Lokales Update 21.09.2026: Autostart und Änderungszahl
- Nightscout-Autostart für das aktuelle Windows-Konto eingerichtet; Haze-Autostart aktiviert.
- Starthelfer gegen laufenden Server geprüft: kein Neustart, erfolgreiche Aktualisierung in Haze. Ein echter Windows-Neustart wurde nicht durchgeführt.
- TypeScript und alle 15 Testgruppen erfolgreich, einschließlich Vorzeichen, Null, mmol/L, veralteter Werte und Messlücken.
- Aktualisiertes app.asar in der installierten App per Hash geprüft. Live-Verbindung ohne Fehler.
- Desktop-Overlay direkt visuell geprüft: kleine Änderungszahl neben der Einheit sichtbar.

## Glasstil und Klammeranzeige
- Änderung direkt hinter dem Wert, kleiner und in Klammern; Mindestbreite berücksichtigt die zusätzliche Zahl.
- Transparente Glasfläche mit gerichteten Reflexen und Glaskante entlang der bestehenden Kontur. Keine native Desktop-Unschärfe oder Lichtbrechung.
- TypeScript, acht Geometrie-Testgruppen und Änderungsberechnung bestanden.
- Installiertes Desktop-Overlay visuell geprüft: 100 (+3), keine abgeschnittene Zahl, Glasstil aktiv, Live-Verbindung ohne Fehler.

Transparenzregler: 0 bis 95 Prozent. Im laufenden UI 0, 95 und 82 Prozent geprüft; 82 Prozent in den gespeicherten Einstellungen bestätigt. Schrift bleibt deckend, Reflexe skalieren mit der Hintergrunddeckkraft. TypeScript und Build erfolgreich.

Transparenzfehler behoben: html/:root hatte weiterhin einen deckenden Hintergrund. Overlay-Dokument, body und root sind jetzt explizit transparent; Farbschema verhindert einen impliziten dunklen Canvas. Installierte App aktualisiert. Native Sichtprüfung zeigt die darunterliegende Spieloberfläche durch das Widget. TypeScript und Build bestanden. Das vorhandene Setup-Paket enthält diesen nachträglichen Fix noch nicht; die installierte App und der Quellcode sind aktualisiert.

Haze 1.2 colorless glass: native addon built (166400 bytes), export smoke test passed, TypeScript and 15 JS/geometry/lifecycle tests passed. Installer built. Full interactive GPU validation was attempted but the desktop launch was blocked by the current approval/usage limit; installer is not installed over the user's running 1.1 version yet.


## Update 1.3.0 – 1. Oktober 2026: Widget-Lab-Integration

Umgebung: Windows 11 x64, Node.js 24.15, Electron 44.4.3, VS Build Tools 18, normaler interaktiver Desktop (kein Sandbox-Desktop). Zwei Monitore (1920×1080 primär, 2560×1440 skaliert).

Bestanden:

- `npm test`: 22 Tests, davon neu: fluide Kontur an allen vier Kanten (bündig, konkave Schultern, transparente Ecken in der Region), Hals verjüngt sich mit dem Abstand, Ziehen/Abreißen/Wiederanhaften an allen vier Kanten inkl. 250-ms-Sperre nach dem Abreißen, Einschwingen auf die Kante, reduzierte Bewegung ohne Timer, Abrissdistanz aus Haftstrecke × Flüssigkeit, keine Andockkante zwischen Monitoren, Notch-Payload (Farben, Trend, Änderung, veraltet, mmol/L), Deduplizierung, einmaliger Alert, TTL-Erneuerung, Abmelden, nicht erreichbare Notch.
- TypeScript-Prüfung und Produktions-Build.
- Natives Glas: Addon gebaut; `create` 0, `configure` 0, Bildzähler steigt, Shader-Selbsttest `test()` = 63 (alle sechs Prüfungen). Vorher `create` = `E_INVALIDARG` (siehe COLORLESS-GLASS.md, Korrektur 1.3).
- Laufende App (Demo, isolierter Datenordner): Glasstatus „Farbloses Glas aktiv“, angedockte Kontur oben mit Schultern, „Vom Rand lösen“ mit Dehnen und Einschwingen, Glas bleibt danach aktiv.
- Notch live: Aktivität `haze-bz` erscheint mit „→ −5 · vor 2 Min.“; nach „Beenden“ entfernt.

Offen: echtes Ziehen mit der Maus an allen Kanten auf dem Zielrechner abnehmen (Gefühl von Flüssigkeit und Haftstrecke), Glas während Rocket League, Mixed-DPI beim Ziehen zwischen Monitoren. Das Widget fehlt mit aktivem Glas absichtlich in Screenshots.


## Branch claude/notch-verlauf - 2. Oktober 2026: Verlauf und Doppelklick in der Notch

Basis: `widget-lab-integration` (PR #1). Nur lokal, nicht gepusht.

Bestanden:

- `npm test`: 38 Tests, davon in `tests/notch.test.mjs` neu oder angepasst: Aktivität `haze:bg` mit Zahlenwert, Trend und Änderung als Zahl, Verlauf `chart` (70/180, 3.9/10 bei mmol/L, Punkte in der Einheit), nur die letzten 24 h (289 Punkte bei 5-Min-Takt), Trend aus Sensor oder nach Dexcom-Schwellen, veraltet ohne Trend und Änderung, einmaliges Abräumen der alten id `haze-bz`, Ereignis „open“ ruft das Dashboard (Altlast beim Start und Neustart der Notch lösen nichts aus).
- TypeScript-Prüfung.

Offen (nur auf dem echten Desktop prüfbar): Doppelklick in der Notch holt das Dashboard nach vorn — aus dem Tray, minimiert und hinter anderen Fenstern; Graph mit echten Nightscout-Werten.


## Branch claude/notch-puls - 2. Oktober 2026: Garmin-Puls in der Notch

Haze schickt den Live-Puls der gekoppelten Garmin als eigene Notch-Aktivität `haze:hr` (Wert, `pulse` für den Herzschlag im Takt, ttl 15 s, Priorität 1 vor Helio). Nur echte Live-Werte: verbunden, höchstens 10 s alt, Hautkontakt nicht als verloren gemeldet. Gesendet wird bei neuem Wert, sonst höchstens alle 5 s; ohne Messung oder bei `notch: false` wird der Eintrag entfernt, beim Beenden ebenfalls.

Bestanden:

- `npm test`: 44 Tests, neu in `tests/notch.test.mjs`: Aktivität aus dem Garmin-Zustand (live, veraltet, ohne Kontakt, Kontakt unbekannt, Klickziel), Senden bei neuem Wert und Wachhalten alle 5 s, Entfernen ohne Messung (nicht doppelt), nichts bei abgeschalteter Notch.

Offen (nur auf dem echten Desktop prüfbar): Puls einer echten Garmin erscheint in der Notch und schlägt im Takt; verschwindet nach Ablegen der Uhr bzw. Trennen.

## Garmin/Notch – Verbindungsreparatur (2026-10-02)

- Ein Verbindungsbesitzer im Dashboard; alte Listener werden beim Abbruch/Trennen entfernt. GATT-Aufbau endet nach 20 Sekunden mit einer erneuten Verbindungsmöglichkeit. Spät abgeschlossene alte Versuche dürfen keine Messwerte veröffentlichen.
- Bluetooth-Verfügbarkeit wird vor der Suche geprüft. Keine automatische zweite Kopplung durch Notch: Haze bleibt Pulsquelle, Notch erhält weiterhin nur `haze:hr` über localhost.
- Notch verwirft auch zukünftige/ungültige Puls-Zeitstempel. Keine Glättung oder Manipulation echter hoher Pulswerte.
- Optionaler Standard-Bluetooth-Akkustand, sofern von der Uhr angeboten, mit Kennzeichnung „beim Verbinden gelesen“. Er ist kein Body-Battery-Wert.
- Tests: Abbruch, Timeout, erneutes Verbinden ohne doppelte Listener, unveränderte Sequenz 72/75/68, nicht verfügbarer Adapter, bestehende Notch-Verträge.
- Offen: echter Vergleich Forerunner-Anzeige vs. Haze vs. Notch; physisches Wiederverbinden und Verfügbarkeit des Akkudienstes. Ein Softwaretest ersetzt diesen Gerätevergleich nicht.

Weitere Garmin-Statistiken: Der Herzfrequenzdienst enthält keine Schritte, Body Battery, Stress- oder Schlafdaten. Garmin Health API bietet synchronisierte Daten nach Freigabe (https://developer.garmin.com/gc-developer-program/health-api/). Connect IQ SensorHistory erlaubt geräteabhängige Verlaufsdaten auf der Uhr (https://developer.garmin.com/connect-iq/api-docs/Toybox/SensorHistory.html); dafür wäre eine eigene Uhren-App mit separatem Transport nötig. Es wurde keine ungeprüfte Cloud-Anmeldung oder zweite konkurrierende BLE-Verbindung ergänzt.

## Branch claude/plan-datenanalyse – 7. Oktober 2026: Datenbank, Nachholen, Analyse-Engine

Plan und Entscheidungen: `docs/PLAN-DATENANALYSE.md`.

### Bestanden

- `npm test`: 75 Tests grün, davon neu `tests/analysis.test.mjs` (12) und `tests/data.test.mjs` (8). Abgedeckt: Ortszeit über beide Zeitumstellungen; Quantile, Ränge mit Bindungen, Spearman, FDR, reproduzierbarer Zufall; Quellenpriorität (Share vor Clarity vor Pumpe); zeitgewichtete Konsens-Kennzahlen (TIR/TBR/TAR, GMI, CV, GRI, 14 Tage/70 %); Episoden mit 15-min-Beginn/-Erholung und Lückenabbruch; AGP; Kompressionstief erkannt, langsames Tief / Tief mit KH / Tagestief nicht; Aktivitätskontext; Nächte ohne Garmin (0–6 Uhr); Basal aus Raten; eingebaute Zusammenhänge in 90 Tagen künstlicher Daten gefunden, reines Rauschen ergibt keinen Hinweis; keine Hinweistexte zu Insulin/KH; Datenbank-Schema, Upsert, Laden, Sicherung, Aufbewahrung; Nightscout-Sync mit Cursor und nur GET; tconnectsync-Formate (aus dessen Quellcode `parser/nightscout.py`); Clarity-CSV englisch/deutsch inkl. mmol/L und Low/High; Garmin-Normalisierung (angenommene Formate); Tagesplan Garmin; Lücken pro Tag mit Aufgeben nach zwei Versuchen.
- `npx tsc --noEmit` und `npm run build` ohne Fehler.
- Electron-Laufzeit (`ELECTRON_RUN_AS_NODE`): `node:sqlite` (SQLite 3.53) ohne Flag, Clarity-Import von 5760 Werten, Analyse im Worker-Thread (90 Tage ≈ 0,25 s), Lückenerkennung, tägliche Sicherung.
- Echte App mit `--smoke` und isoliertem `NEBEL_DATA_DIR`: Hauptprozess startet mit Datenservice; über die lokale Webansicht `analysis` (30 Tage, Demo) und `sync-now` erfolgreich; Sicherung angelegt.
- Browser-Vorschau (`?preview=1`): Auswertung dunkel/hell, 14/90 Tage, schmale Ansicht 375 px ohne horizontales Überlaufen; Einstellungen › Daten rendert. Bereichsfarben mit dem dataviz-Validator geprüft (hell und dunkel bestanden; Kontrastwarnung ausgeglichen durch immer sichtbare Prozentwerte).

### Offen (braucht Zugangsdaten oder echten Desktop)

- Nightscout-Sync gegen die echte lokale Instanz (lief bei der Prüfung nicht).
- Clarity-Export mit echter Datei (deutsche Spaltennamen sind aus Erfahrungswerten abgeleitet).
- Dateidialoge (Clarity-Import, Pfadwahl) und Garmin-Fenster nur auf dem echten Desktop prüfbar.

### Garmin Connect mit echtem Konto (7. Oktober 2026, abends)

- Anmeldung im Testfenster (Garmin-Seite, Nojo selbst). Die Web-App liegt inzwischen unter `/app/`; die Daten-API unter `https://connect.garmin.com/gc-api/` antwortet nur mit den Headern der Web-App (u. a. `Connect-Csrf-Token`), ohne sie 403. `/modern/` liefert nur HTML. Abruf aus dem Electron-Hauptprozess (`session.fetch`) wird mit 403 abgelehnt, im Seitenkontext klappt er.
- Alle 15 Probe-Endpunkte HTTP 200 (Tageswerte, Schlaf, Stress, Body Battery, Puls, Schritte, Intensitätsminuten, Atmung, SpO2, HRV, Trainingsbereitschaft, Trainingsstatus, Aktivitäten, Schlaf und Tageswerte vor 180 Tagen). Sieben Nächte hintereinander in 12 s ohne Drosselung.
- `shared/sync/garmin-connect.mjs` gegen die echten Antworten: keine fehlenden Felder; Schlafphasen-Kodierung (0 tief, 1 leicht, 2 REM, 3 wach) minutengenau gleich den Garmin-Summen; Body-Battery- und Stressspalten jetzt über die Deskriptor-Listen der Antwort.
- `desktop/garmin-connect.cjs` Ende-zu-Ende in Electron mit der gespeicherten Sitzung: 5 Tage in 36 s nach `haze.db` (5 Tage, 5 Nächte, 109 Schlafphasen, 3276 Pulswerte, 4451 Stress/Body-Battery/Schritt-Werte). Aktivitätenliste über ein Jahr: 21 Läufe, Format passt.
- Rohantworten und Testsitzung liegen außerhalb des Repos unter `D:\Dev\_spike-data\garmin`.

### Tandem entfernt (8. Oktober 2026)

Auf Nojos Wunsch aus Sicherheitsgründen: kein tconnectsync-Start, keine Tandem-Einstellungen, keine Tandem-Lückenplanung (`desktop/tandem.cjs`, `shared/sync/tandem.mjs` gelöscht). Lücken werden erkannt und per Clarity-Import gefüllt. `npm test` danach 74 grün, `npx tsc --noEmit` und Build fehlerfrei.

## Branch claude/tandem-sicher-a – 11. Oktober 2026: Tandem sicher (PR A)

Plan: `docs/PLAN-TANDEM-SICHER.md`.

### Bestanden
- `npm test`: 80 grün, neu `tests/tandem.test.mjs` (6): Pfad-Whitelist; Geheimnis, Host, Größe, JSON; Einmal-Geheimnis und Port je Lauf verschieden; Bolus/Basal/Schlafmodus/Alarm/Katheterwechsel/CGM/Akkustand/Profil landen in `haze.db` mit Quelle „pump“; „letzter Upload“ je eventType und Zeitraum; Löschen ersetzter Modi; erneutes Senden verdoppelt nicht; Protokoll-Maskierung (auch URL-kodiert); Kindumgebung ohne fremde Variablen und ohne Token-Cache; Laufplanung.
- `npx tsc --noEmit`, Build.
- Sperrdatei: frische Umgebung mit `--require-hashes --no-deps --only-binary=:all:` installiert tconnectsync 3.0.3, `pip check` ohne Fehler.
- Echter Ablauf mit `desktop/tandem.cjs` (Node, isolierter Ordner): Installation über Haze in 25 s; `tconnectsync --check-login` gegen den Haze-Empfänger: Nightscout-Teil ohne Fehler, Tandem lehnt den absichtlichen Test-Zugang ab; Passwort und E-Mail nicht im Protokoll; Arbeitsordner danach leer.

### Offen (braucht Nojos Tandem-Zugang)
- Anmeldung und erster Abgleich mit echtem Konto; Prüfung der übernommenen Bolus-, Modus- und CGM-Daten.
- Einstellungen › Daten › Tandem in der installierten App (Eingabe, Einrichten, Prüfen, Einschalten).

## Branch claude/garmin-mehr – 11. Oktober 2026: Mehr Garmin-Daten (PR B)

### Bestanden
- `npm test`: 82 grün. Neu bzw. ersetzt in `tests/data.test.mjs`: Abrufplan je Datenart (Überlappung komplett, fertige Tage übersprungen, nur fehlende/vorläufige Arten), zusätzliche Tages- und Nachtwerte, Epochen, unsichere SpO2-Werte verworfen, Tageszeile auch ohne Zusammenfassung, Trainingsreihen ohne GPS (keine Koordinate mehr im JSON), Neuauswertung aus Rohdaten, `meta`.
- Aufbereitung gegen echte Antworten: Tag 6. Oktober mit Atmung 13, SpO2 96, Bereitschaft 90 (HIGH), Status DETRAINING; Nacht mit SpO2 96/78, Atmung 12, Schlafstress 20, 50 unruhige Momente; 1.500 Epochen; echtes Training: 842 Pulswerte, 841 Tempo-, 835 Leistungs-, 842 Höhenwerte; nach `stripLocation` keine Koordinate in den Rohdaten.
- `npx tsc --noEmit`, Build.

### Offen
- Ende-zu-Ende-Abruf mit echtem Konto in Haze (Testsitzung abgelaufen).

## Branch claude/auswertung-pumpe – 11. Oktober 2026: Auswertung mit Pumpen- und Garmin-Zusatzdaten (PR C)

### Bestanden
- `npm test`: 84 grün. Neu: künstliche Daten mit Katheter-Effekt, Sportmodus, Schlafmodus, Alarmen, Schlaf-Zusatzwerten und Bereitschaft (eigener Zufallsstrom, übrige Daten unverändert); gefunden werden „nächtliche Schwankung ↔ unruhige Momente“ und „Katheter-Alter ↔ Mittelwert“; Sportmodus zeigt kleineren Abfall; Katheter-Alter am Wechseltag 0, nach 2 Tagen 2, älter als 10 Tage nicht gezählt; Hinweise ohne getrennte Drittel werden unterdrückt.
- `npx tsc --noEmit`, Build; Vorschau 90 Tage: Trainingskarte mit Sportmodus-Vergleich, neue Karte „Glukose nach Katheter-Tag“, Nachttabelle mit Alarmen und SpO2; 375 px ohne horizontales Überlaufen.

### Offen
- Mit echten Pumpen- und Garmin-Daten (nach Tandem-Anmeldung in der App).

## Branch claude/analyse-seite – 11. Oktober 2026: Auswertung als zweite Seite

- Dashboard in zwei Seiten (`src/Pager.tsx`): „Jetzt“ und „Auswertung“. Wechsel per Ziehen mit gedrückter linker Maustaste, Touchpad- oder Touch-Wischen, Reiter in der Werkzeugleiste und Strg+←/→. Die Höhe folgt der aktiven Seite; ein Klick nach dem Wischen löst nichts aus; Bedienelemente (Knöpfe, Zeitbereich, Messpunkte) starten kein Wischen. Die Auswertung lädt erst beim ersten Öffnen.
- Vorschau geprüft: Ziehen nach links → Auswertung (lädt, Höhe 1.899 px), Ziehen nach rechts → zurück, Strg+→/← wechseln; 375 px: Reiter in eigener Zeile, kein horizontales Überlaufen. `npm test` (84), `npx tsc --noEmit`, Build.
- Offen: Wischen mit dem Touchpad in der installierten App.

## Branch claude/langzeit – 11. Oktober 2026: Langzeit (PR D, 1.9.0)

### Bestanden
- `npm test`: 92 grün; neu `tests/longterm.test.mjs` (8 Tests):
  - **Theil-Sen** ist robust gegen Ausreißer.
  - **Mann-Kendall** liefert p = 1 bei konstanten Werten.
  - **Wendepunkt** wird auf ±3 Tage gefunden. Reines Rauschen und AR(1) 0,7 ohne Bruch erzeugen keinen Scheinbruch.
  - **Zeitraum-Vergleich** ist kalibriert: höchstens 18 von 200 Intervallen ohne 0 bei gleicher Verteilung (Autokorrelation 0 und 0,4).
  - **Künstliche Daten mit 240 Tagen:**
    - Der Wendepunkt im Mittelwert wird auf ±7 Tage gefunden.
    - Der Trend „fallend“ wird erkannt.
    - Der Wochen-Zusammenhang „mehr Schritte ↔ niedrigerer Mittelwert“ wird erkannt.
    - Es gibt 9 Monate mit korrekten Teilmonaten.
  - **Verschiebung in den letzten 4 Wochen** wird als „klar niedriger“ eingeordnet.
  - **Bei 10 Tagen** gibt es keine Vergleiche, Trends oder Zusammenhänge, dafür einen Hinweis.
  - **Gleichzeitige Veränderungen:** Ein Schritt-Sprung erscheint am Wendepunkt.
- **Simulation** mit 200 Läufen (siehe `docs/PLAN-LANGZEIT.md`):
  - Wendepunkte: höchstens 1,5 % Scheinbrüche.
  - Zeitraum-Vergleich: Der Block-Bootstrap hatte 13 % Fehlalarme und wurde durch ein AR(1)-korrigiertes t-Intervall ersetzt (3 bis 8 %).
- **Kopie der echten Datenbank:** 4 gültige Tage. Die Langzeit zeigt dafür keine Vergleiche und keine Trends, sondern einen Hinweis, ohne Fehler.
- `npx tsc --noEmit`, Build.
- **Vorschau** (240 künstliche Tage):
  - Wochenverlauf mit Trendlinie und Wendepunkt „ab 17.07.“.
  - Vergleichstabelle, Wendepunkte, Wochen-Zusammenhänge, Monatstabelle.
  - 375 px im hellen Theme ohne Überlaufen. Die Tabellen scrollen in sich; die Karten Training, Nächte und Katheter ragten vorher 9 px über den Rand, das ist behoben.
- **Nebenbei behoben:**
  - Die inaktive Seite des Pagers war nicht `inert`: React 19 ignoriert `inert=""`, jetzt ist es ein Boolean.
  - Eine Fehlergrenze um die Auswertung verhindert, dass ein Darstellungsfehler das Dashboard leert. Gefunden durch einen echten Absturz in der Entwicklung.

### Offen
- Langzeit mit mehreren Monaten echter Daten: Garmin- und Tandem-Nachladen sowie Clarity-Export.

## Branch claude/bedienung – 12. Oktober 2026: Absturz beim Beenden, Seitenwechsel wie Nebel, Datenquellen (1.9.1)

### Bestanden
- **Absturz „statement has been finalized“ behoben.** Beim Beenden schloss Haze die Datenbank, behielt aber den Verweis darauf. Ging danach das Garmin-Pulsfenster zu, fragte die Statusmeldung die geschlossene Datenbank ab, und der Hauptprozess stürzte ab.
  - Fix: `DataService.close` setzt `db` vorher auf `null`, der Statuszugriff ist abgesichert, `store.close` ist doppelt aufrufbar.
  - Regressionstest in `tests/data.test.mjs`.
- **Seitenwechsel nach Nebel** (`src/Pager.tsx`, siehe `docs/UI-ENTSCHEIDUNGEN.md`). In der Vorschau geprüft:
  - Touchpad (`wheel` mit `deltaX`): Die Seite folgt (75 % → 0 %), die untere wird unscharf und blasser, rastet ein und wird danach ausgeblendet. Am linken Rand federt sie auf 112 % und zurück.
  - Maus-Ziehen wechselt die Seite, Reiter und Höhe folgen.
  - Die Verschiebung steht in Prozent: Eine erste Fassung in Pixeln war beim Laden kurz falsch.
- **Datenquellen-Kacheln** oben auf der Auswertung. Tandem klappt dort auf; 375 px ohne Überlaufen.
- **Aufklappbare Erklärungen und Hinweise** (`src/More.tsx`).
- `npm test`: 93 grün, `npx tsc --noEmit`, Build.

### Offen
- Wischen mit Touchpad und Maus in der installierten App: flüssig? Wie fühlt sich die Unschärfe auf der RX 6700 XT an?
- Beim Maus-Ziehen erschien das Vorschau-Bildschirmfoto vergrößert; Layout und Breiten blieben gemessen korrekt. In der App prüfen.

## Branch claude/muster – 12. Oktober 2026: Muster (PR E, 1.10.0)

### Bestanden
- `npm test`: 100 grün. Neu sind 7 Tests in `tests/patterns.test.mjs`:
  - Fisher-Test mit bekannten Werten.
  - Tagestypen: zwei Verläufe werden getrennt (Silhouette über 0,5) und als „Höher abends“ und „Ruhiger Tag“ benannt; Trainingstag ist gemeinsames Merkmal. Reines Rauschen ergibt keine Typen, unter 28 Tagen „zu wenige Daten“.
  - k-Medoids ist reproduzierbar.
  - In künstlichen Daten werden die Regeln „Training → Tief in der Nacht“ und „ohne Sportmodus → Tief“ gefunden und **bestätigt**. Beide eingebauten Infekt-Tage sind ungewöhnlich.
  - Ohne Pumpe gibt es keine Sportmodus-Regel.
  - Die Mindeststreuung verhindert Fehlalarme bei meist 0 % unter 70.
  - Das Gedächtnis behält „zuerst gesehen“ und zeigt verschwundene Regeln.
- **Zwei Fehler in der Entwicklung gefunden:**
  - „zu ein Tief“ ist sprachlich korrigiert.
  - Bei der Zeit unter 70 galt wegen einer Streuung von 0 jeder Tag mit einem Tief als ungewöhnlich. Behoben mit Mindeststreuung und „außerhalb des 28-Tage-Bereichs“.
- `npx tsc --noEmit`, Build.
- **Vorschau mit 240 künstlichen Tagen:** 2 bestätigte Regeln, 4 ungewöhnliche Tage. Tagestypen gibt es in den Demodaten nicht (Silhouette 0,22). Mit getrennten Testverläufen gerendert: zwei Kacheln mit Mini-Verlauf, Anteil, Zeit im Bereich und gemeinsamem Merkmal.

### Offen
- Muster mit echten Daten. Das Gedächtnis füllt sich erst über mehrere Auswertungen.

## Branch claude/prognose – 12. Oktober 2026: Prognose-Experiment Teil 1 (1.11.0)

### Bestanden
- `npm test`: 105 grün; neu `tests/forecast.test.mjs` (5 Tests):
  - Raster und Lücken.
  - AR lernt einen bekannten Koeffizienten (0,8) zurück.
  - Das gelernte Modell schlägt die Fortschreibung bei Dynamik; bei einem reinen Zufallsweg bleibt es bei der Fortschreibung.
  - Die Prognose hat 12 Punkte mit wachsendem Band; bei Werten älter als 12 min oder zu wenig Daten gibt es keine Prognose.
  - **Das Band ist ehrlich:** In der Woche nach der Prüfung, die das Modell nicht kannte, liegen 70–90 % der echten Werte darin.
- Kopie der echten Datenbank: Die Prüfung läuft (262 Startpunkte). Das AR-Modell hat noch zu wenige zusammenhängende Wochen, deshalb wird die Fortschreibung gezeigt.
- `npx tsc --noEmit`, Build.
- **Vorschau:**
  - Karte mit Urteil, Fehlertabelle und Bestätigungsschritt.
  - Nach dem Einschalten erscheint im Verlauf die Linie mit Band hinter der „jetzt“-Linie, beschriftet „Experiment · nicht belastbar“.

### Offen
- Teil 2: TTM bzw. Chronos-Bolt als ONNX (Export mit Python und PyTorch nötig).
- In der App: Prognose mit echten Live-Werten.

## Branch claude/prognose-ttm – 12. Oktober 2026: Prognose-Experiment Teil 2, IBM TTM (1.12.0)

### Bestanden
- `npm test`: 108 grün. Neu:
  - **`tests/ttm.test.mjs`:** Prüfsummen stimmen; das Modell rechnet 12 Werte, ein ruhiger Verlauf bleibt ruhig; eine veränderte Modelldatei wird abgelehnt.
  - **`tests/forecast.test.mjs`:** Ein Modell von außen wird nur mit 30 h am Stück geprüft und dann auf denselben Startpunkten wie die übrigen. Live gibt es ohne passenden Pfad keine Prognose.
- **Test** (`D:\Dev\_tools\ttm-spike`, nicht im Repo): 7 TTM-Varianten verglichen (Tabelle in `docs/PLAN-LANGZEIT.md`); Export mit Gleichheitsprüfung; onnxruntime-web in Node mit identischem RMSE (17,8) wie Python.
- **Analyse-Thread** in Node, in Electron (`ELECTRON_RUN_AS_NODE`) und **aus `app.asar` eines lokal gepackten Builds** (`electron-builder --dir` in einen eigenen Ordner, kein Installer):
  - Prüfung 4,1 s.
  - TTM 16,2 / AR 16,7 / Fortschreibung 18,9 mg/dL bei 30 min.
  - Live-Pfad mit 12 Werten.
- **Echte DB-Kopie:** TTM bleibt mangels 30 h am Stück außen vor (51 Startpunkte); gezeigt wird die Fortschreibung.
- `npx tsc --noEmit`, Build. Das Paket wächst um etwa 20 MB (WASM 14,2 MB, Modell 5,8 MB).

### Offen
- Installierte App mit echten Live-Werten. TTM kommt erst ins Spiel, wenn haze.db genug zusammenhängende Tage hat (Nightscout lückenlos, Clarity-Import).

## Branch claude/animation – 12. Oktober 2026: Bewegung (1.13.0)

### Bestanden
- `npm test`: 108 grün, `npx tsc --noEmit`, Build.
- **Vorschau** (das Fenster war verdeckt, die Bildwiederholung also pausiert):
  - Karten auf der sichtbaren Seite erscheinen; Karten unterhalb des sichtbaren Bereichs und auf der zweiten Seite warten, bis sie sichtbar werden.
  - Neuester Messwert mit Ring.
  - Kennzahlen springen bei verdecktem Fenster sofort auf den neuen Wert (14 → 90 Tage: 89 → 90 %). **Gefunden und behoben:** Vorher blieben Werte bei verdecktem Fenster auf dem alten Stand stehen.
  - „Bewegung reduzieren“ (`data-motion=reduced`): Animationen `none`, Übergänge 0.
  - Rückfall: Sichtbare Karten werden spätestens nach einer Sekunde gezeigt.

### Offen
- Die sichtbaren Animationen selbst (Gleiten, Zoom, Morph, Zeichnen) im sichtbaren Fenster bzw. in der installierten App ansehen.

## Branch claude/koerper – 12. Oktober 2026: Schlaf und Tag (1.14.0)

### Bestanden
- `npm test`: 112 grün. Neu sind 4 Tests in `tests/body.test.mjs`:
  - Zeitfenster.
  - Nacht mit Phasen und Glukose, Tag mit Verläufen; ohne Schlaf nur der Tag.
  - „Höher, niedriger, üblich“ gegen die mittlere Hälfte der 28 Tage davor.
  - `store.body` ohne Trainingsdetails.
- **Kopie der echten Datenbank** (82 Tage Garmin):
  - Nacht zum 11.10.: 7,4 h, Schlafwert 87, 13 Phasen, Glukose 100 % im Bereich.
  - Tag: 480 Body-Battery-Werte, 95 Stress-Fenster, 24 Stunden Schritte.
  - Kacheln: HRV und Schlafwert höher als üblich.
  - Analyse-Thread: 0,1 s; ältere Tage (15.08.) lassen sich laden.
- **Vorschau:** Nacht- und Tageskarte, 4-Wochen-Kacheln, Blättern zwischen Tagen. Das Schlafband auf „Jetzt“ erscheint im 24-Stunden-Verlauf („Schlaf 23:20 bis 07:10“).
- `npx tsc --noEmit`, Build.

### Offen
- In der installierten App mit echten Daten ansehen.

## Branch claude/koerper-ansicht – 12. Oktober 2026: Schlaf und Tag mit Farbe, Vergleich und Durchschnitt (1.15.0)

### Bestanden
- **Farben** mit dem dataviz-Validator geprüft:
  - Schlafphasen in der Reihenfolge Wach, REM, Leicht, Tief: hell und dunkel ALLE PASS. Die erste Wahl Tief = Violett scheiterte dunkel an Blau/Violett (CVD ΔE 1,9), deshalb Tief = Türkis.
  - Body Battery gegen Stress: alle Paare PASS. Grün für Schritte scheiterte gegen Orange (CVD ΔE 3,2), deshalb sind die Schritte neutral.
  - Helle Stufen unter 3:1 (Gelb, Magenta, Türkis) sind durch Legende und Beschriftung abgedeckt.
- `npm test`: 113 grün. Neu ist der Durchschnitt: Anteile ergeben 100 %, der Nachtbeginn ist leicht/tief, die Quartile sind geordnet, nachts gibt es keine Schritte, und „üblich“ schließt den Tag selbst aus.
- **Kopie der echten DB:** Durchschnitt über 14 Nächte in 0,1 s (Ø 8,9 h, Tief 58 min, REM 106 min); 30 Tage mit 29 Nächten über den Analyse-Thread.
- **Vorschau** dunkel und hell: Nacht (farbige Phasen, Tief rot markiert, übliches Band, Balken „diese Nacht gegen üblich“), Tag (Streifen mit üblichen Bändern), Ø 14 Tage, Kacheln mit Vergleichsbalken.
  - **Gefunden und behoben:** Die Tagesgrafik war zu knapp bemessen, der Schritte-Streifen ragte hinaus.
  - **Gefunden und behoben:** Mit „Bewegung reduzieren“ verschwanden alle sich zeichnenden Linien (seit 1.13), weil der Startzustand „unsichtbar“ stehen blieb. Jetzt ist die Ruhelage sichtbar, nur die Animation beginnt unsichtbar.

### Offen
- In der installierten App mit echten Daten ansehen.

## Branch claude/bewegung-puls – 15. Dezember 2026: Bewegung im Alltag aus dem Dauerpuls (1.16.0)

### Bestanden
- **App-Test mit Kopie der echten DB** (43.972 Glukosewerte ab 15.07., 127.703 Pulswerte, 202 Nächte): Zeitraum 7/14/30/90 Tage, Langzeit, Prognose (ohne TTM), Schlaf und Tag (Tag und Ø 14) laufen ohne Fehler und ohne NaN. 90 Tage dauern 1,2 s wie vorher. Der Dauerpuls kostet also keine spürbare Zeit.
- **Dev-App** (Playwright `_electron`, `NEBEL_DATA_DIR` = Kopie, Einstellungen ohne Zugangsdaten): Auswertung 14 und 90 Tage, Schlaf und Tag, Muster, Langzeit und Prognose werden angezeigt. Keine Konsolen- oder Seitenfehler.
- **Neu: Karte „Bewegung im Alltag“.** Phasen ab 90 bpm über mindestens 15 min (Lücken bis 5 min). Phasen während aufgezeichneter Trainings zählen nicht doppelt. Gezeigt wird die Glukose-Steigung dabei (CGM 10 min versetzt) gegen Ruhe zur gleichen Uhrzeit an ±1/2/3/7 Tagen mit Puls unter 95, aufgeklappt zusätzlich nach Startwert.
  - Echte Daten über 160 Tage: Gehen (n = 67, Puls ~100) −6 mg/dL je 10 min, in Ruhe +0,2. Nach Startwert: unter 120 −1, 120–180 −8, ab 180 −12.
  - Test mit Lücke im Puls, Mindestdauer, Ruhevergleich, Startwert-Band und Ausschluss bei Trainings.
- **Gefunden und behoben:** In der Langzeitansicht stand „151 Tage mit Glukosedaten seit 22.05.26“, also dem ersten Garmin-Tag. Die Glukose beginnt aber erst am 15.07. Jetzt steht dort `firstGlucoseDay`, abgesichert mit einem Test.
- **Gefunden und behoben:** Ein gerundeter Nullwert erschien als „+0“.
- `npm test` 115 grün, `tsc` sauber, `npm run build` sauber.

### Befunde in den Daten (ohne Code)
- Seit 12.07. wurden in Garmin keine Trainings aufgezeichnet. Die Synchronisierung läuft aber (zuletzt 15.12.). Die Trainingskarte bleibt deshalb leer.
- Tandem ist auf diesem PC nicht eingerichtet, es gibt keine Insulin- und Mahlzeitdaten. Die Bewegungswerte lassen sich deshalb nicht vom Bolus trennen. Die Karte sagt das.
- Infekt-Frühzeichen (Ruhepuls ≥ +4 bpm und HRV ≤ −10 % gegen den 28-Tage-Median): kein einziger Tag in 192 Tagen. Ruhepuls und Glukose hängen kaum zusammen (Spearman −0,13). Ohne echte Fälle wurde nichts gebaut.

### Offen
- In der installierten App nach dem Merge ansehen. Die Browser-Vorschau zeigt nur den leeren Zustand, weil die Demodaten keinen Dauerpuls haben.

## Branch claude/icon-dunst – 16. Dezember 2026: neues App-Icon „Dunst mit h“ (1.16.1)

### Bestanden
- Neue Vorlage `desktop/icon.svg` (1024 px, Vektor): Tagesprofil als zwei Dunstbänder in Zielband-Blau, die Medianlinie bildet das h, der Punkt ist der aktuelle Wert. Der Grund ist neutral (#2a2a2f → #121214), der alte grüne Unterton ist weg. Ausgewählt aus acht Richtungen und sechs Verzerrungsgraden (gewählt: 0 %).
- `tools/render-icon.cjs` erzeugt daraus mit Electron offscreen `desktop/icon.png` (256, Tray/Fenster), `desktop/icon-1024.png` (iOS, Store) und `desktop/nebel.ico`. Das ICO enthält 256 als PNG, 16–128 als 32-Bit-Bitmap, weil GDI+ kleine PNG-Einträge nicht zeichnen kann (geprüft: `System.Drawing.Icon` zeichnet alle sechs Größen).
- `npm test` grün.

### Offen
- Installer-Icon, Taskleiste und Tray auf dem echten Desktop ansehen (nach Release).

## Branch claude/widget-fluessig – 17. Dezember 2026: Fensterknöpfe, Widget über Spielen, Leistung (1.16.2)

Gemeldet: Minimieren und Maximieren reagieren nicht, das Widget lässt sich manchmal nicht verschieben, Spiele im Vollbild springen aufs Widget oder in den Fenstermodus, der Mauszeiger flackert zwischen Pfeil und Greifhand.

- **Fensterknöpfe:** Die Glaspille liegt über der ziehbaren Kopfzeile, ohne `no-drag`. Geprüft mit `WM_NCHITTEST` an den Knopfstellen: Die installierte 1.16 meldet bei Minimieren und Maximieren `HTCAPTION` (2), der Branch überall `HTCLIENT` (1).
- **Flackern:** Im Modus Durchklicken leitete Haze Mausbewegungen ans Widget weiter (`forward:true`), dann setzte die Seite ihren Greif-Cursor über dem Fenster darunter. Die Weiterleitung entfällt. Außerdem hat das native Glas bei jedem Bild der Desktop-Duplizierung `SetWindowPos` aufgerufen, auch bei reinen Mausbewegungen. Jetzt verschiebt es sich nur, wenn Lage oder Reihenfolge wirklich falsch sind, und überspringt Bilder ohne neuen Bildinhalt (`LastPresentTime == 0`).
- **Spiele:** Neues `busy()` im Glasmodul (`SHQueryUserNotificationState`). Bei Vollbild-App, D3D-Vollbild oder Präsentationsmodus pausiert das Glas, und das Widget wird nicht mehr jede Sekunde nach vorn geholt.
- **Verschieben:** Im Profil „Gaming“ ist das Widget gesperrt und durchklickbar, so wie gewollt. Ein Fehler der Fensterkontur schaltete bisher dauerhaft auf Durchklicken, jetzt hebt er sich beim nächsten erfolgreichen Zeichnen auf. Der Doppelklick wird erst beim Loslassen entschieden: Klick und danach Drücken und Ziehen bleibt ein Ziehen und öffnet nicht mehr das Dashboard.
- **Doppelklick auf den großen Wert im Dashboard** blendet das Widget ein oder aus.
- **Leistung:** Das Dashboard läuft ohne Hintergrund-Drosselung (Garmin-Bluetooth). Minimiert oder im Tray rechnete es darum jede Sekunde neu und zeichnete Endlos-Animationen (Wisch-Pfeile, Schimmer). Der Hauptprozess meldet jetzt die Sichtbarkeit, und die Seite hält beides an. Gemessen mit dem Demo-Datenordner, CPU-Anteil aller Kerne über 20 s: Dashboard-Renderer 1,1–1,3 % sichtbar, minimiert 0,02 %; GPU-Prozess 0,4 % → 0,04 %. Laut CPU-Profil kostete JavaScript kaum etwas (≈ 30 ms in 6 s), der Rest war Zeichnen. `Leistung-messen.ps1` sucht jetzt auch den Prozessnamen `Haze`.
- Tests: 117 grün, `tsc` sauber, Glasmodul neu gebaut, `smoke.cjs` grün, Glas im Dev-Lauf aktiv.
- **Offen, nur am echten Desktop prüfbar:** Ziehen mit der Maus, ob der Cursor ruhig bleibt, und Verhalten mit einem echten Vollbild-Spiel (exklusiv und randlos).

## Branch claude/darstellung-iphone – 17. Dezember 2026: Darstellung aus der iPhone-App (1.17.0)

Nojos Wunsch: die Entscheidungen der iPhone-App zu Gestaltung und Anordnung auch am PC, zum Beispiel die Änderung neben dem Pfeil. Einzelheiten stehen in `docs/UI-ENTSCHEIDUNGEN.md` unter 1.17.

- Wert mit gedrehtem Pfeil und Änderung; Verlauf logarithmisch mit 250, Dunst und vollen Stunden; dritte Seite „Körper“; „Dazu“ als Zeilen oder Kacheln; Kopf mit Regler-Symbol und Hell/Dunkel-Schalter; Quellen mit Ring und Leiste.
- Fehler nebenbei behoben: Der Seitencontainer ließ sich per Fokus waagerecht verschieben (`overflow:hidden` statt `clip`). Nach einem Klick in „Dazu“ stand die Seite halb verrutscht.
- Geprüft in der Browser-Vorschau (`?preview=1`), hell und dunkel: Jetzt, Auswertung, Körper, Umschalter Zeilen/Kacheln, Hell/Dunkel-Schalter. `tsc` sauber, 117 Tests grün.
- **Offen:** Ansicht in der installierten App mit echten Daten (Puls, letzte Nacht, Quellen-Animation beim echten Verbinden). Das Widget behält seine bisherige Darstellung.


## Branch claude/widget-verdeckung – 17. Dezember 2026: Widget lässt sich nicht ziehen (1.17.1)

Nojo: Der Cursor zeigt über dem Widget die Hand, aber das Widget lässt sich nicht verschieben. Durchklicken ist dabei aus.

- **Ursache:** Chromiums Verdeckungserkennung unter Windows. Legt sich ein bildschirmfüllendes Fenster über das Widget (Spiel im Vollbild, Bildschirm-Overlay), markiert Chromium die Zeichenfläche des Widgets als verborgen. Das Kindfenster `Chrome_RenderWidgetHostHWND` steht dann auf `visible=False`. Danach wird sie nicht zuverlässig wieder sichtbar. Eine verborgene Ansicht verwirft alle Eingaben: Das Bild bleibt stehen, der Cursor zeigt noch die Hand, aber kein Ziehbefehl kommt im Hauptprozess an.
- **Nachgestellt:**
  - im installierten 1.17.0: zweimal Ziehen ohne Wirkung, Kindfenster verborgen, Durchklicken nachweislich aus;
  - in der Entwicklerkopie mit eigenem Datenordner: vorher sichtbar, nach 3 s bildschirmfüllendem Fenster verborgen.
- **Behebung:** `app.commandLine.appendSwitch('disable-features','CalculateNativeWinOcclusion')`. Derselbe Test lässt die Zeichenfläche danach sichtbar.
- **Nebenbei:** Die Zeile „Widget“ unter „Dazu“ zeigt jetzt „sichtbar“ oder „ausgeblendet“ und darunter, ob das Widget frei verschiebbar, gesperrt oder durchklickbar ist (mit Tastenkürzel). Vorher stand dort nur „an“ oder „aus“, und das ließ sich als Durchklicken lesen.
- **Folge:** Ein ganz verdecktes Dashboard zeichnet weiter. Ein minimiertes oder verstecktes pausiert wie bisher (`data-hidden`).
- `tsc` sauber, 117 Tests grün.
- **Offen (nur am echten Desktop):** Nach einem Vollbild-Spiel das Widget ziehen.

## Branch claude/desktop-icon – 18. Dezember 2026: Desktop-Icon nach Updates (1.17.1)

Nojo: Beim Update soll auch das Icon auf dem Desktop aktualisiert werden.

- **Befund:**
  - Die installierte `Haze.exe` (1.17.0) trug das Standard-Icon von Electron. Der Bildvergleich ergab denselben Hash wie `electron.exe`.
  - Die Desktop-Verknüpfung zeigt auf `Haze.exe,0`, also auf dieses Icon. Sie stammt vom 2. Oktober.
  - Ursache ist `signAndEditExecutable: false` aus dem ersten Commit (Werkzeugbeschränkung der damaligen Umgebung). Damit schrieb electron-builder weder das Icon noch die Versionsangaben in die exe. Das neue Icon aus #35 erschien deshalb nur in Fenster und Tray.
- **Behebung:**
  - `signAndEditExecutable: true`. Signiert wird weiter nicht: kein Zertifikat, `CSC_IDENTITY_AUTO_DISCOVERY=false`.
  - Neu `build/installer.nsh` mit `customInstall`. Bei Installation und Update ruft der Installer `SHChangeNotify(SHCNE_ASSOCCHANGED)` auf. Windows verwirft damit zwischengespeicherte Icons, und die bestehende Verknüpfung zeigt sofort das neue Icon.
- **Geprüft:** Lokaler Testbuild in einen Scratch-Ordner, nicht installiert. Die exe trägt das Haze-Icon (anderer Hash, Bild geprüft). NSIS baut fehlerfrei. electron-builder bindet `build/installer.nsh` laut Quelltext (`NsisTarget.js`, `installSection.nsh`) für Installation und Update ein.
- **Offen (nur am echten Desktop):** Nach dem Update auf 1.17.1 zeigt die Desktop-Verknüpfung das Haze-Icon. Sollte Windows es doch noch zwischenspeichern, hilft einmal Abmelden und wieder Anmelden.

## Branch claude/widget-klick – 18. Dezember 2026: Klicks auf das Widget wurden verschluckt (1.17.2)

**Korrektur zu 1.17.1:** Die Verdeckungserkennung war nicht die Ursache. Die „verborgene“ Zeichenfläche (`Chrome_RenderWidgetHostHWND visible=False`) hat auch das Dashboard, und das funktioniert normal. Der Schalter `CalculateNativeWinOcclusion` ist wieder entfernt.

- **Ursache:**
  - Das Widget-Fenster ist nicht aktivierbar (`focusable:false`), damit es Spielen nicht den Fokus nimmt. Chromium beantwortet `WM_MOUSEACTIVATE` für solche Fenster mit `MA_NOACTIVATEANDEAT` (4) und verwirft damit den Klick.
  - Windows fragt nur nach, wenn ein Fenster eines anderen Prozesses im Vordergrund ist. Deshalb ging es manchmal (Haze-Dashboard aktiv) und meist nicht (Desktop, Discord, Claude aktiv).
  - Nojo hat „Fenster beim Darüberfahren aktivieren“ eingeschaltet (`ActiveWindowTracking=1`, nach vorne holen, 500 ms). Auf dem Weg zum Widget über dem Desktop wird so praktisch immer der Desktop aktiv.
  - Der Hand-Cursor täuschte: Windows zeigt den zuletzt gemeldeten Cursor weiter.
- **Nachgestellt am installierten 1.17.1:**
  - A: Desktop aktiv → Ziehen ohne Wirkung, auch kein Doppelklick.
  - B: Haze-Dashboard aktiv → Ziehen wirkt.
  - `WM_MOUSEACTIVATE` direkt an das Fenster gesendet → 4.
- **Behebung:**
  - Neue Funktion `clickable(hwnd)` im nativen Modul. Sie klinkt sich per `SetWindowSubclass` vor Chromium in das Widget-Fenster ein und beantwortet `WM_MOUSEACTIVATE` mit `MA_NOACTIVATE`. Der Klick wird zugestellt, aktiviert wird nichts.
  - `main.cjs` ruft das beim Anlegen des Widget-Fensters auf. Fehlt das Modul, bleibt alles wie bisher.
- **Geprüft:**
  - Entwicklerkopie mit Nojos Widget-Einstellungen und eigenem Datenordner: `WM_MOUSEACTIVATE` → 3, das installierte 1.17.1 zur gleichen Zeit → 4.
  - Mit dem Desktop als aktivem Fenster und beiden Dashboards minimiert bewegt sich das Widget der Kopie (709,247 → 745,276).
  - Smoke-Test des Moduls inklusive ungültiger Fenster, `tsc` sauber, 117 Tests grün.
- **Offen (nur am echten Desktop):** Mit dem Spiel im Vordergrund das Widget ziehen. Ob das randlose Spiel bei Enter weiter aus dem Vollbild fliegt, ist ein eigenes Thema und noch nicht untersucht.

## Branch claude/buehne-kein-vollbild – 18. Dezember 2026: Haze hielt sich selbst für ein Vollbild-Spiel (1.17.3)

Nojo: Kein Liquid Glass mehr, auch wenn es eingestellt ist. In Rocket League verschwindet das Widget im Vollbild.

- **Ursache Glas:**
  - Bei automatisch ausgeblendeter Taskleiste ist der Arbeitsbereich so groß wie der Monitor (1920×1080). Erkennt Haze das Auto-Hide nicht, füllt die Widget-Bühne den ganzen Monitor.
  - Ein „immer oben“-Fenster in Monitorgröße wertet Windows als Vollbild-Programm (`SHQueryUserNotificationState` = 2). Haze pausierte deshalb sein eigenes Glas („Vollbild-Anwendung: Glas pausiert“) und holte das Widget nie mehr nach oben. Andere Programme schalten bei diesem Zustand ebenfalls in den Spielmodus, zum Beispiel unterdrückte Benachrichtigungen.
  - Nachgestellt am installierten 1.17.2: mit Widget Zustand 2, Widget ausgeblendet Zustand 5, wieder eingeblendet 2.
- **Behebung:** `widget-controller.cjs`. Würde die Bühne den ganzen Monitor bedecken, bleibt unten 1 px frei. Neuer Test „Bühne bedeckt nie den ganzen Monitor“.
- **Geprüft:**
  - Entwicklerkopie mit diesem Stand, installiertes Widget ausgeblendet: Zustand 5.
  - 118 Tests grün, `tsc` sauber.
- **Rocket League:** Das Widget über einem Vollbild-Spiel zu halten verlangt, es regelmäßig nach oben zu holen. Genau das warf Spiele aus dem Vollbild und ist deshalb seit 1.16.2 im Vollbild ausgesetzt. Durch den Selbst-Fehler war es zuletzt dauerhaft aus. Wie Rocket League sich mit 1.17.3 verhält, ist offen und nur am echten Desktop prüfbar.

## Branch claude/ueber-vollbild – 18. Dezember 2026: Einstellung „Über Vollbild-Spielen anzeigen“ (1.18.0)

Nojo: In Rocket League verschwindet das Widget im Vollbild.

- **Neue Einstellung `overFullscreen`** (Widget › Bedienung) und neuer Profilschlüssel.
  - Ist sie an, holt Haze das Widget auch dann jede Sekunde nach oben, wenn Windows ein Vollbild-Programm meldet.
  - Ist sie aus, bleibt es beim ruhigen Verhalten seit 1.16.2, denn das Hochholen kann manche Spiele aus dem Vollbild werfen.
  - Das Glas bleibt im Vollbild in beiden Fällen pausiert.
- **Standard:**
  - Profil Gaming an, Arbeit aus.
  - Bestehende Einstellungen ohne den Schlüssel folgen dem aktiven Profil. Wer im Profil Gaming ist, hat die Einstellung nach dem Update also an.
  - Eine ausdrückliche Wahl hat Vorrang.
  - In der Webansicht ist der Schalter gesperrt, wie die anderen Windows-Funktionen.
- **Geprüft:**
  - Neuer Migrationstest (Gaming an, Arbeit aus, ausdrückliche Wahl, Profilschlüssel, Idempotenz), 119 Tests grün, `tsc` sauber.
  - Schalter in der Browser-Vorschau unter Bedienung sichtbar.
- **Offen (nur am echten Desktop):** Rocket League im Vollbild. Bleibt das Widget sichtbar, und bleibt das Spiel im Vollbild?
