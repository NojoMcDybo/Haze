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

## Live-Aktivität, Widgets, Siri, Vorlesen (0.4)

Entworfen in `docs/design/widget-vorschau.html`. Gezeigt werden nur Daten und Auswertungen, keine Ratschläge.

- **Eine Live-Aktivität** (`LiveAttributes.swift`, `Live.swift`, Ansicht `LiveCard.swift`, im Widget `HazeWidget/LiveActivity.swift`):
  - `mode` wechselt zwischen Training, Ketone, Basal, Nacht und Glukose. Neu starten geht nur bei offener App, danach wechselt nur der Inhalt.
  - iOS beendet eine Live-Aktivität nach 8 h. Haze startet sie bei offener App ab 6 h neu (hält dann die Nacht) und schickt einmal eine Mitteilung, wenn sie im Hintergrund abgelaufen ist; Antippen öffnet Haze und startet sie neu. Ohne Push-Server geht ein Neustart im Hintergrund nicht. Der Wert bleibt auf dem gesperrten iPhone sichtbar (Nojos Wunsch).
  - Es läuft die oberste eingeschaltete Ansicht, deren Bedingung zutrifft. Ketone greift ab 250 mg/dl oder bei „Krank“.
  - Sperrbild in klein, mittel und groß. „Groß“ zeigt 3 h linear über die volle Breite.
  - In der Dynamic Island ist links und rechts wählbar.
  - `.small` für CarPlay und den Smart Stack der Uhr zeigt 2 h linear.
  - Nach 15 min ohne neuen Wert ist der Wert durchgestrichen.
- **Einstellungen › Live-Aktivitäten** (`LiveSettings.swift`): Reihenfolge am Griff, Schalter, Ansicht je Aktivität mit Vorschau.
- **Widgets** (`HazeWidget/`):
  - Sperrbild rund mit 5-Minuten-Ring und rechteckig mit Alter und IOB, beide mit den Zuständen „veraltet“ und „privat“;
  - Erholung (Basalbedarf, HRV, Ruhepuls);
  - Schlaf + Glukose (Schlafprofil wie Health, Phasen aus `shared/sync/health.mjs` `lastNight`);
  - StandBy mit 3/6/12/24 h und etwa 36 Punkten, nachts #b8332a.
- **Morgenmeldung** (`MorningNote.swift`, `shared/analysis/morning.mjs`):
  - HRV, Ruhepuls, Schlaf und Insulin von gestern, je gegen den Median der 14 Tage davor;
  - eingeklappt nur als Text, aufgezogen als vier Kacheln mit den letzten sieben Morgen (`HazeNotify/`, App-ID `de.nojo.haze.notify` mit App Group).
  - Ausgelöst wird sie, sobald Health die Nacht liefert (Schlafende, auch erst nach dem Garmin-Sync) und Haze läuft. Ein Auslöser über den ersten Puls in Health ist nicht gebaut.
- **Schnellwahl** (`QuickMenu.swift`, `haze://schnellwahl`): Training starten oder beenden, Basal, Krank, Nacht, Keton, Wert vorlesen.
  - Steuerelemente fürs Kontrollzentrum und die Aktionstaste stehen in `HazeWidget/Controls.swift` und öffnen die App über `OpenHazeIntent`.
- **Siri** (`SiriValue.swift`): „Haze-Wert“ antwortet mit Wert, Richtung und Änderung, der Ausschnitt zeigt die letzte Stunde.
- **Vorlesen** (`Speaker.swift`):
  - nur über Kopfhörer, AirPods oder CarPlay;
  - mischt sich in andere Wiedergabe und macht sie kurz leiser;
  - regelmäßig oder sofort ab ± N mg/dl.
- **Symbole:** `node ios/icons.mjs` erzeugt `FolioIcons.swift` aus `ICONS` der Vorlage (Nojo Folio, 24er Raster, Linie 1,6).

