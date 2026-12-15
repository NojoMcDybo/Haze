# Plan: Haze auf dem iPhone

Stand: 16. Dezember 2026. Status: v0.1 als PR #34, Stufe 2 (Tandem) gebaut, am echten Konto ungeprüft.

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
   - CoreBluetooth liest den Herzfrequenz-Dienst der Uhr. Dafür muss „Herzfrequenz übertragen“ an der Uhr eingeschaltet sein.
   - Die Engine lernt aus 90 Tagen Health (Puls und CGM, mit Pumpendaten ohne frische Boli) den mittleren Glukoseverlauf nach 15, 30 und 45 min, getrennt nach Pulsstufe und Startwert. Das ist eine Erweiterung von `movementContext`.
   - Bei steigendem Puls zeigt die App: „Bei dieser Belastung und diesem Startwert fiel dein Zucker meist um X–Y in 30 min (n = …)“.
4. **Prognose und Widget:**
   - `forecast.mjs` lernt auf den Health-Werten und rechnet live auf den Share-Werten.
   - Das Widget (Home- und Sperrbildschirm) zeigt Wert, Pfeil, die 30-min-Tendenz und die Belastungs-Einordnung. Es holt Share selbst und liest das Modell aus der App Group `group.de.nojo.haze`.
   - iOS lädt Widgets nur etwa alle 15–30 min neu, live ist nur die App.
5. **Control-IQ-Schätzung:**
   - Aus dem Live-Zucker, den Pumpeneinstellungen und dem veröffentlichten Regelverhalten wird geschätzt, was Control-IQ gerade tut: Basal hoch oder runter, Pause, automatische Korrektur, die Ziele im Sport- und Schlafmodus.
   - Die Schätzung wird rückwärts gegen die tatsächlich abgegebene Basalrate geprüft. Gezeigt wird sie nur, wenn sie trifft, und immer als „vermutlich“.

## Eingerichtet (16.12.)

- Identifier `de.nojo.haze` mit HealthKit und App Groups, App Group `group.de.nojo.haze`.
- App „Haze Glukose“ in App Store Connect, TestFlight-Gruppe „Intern“ mit automatischer Verteilung, Nojo eingetragen.
- GitHub-Secrets `APPLE_TEAM_ID`, `ASC_ISSUER_ID` und `ASC_KEY_ID`. `ASC_KEY_P8` setzt Nojo aus der p8-Datei selbst.
