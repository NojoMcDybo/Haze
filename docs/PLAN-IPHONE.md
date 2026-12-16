# Plan: Haze auf dem iPhone

Stand: 16. Dezember 2026. Status: v0.1 als PR #34, Stufe 2 (Tandem, PR #36), 3 (Live-Puls, PR #37) und 4 (Prognose und Widget) gebaut, am echten Gerät ungeprüft.

## Ziel

Haze soll am iPhone ohne PC laufen. Die Daten sollen so aktuell sein, wie das Timing beim Diabetes es braucht. Das gilt vor allem bei Bewegung und für das, was Control-IQ gerade macht.

## Grundsätze

- **Kein PC als Datenquelle.** Das iPhone holt alles selbst.
- **Zugangsdaten nur im Schlüsselbund.** Sie gehen nur an den jeweiligen Anbieter, also Dexcom oder Tandem.
- **Logik in `shared/`, mit Tests auf Windows.** Swift übernimmt nur Oberfläche, Abruf und Systemzugriffe.
- **Beschreiben, nicht empfehlen.** Haze macht keine Dosisvorschläge. Jede Schätzung wird rückwärts an den eigenen Daten geprüft und nur gezeigt, wenn sie besser ist als die einfache Fortschreibung (wie `forecast.mjs`).

## Wie aktuell welche Quelle sein kann

| Daten | Weg | Aktualität |
|---|---|---|
| Glukose | Dexcom Share | etwa 5 min |
| Glukose-Verlauf | Apple Health (Dexcom G7) | etwa 3 h Verzug |
| Puls, Belastung | Forerunner 265 sendet per Bluetooth (Herzfrequenz-Dienst 0x180D) | Sekunden |
| Puls, Schlaf, Trainings, Schritte | Apple Health (Garmin Connect) | Minuten bis Stunden |
| Bolus, Basal, Control-IQ-Modus, Katheter | Tandem Source (Upload durch die Tandem-App) | etwa stündlich, am echten Konto prüfen |
| Pumpeneinstellungen | Tandem Source | selten geändert, Verzug egal |
| HRV, Body Battery, Stress | – | am iPhone nicht verfügbar |

Live über Bluetooth direkt von der Pumpe: nein. Das Protokoll ist geschlossen, die Pumpe ist mit der Tandem-App gekoppelt, und es ist ein Gerät, das Insulin abgibt.

## Stufen (je ein PR)

1. **v0.1:** aktueller Wert, Verlauf, Auswertung 14/90 Tage und „Bewegung im Alltag“ aus Health und Share. Bis TestFlight.
2. **Tandem direkt:** Anmeldung bei Tandem Source wie tconnectsync 3.0.3 (OIDC mit PKCE), Zugangsdaten im Schlüsselbund.
   - Der Server liefert die Ereignisse schon entschlüsselt als JSON (`api/reports/bff/pump-logs`), ein Binär-Leser entfällt. `shared/sync/tandem-source.mjs` macht daraus Basal, Bolus, Modus und Katheter, getestet mit nachgebauten Ereignissen.
   - Erst am echten Konto prüfbar: Anmeldung EU, Upload-Takt, ob der Server den Filter `eventCodes` annimmt.
3. **Live-Puls und Belastungs-Vorschau:**
   - CoreBluetooth liest den Herzfrequenz-Dienst der Uhr (`HeartRate.swift`). Dafür muss „Herzfrequenz übertragen“ an der Uhr eingeschaltet sein. Die App muss dabei offen sein.
   - `shared/analysis/effort.mjs` lernt aus allen Health-Daten. Pro Pulsstufe (Ruhe < 90, leicht, zügig ab 110, hart ab 130) und Startbereich (< 120, 120–180, ≥ 180) bildet es Median und mittlere Hälfte der Änderung nach 15/30/45 min.
   - Ein Fall pro 15 min zählt. Fälle mit Bolus in den 2 h davor oder mit Essen bis zum Ende fallen heraus.
   - Rückwärts geprüft wird so: Gelernt wird auf den älteren zwei Dritteln, das jüngste Drittel ist der Prüfstein. Verglichen wird mit „bleibt gleich“ und „Trend läuft weiter“. Die Karte sagt offen, wenn die Vorschau nicht besser trifft.
   - Puls am Handgelenk (Health, etwa alle 2 min) und Live-Puls (jede Sekunde) werden beide zu einem 10-min-Mittel zusammengefasst. Ob das am echten Gerät gleich gut passt, ist offen.
4. **Prognose und Widget:**
   - Nach jedem Laden prüft `forecast.mjs` rückwärts, ob gedämpfter Trend oder AR die einfache Fortschreibung schlägt. Nur dann zeigt die App die Prognose: gestrichelt im Verlauf bis 60 min, mit Band aus den echten Fehlern. Sie kennt weder Insulin noch Essen.
   - Die App legt nach jedem neuen Wert eine Momentaufnahme in die App Group `group.de.nojo.haze`: Wert, 3 h Verlauf, Prognose, Belastung.
   - Das Widget (klein, mittel, Sperrbildschirm rund, eckig und als Zeile) holt Share selbst. Dafür liegen die Zugangsdaten im Schlüsselbund der App Group. Prognose und Belastung zeigt es nur, wenn sie zum selben Messwert gehören.
   - iOS lädt Widgets nur etwa alle 15–30 min neu. Live ist nur die App.
5. **Control-IQ-Schätzung:**
   - Aus dem Live-Zucker, den Pumpeneinstellungen und dem veröffentlichten Regelverhalten wird geschätzt, was Control-IQ gerade tut: Basal hoch oder runter, Pause, automatische Korrektur, die Ziele im Sport- und Schlafmodus.
   - Die Schätzung wird rückwärts gegen die tatsächlich abgegebene Basalrate geprüft. Gezeigt wird sie nur, wenn sie trifft, und immer als „vermutlich“.

## Eingerichtet (16.12.)

- Identifier `de.nojo.haze` mit HealthKit und App Groups, App Group `group.de.nojo.haze`.
- App „Haze Glukose“ in App Store Connect, TestFlight-Gruppe „Intern“ mit automatischer Verteilung, Nojo eingetragen.
- GitHub-Secrets `APPLE_TEAM_ID`, `ASC_ISSUER_ID` und `ASC_KEY_ID`. `ASC_KEY_P8` setzt Nojo aus der p8-Datei selbst.
