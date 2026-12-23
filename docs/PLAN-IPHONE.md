# Plan: Haze auf dem iPhone

Stand: 16. Dezember 2026. Status: v0.1 als PR #34, Stufe 2 (Tandem, PR #36), 3 (Live-Puls, PR #37) 4 (Prognose und Widget, PR #38) und 5 (Control-IQ-Schätzung) gebaut, am echten Gerät ungeprüft.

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
| HRV, Body Battery, Stress, Schlafwert, Bereitschaft | Garmin Connect (Web-API im angemeldeten Web-Fenster, wie am Desktop) | wie die Synchronisierung der Uhr mit der Garmin-App |

Live über Bluetooth direkt von der Pumpe: nein. Das Protokoll ist geschlossen, die Pumpe ist mit der Tandem-App gekoppelt, und es ist ein Gerät, das Insulin abgibt. Beobachtet wird nur, ob und wie stark das iPhone sie erreicht (`PumpLink.swift`), ohne Daten zu lesen oder zu schreiben.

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
5. **Control-IQ-Schätzung** (`shared/analysis/controliq.mjs`):
   - Regeln nach Tandems Kurzanleitungen „Control-IQ“ und „Exercise Activity“. Vorhersage 30 min voraus, Ziel 112,5–160 mg/dL.
     - Basal runter unter 112,5, Stopp unter 70 (Sport: 80), hoch über 160.
     - Automatische Korrektur über 180, höchstens einmal je Stunde, 60 % der Korrektur auf 110.
     - Sport: Ziel 140–160. Schlaf: 112,5–120, ohne automatische Korrektur.
   - Tandems eigene Vorhersage rechnet mit aktivem Insulin und ist nicht öffentlich. Haze nimmt den CGM-Trend der letzten 15 min.
   - Rückwärtsprüfung an jeder Basal-Entscheidung aus Profil oder Control-IQ: Die geschätzte Aktion wird mit der abgegebenen Rate gegenüber der Profilrate verglichen. Gezeigt wird die Schätzung erst ab 100 Fällen und 60 % Treffern, sonst steht dort die Trefferquote. Bei Control-IQ+ können die Werte abweichen.