**Offen, nur auf dem iPhone prüfbar:**
- wie oft iOS die App über den Puls weckt;
- Ansichtswechsel im Hintergrund;
- das Aussehen in Dynamic Island und CarPlay (das iPhone 13 hat keine Dynamic Island);
- StandBy nachts (rendert iOS dann nicht vollfarbig?);
- das Alter „vor m:ss“ (`Age` in `Haze/LiveCard.swift`, zählt per Systemuhr hoch) auf Sperrbild, Insel, CarPlay, StandBy und Widgets: ob die Breite passt;
- StandBy über die ganze Breite (`LiveStandBy` in `HazeWidget/LiveActivity.swift`): erscheint nur, solange eine Live-Aktivität läuft; das StandBy-Widget allein hat nur die halbe Breite;
- ob ♥︎ in der Mitteilung als Schriftzeichen erscheint;
- Siri-Sätze auf Deutsch;
- die Ansage bei gesperrtem iPhone;
- G7 direkt: ob Haze sich an die Verbindung hängt, alle 5 min geweckt wird und ob die Alarme der Dexcom-App unverändert kommen; ob die Werte zu Share passen (Zeile unter dem Schalter);
- Verbindung zur Pumpe: ob Haze die Verbindung der Tandem-App findet, die Tandem-App ungestört bleibt (auch nach einem Abbruch), Haze gesperrt geweckt wird und die Warnung nach 10 min kommt und bei Rückkehr verschwindet.

**Platzhalter:** die Bedingungen „Nacht am Ladekabel“ und „Training läuft“ (= Uhr verbunden).

**Wartet auf Nojo:**
- Schalter „auch in Nightscout“: braucht Schreibrechte und ist deshalb nicht gebaut.

## Mahlzeit erfassen (0.5)

Vorlage: `docs/design/mahlzeit-vorschau.html` (Runde 6), Grundlage: Bericht „Mahlzeiten Erkennung für Haze“ (Stufen 1–3, Teil von 4).

- **Glas-Leiste** unten auf „Jetzt“ (`MealRecorder` in `Haze/MealViews.swift`), links der rote Aufnahmeknopf, rechts das Mikro.
  - Roten Knopf halten (`RecordControl`): Der Start kommt beim Aufsetzen des Fingers, mit Haptik und Federn. Das Mikro läuft sofort, bis zum ersten Kamerabild steht „Mikro läuft · Kamera startet“.
  - Beim Halten rutscht das Mikro nach außen und wird zum Ziel mit Schloss (`LockTarget`). Den Knopf dorthin ziehen (ab 80 %) rastet ein. Danach heißt der rote Knopf „Stopp · auswerten“, und das Mikro schaltet zwischen Video und nur Ton um.
  - Loslassen ohne Einrasten führt zum Ergebnis.
  - Mikro direkt halten (`MicControl`, `DictationCard` in `Haze/MealDictation.swift`): Diktat ohne Kamera. Eine Karte fährt von unten hoch. Nach oben ziehen stellt fest. „Fertig“ zieht die Karte über den ganzen Bildschirm.
  - Unter 0,4 s passiert bei beiden Knöpfen nichts.
  - Lebensmittel sind im Satz farbig unterstrichen (KH blau, Fett gelb, Eiweiß rosa) und erscheinen als Marken mit Menge oder „Menge?“.
- **Ablauf:** Die Schrittleiste Aufnahme · Ergebnis · Verlauf zeigt, wo man steht.
  - Im Ergebnis fliegen die Marken an ihre Zeilen, dann zählen die Summen hoch.
  - „Eintragen“ wird grün, die Nährwerte fliegen in den Verlauf, die Kurven wachsen, danach erscheinen die Ringe und die Liste.
  - Direkt nach dem Eintragen, vor dem Bolus, zeigt der Verlauf die Glukose bis jetzt. Danach folgen das Schema, das Mittel ähnlicher Mahlzeiten mit deren Kennzahlen und der KH-Faktor jetzt (nur privat).
- **Aufnahme** (`Capture`): Vision sucht Barcodes (Open Food Facts) und den Teller.
  - ARKit misst den Tellerdurchmesser per Raycast auf der Tischebene und zählt 32 Sektoren rundherum.
  - Bis zu 12 Bilder als JPEG ohne EXIF.
  - Spracherkennung auf dem Gerät, wenn iOS sie anbietet.
- **Zuordnung** (`Assistant` in `Haze/Meals.swift`): die KI sagt nur, was und wie viel (wie Daedalos `/eintraege`).
  - Zuerst Apple Foundation Models auf dem Gerät (nur Text).
  - Bilder nur mit eigenem Claude-Schlüssel (Schlüsselbund, `WhenUnlockedThisDeviceOnly`). In die Cloud gehen nur Bilder, Gesagtes und Tellermaß.
- **Nährwerte:** BLS 4.0 (`shared/food/bls.json`, Max Rubner-Institut, kostenfrei mit Quellenangabe) und Open Food Facts (ODbL).
  - Spanne je Herkunft: feste Annahme, nicht gemessen.
  - FPE nur als Nährwert.
- **Eintragen:** Gespeichert wird nur auf diesem iPhone, ohne iCloud-Backup. KH, Fett, Eiweiß und kcal gehen als Lebensmittel nach Health.
- **Verlauf** (`shared/analysis/meal.mjs`, `MealPanel`):
  - Glukose ab 30 min vorher.
  - Bolus aus dem Tandem-Export (±45 min, manuell, jeder nur einmal). Pumpen-KH ohne Eintrag als eigene Mahlzeit.
  - Aufnahme-Schema wie Daedalos `curves.js` und Mittel ähnlicher Mahlzeiten.
  - Kacheln: Anstieg, Spitze, später Anstieg, Zeit im Ziel. Fenster 2, 3 oder 4 Stunden.
- **KH-Faktor** (`shared/analysis/carbfactor.mjs`), **nur privat, nicht veröffentlichen** (laut Bericht die Grenze zum Medizinprodukt):
  - Je Mahlzeit: „gebolt“ (KH / Bolus) und „laut Verlauf“ (KH / Insulin, das nach 3 h gebraucht war, mit ISF aus der Pumpe).
  - „Jetzt“: Median der letzten 14 Tage aus Mahlzeiten mit ähnlicher Belastung (Garmin-Trainingslast ab 70, sonst ab 30 Trainingsminuten), daneben der Faktor aus der Pumpe, 7 Tagesbalken.
  - Faktor und ISF stammen aus der Tandem-Bolusanfrage. Feldnamen und Skalierung sind am echten Export ungeprüft.
- **Regel:** keine Dosis, keine Hinweise zum Insulin, keine Übergabe an Pumpe oder Rechner. Aus dem Faktor rechnet Haze keine Einheiten.

**Feinschliff (Runde 7, `docs/design/feinschliff-vorschau.html`):**
- **Knopf frei:** Aufnahmeknopf und Mikro schweben ohne graue Kapsel, mit weichem Schatten; die Seite blendet unten aus.
- **Keine Überschneidung:** In der Videoaufnahme endet die Zeile „Du sagst“ 16 pt über einer festen Knopfzone (200 pt), höchstens drei Zeilen, ältere Wörter fallen oben weg. Im Diktat ist das Schloss kürzer und bleibt in der Knopfzone (210 pt).
- **Diktat und Video flüssiger** (`Listener`, `Capture` in `Haze/MealCapture.swift`):
  - Audio-Sitzung und Engine starten und stoppen auf einer eigenen Warteschlange, nicht mehr beim Aufsetzen des Fingers auf dem Haupt-Thread.
  - Beim Stoppen wartet Haze auf das letzte Ergebnis der Erkennung (bis 2 s) statt nach 600 ms abzubrechen. Vorher fehlte oft das letzte Wort.
  - Der Mikropegel geht höchstens 30-mal je Sekunde an die Oberfläche und wird nur noch in den Ton-Balken gelesen (vorher zeichnete die ganze Leiste ~47-mal je Sekunde neu).
  - ARKit liefert die Bilder auf eine eigene Warteschlange; Vision und JPEG laufen mit höchstens zwei Aufträgen, damit ARKit seine Bildpuffer zurückbekommt.
- **„Apfel“ wird gefunden und die Suche ist sichtbar** (`Meals.hear`, `assign`): Live-Zuordnung ab einem Wort mit 3 Buchstaben (vorher ab 7 Zeichen), mit Marke „sucht …“; was während einer Zuordnung dazukommt, wird danach noch zugeordnet. Das Ergebnis öffnet sofort mit „Haze ordnet „…“ zu“ und wer zuordnet; beim Sprechen Erkanntes steht schon als Zeile da. Liefert die Zuordnung nichts, sagt Haze das und zeigt Treffer der gesagten Wörter aus dem BLS zum Antippen.
- **Ohne Scrollen:** Ergebnis mit vier Nährwert-Kacheln, nur die Liste der Bestandteile scrollt, „Eintragen“ fest unten, Quellen hinter dem ⓘ. Der KH-Faktor steht nicht mehr im Ergebnis, nur im Verlauf.
- **Verlauf:** Aufbau in rund 0,9 s statt 2,6 s (alles überlappt), Kennzahlen als 2 × 2 Kacheln, Bestandteile als Zeile mit Blatt, Löschen im Menü ···.
- **Verlauf auf „Jetzt“** (`Haze/GlucoseChart.swift`, `shared/analysis/timeline.mjs`):
  - Wischen verschiebt bis 48 h zurück. Langsam losgelassen gleitet er aus und rastet nahe „jetzt“ mit Haptik ein; ein schneller Schwung nach links fliegt ganz zurück. Kein eigener Knopf dafür; unter der Zeitwahl steht der gezeigte Zeitraum.
  - Das Wischen ist eine UIKit-Geste, die nur waagerecht beginnt; die Seiten wechselt man außerhalb des Graphen. Tippen zeigt einen Wert, Halten fährt durch die Werte.
  - Schlaf mit Phasen über die ganze Höhe des Graphen (wie Health, Wach orange), Training als grüner Schleier.
  - Essen und Bolus in einer Spur darunter, mit feiner Linie durch den Graphen; Antippen zeigt Name, Menge und Uhrzeit.
- **Zeitwahl:** „Std“ steht nur im gewählten Feld und rutscht beim Wechsel mit (`Seg(unit:)`).

**Runde 8:**
- **Ganzes Diktat:** `Listener` sammelt Abschnitte (`Said` mit Zeit ab Start). Zuerst `SpeechTranscriber` (iOS 26); fehlt das deutsche Modell, lädt iOS es im Hintergrund und die ältere Erkennung hängt Abschnitte nach Pausen aneinander. Lange Diktate werden kleiner statt abgeschnitten.
- **Zuordnung Satz für Satz** auf dem Gerät (`Assistant.chunks`, `Meals.merge`); mit Bildern Zeitpunkte von Bildern und Gesagtem an Claude (`Assistant.prompt(said:…)`, `Assistant.pick`). Beim Sprechen nimmt die Aufnahme zusätzliche Bilder.
- **Protokoll** (`MealStep`, `StepRow`): live im Ergebnis, danach „So wurde ausgewertet“.
- **Graph:** alle Berührungen in `ChartTouch` (UIKit); Spur ohne überlappende Zahlen, Antippen zeigt alles bis 12 min zusammen.

**Runde 9 und 10:**
- **Auswertung hängt nicht mehr:** `Listener.stop` wartet höchstens 2,5 s; Modellaufrufe mit Zeitlimit (`Meals.deadline`).
- **Suche:** BLS-Rangfolge in `shared/food/foods.mjs`; Online-Ergänzung über Open Food Facts (`Meals.offSearch`); Etikett (`NutritionLabel.swift`, Vision mit Kontrollrechnung); eigene Produkte (`own-foods.json`); Apple schlägt Suchbegriffe vor (`Assistant.terms`), Claude schätzt als letzter Ausweg (`Assistant.estimate`).
- **Werte von Hand:** `NutritionEditor.swift`, erreichbar über langes Drücken auf eine Zeile.
- **Zurück:** Ergebnis → Aufnahme (ergänzt), Verlauf → Ergebnis (`Meals.reopen`, „Eintragen“ ersetzt).
- **Führung beim Filmen:** `PlateRing` um den Teller im Bild (ARKit-Projektion), Marken für Gesagtes mit Bild, ein Hinweis zur Zeit.

**Offen, nur auf dem iPhone prüfbar:**
- Wischen im Graphen gegen Seitenwechsel und senkrechtes Scrollen; Schwung und Einrasten mit Haptik.
- „Apfel“ allein: kommt die Marke, und stimmt das Ergebnis?
- Kamera, Barcode und Sprache zugleich (Ruckeln, Wärme).
- Läuft das Mikro sofort, auch während ARKit startet?
- Genauigkeit des Tellermaßes aus 20–40 cm.
- Findet die Teller-Erkennung den Teller?
- Halten und Ziehen beim Öffnen der Ansicht.
- Zuordnung durch das Apple-Modell auf Deutsch.
- Antwort der Claude-API.
- `ObjectCaptureSession.isSupported` auf dem iPhone 16 (Einstellungen › Mahlzeit).

**Nicht gebaut:**
- Volumen aus Tiefe und Posen.
- Striche um den Teller im Kamerabild.
- Rückfragen und Favoriten.
- Kamera-Taste und „Zwei Knöpfe“ (nicht gewählt).

## Daten am iPhone

| Quelle | Was | Grenze |
|---|---|---|
| Apple Health (Dexcom G7) | Glukose | etwa 3 h Verzug |
| Dexcom Share | aktueller Wert, letzte 24 h | Teilen muss in der Dexcom-App an sein |
| Apple Health (Garmin Connect) | Puls, Ruhepuls, Schritte, Schlafphasen, Trainings | keine HRV |
| Garmin Connect direkt | HRV, Stress, Body Battery, Schlafwert, Trainingsbereitschaft | Anmeldung selbst auf Garmins Seite (Einstellungen); Haze sieht kein Passwort |
| Widget (`HazeWidget/`) | Wert, Pfeil, 30-min-Tendenz, Belastung | holt Share selbst (Schlüsselbund in der App Group), Rest aus der Momentaufnahme der App (`Snapshot.swift`); Neuladen etwa alle 15–30 min |
| Bluetooth (`HeartRate.swift`) | Live-Puls der Uhr (Herzfrequenz übertragen) | Sekunden; bleibt im Hintergrund verbunden (bluetooth-central) und weckt die App, die dann Share höchstens alle 5 min liest; speist die Belastungs-Vorschau (`shared/analysis/effort.mjs`) |
| G7 direkt (`DexcomBLE.swift`, Schalter in den Einstellungen) | Wert und Trend direkt vom Sensor, etwa alle 5 min | liest nur mit, solange die Dexcom-App gekoppelt ist (wie G7SensorKit von LoopKit, MIT, und Gluroo); Haze schreibt nichts an den Sensor. Meldung wird in `DexcomG7Message.swift` gelesen (im CI mit Beispielen aus G7SensorKit geprüft, `ios/Checks`). Abgleich mit Share in `shared/sync/dexcom-g7.mjs`: weicht ein Wert um mehr als 10 mg/dl und 10 % ab, zeigt Haze 2 h nur Share. Share hat beim Zusammenführen Vorrang; der Sensorwert gilt, bis Share nachzieht. Werte nur im Speicher |
| Verbindung zur Pumpe (`PumpLink.swift`, einschalten auf „Jetzt“) | ob das iPhone die Pumpe erreicht, Signalstärke, Ausfälle der letzten 24 h; Warnung nach 10 min | hängt sich an die Verbindung der Tandem-App, sucht keine Dienste, liest und schreibt nichts an der Pumpe. Stufen (ab −70 dBm gut, ab −85 mittel) sind Faustwerte. Sagt nichts über Sensor zu Pumpe oder die Abgabe |
| Mahlzeiten (`Meals.swift`) | Bestandteile mit Gramm, KH, Fett, Eiweiß, kcal, FPE; Tellermaß | nur auf diesem iPhone; Nährwerte nach Health, FPE nicht |
| Ketone (`KetoneEntry.swift`) | Blut (mmol/l), Urin (negativ bis +++), Atem (ppm), selbst eingetragen | nur auf diesem iPhone; nichts geht an Nightscout |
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
