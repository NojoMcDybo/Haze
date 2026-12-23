import Foundation
import Observation
import UIKit
import WidgetKit

// Zustand der App: Health wird selten neu gelesen (teuer), Dexcom Share und Tandem alle 5 Minuten.
@MainActor @Observable
final class Model {
    struct Point: Identifiable { let date: Date, value: Double; var id: Date { date } }

    var current: LoadResult.Current?
    var recent: [Point] = [] { didSet { mergeHistory() } }
    var counts: LoadResult.Counts?
    var analyses: [Int: Analysis] = [:]
    var analyzing: Set<Int> = []
    // Zeiträume, deren Zusammenhänge schon mit Permutationen geprüft sind; vorher steht die schnelle Rechnung.
    var checked: Set<Int> = []
    var loading = false
    var error: String?
    var shareError: String?
    var credentials: ShareCredentials? = Keychain.share.load(ShareCredentials.self)
    var tandemCredentials: TandemCredentials? = Keychain.tandem.load(TandemCredentials.self)
    var tandemError: String?
    // Entwicklermodus: simulierte Daten statt Health, Share, Tandem und Uhr (shared/analysis/demo.mjs).
    private(set) var simulate = UserDefaults.standard.bool(forKey: "simulate")
    var pump: LoadResult.Pump?
    let heart = HeartRate()
    let live = Live()
    let speaker = Speaker()
    let g7 = DexcomBLE()
    let link = PumpLink()
    let meals = Meals()
    private(set) var g7Check: LoadResult.G7Check?
    var outlook: Outlook?
    var forecast: Forecast?
    var controlIQ: ControlIQ?
    var basalNeed: BasalNeed?
    var body: LoadResult.Body?
    // Verlauf auf „Jetzt“: 48 h Glukose, Schlaf, Training, Essen und Bolus (Meals.refresh lädt ihn mit).
    var timeline: Timeline? { didSet { mergeHistory() } }
    // Situationen der letzten 48 h für die Zeichen im Verlauf und alle Themen dazu (Learn.swift).
    var moments: [Moment] = []
    var topics: [Topic] = []
    // Punkte für den Graphen: ältere Werte aus dem Verlauf, ab dem ersten neueren Wert aus `recent` (immer der neueste Stand).
    private(set) var history: [Point] = []

    private func mergeHistory() {
        let older = (timeline?.decodePoints() ?? []).filter { $0.date < (recent.first?.date ?? .distantFuture) }
        history = older + recent
    }
    struct BasalStep: Identifiable { let date: Date, rate: Double, profile: Double?; var id: Date { date } }
    // Basal der letzten 6 Stunden als Stufen, für die Grafik unter „Pumpe“.
    var basalSteps: [BasalStep] = []
    var longterm: Longterm?
    var loadingLong = false
    var bodyDay: BodyDay?
    // Zählt jedes Verwerfen der Auswertungen; die Seiten rechnen dann neu.
    var generation = 0
    let garmin = GarminClient()
    private(set) var garminName = UserDefaults.standard.string(forKey: "garminName")
    var garminError: String?
    var garminSyncing = false
    var garminDayCount: Int { garminDays.count }

    @ObservationIgnored let engine = Engine()
    @ObservationIgnored private let share = ShareClient()
    @ObservationIgnored private var health: [String: Any] = [:]
    @ObservationIgnored private var healthRead: Date?
    @ObservationIgnored private var shareData: Any = []
    // G7 per Bluetooth: [Zeit ms, mg/dl, Trend], nur im Speicher, letzte 24 h.
    @ObservationIgnored private var g7Data: [[Double?]] = []
    @ObservationIgnored private var outlookAt: Date?
    @ObservationIgnored private var refreshedAt: Date?
    @ObservationIgnored private var widgetValueAt: Double?
    @ObservationIgnored private let tandem = TandemClient()
    // Pumpenereignisse nach (sequenceGroup, sequenceNumber): einmal alles, danach nur die letzten 2 Tage nachladen.
    @ObservationIgnored private var tandemEvents: [String: [String: Any]] = [:]
    private var garminDays: [String: GarminDay] = GarminStore.all()
    @ObservationIgnored private var garminSyncedAt: Date?

    // 90 Tage Auswertung plus eine Woche davor (Ruhevergleich der Bewegung, Katheter-Alter).
    private let healthDays = 98

    func start() async {
        if simulate { heart.simulate() } else if HeartRate.wanted { heart.start() }
        // Einträge aus v0.1 liegen noch außerhalb der App Group: einmal neu speichern, dann sieht sie auch das Widget.
        if let c = credentials { try? Keychain.share.save(c) }
        live.model = self
        meals.model = self
        g7.onReading = { [weak self] value, time, trend in Task { await self?.g7Reading(value, time, trend) } }
        if DexcomBLE.wanted, !simulate { g7.start() }
        if simulate { link.simulate(lost: Walk.pumpLost) } else if PumpLink.wanted { link.start() }
        heart.onSample = { [weak self] in Task { await self?.updateOutlook(); await self?.liveTick(); await self?.live.heartbeat() } }
        if Health.available, !simulate { try? await Health.authorize() }
        await refresh(health: true)
        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(300))
            await refresh(health: (healthRead.map { Date.now.timeIntervalSince($0) > 1800 }) ?? true)
        }
    }

    // Jede Pulsmessung weckt die App, auch gesperrt: dann höchstens alle 5 min Dexcom Share lesen und neu rechnen.
    func liveTick() async {
        guard !simulate, !loading, credentials != nil else { return }
        if let refreshedAt, Date.now.timeIntervalSince(refreshedAt) < 300 { return }
        let task = UIApplication.shared.beginBackgroundTask(withName: "haze.live")
        await refresh(health: false)
        UIApplication.shared.endBackgroundTask(task)
    }

    // Jede G7-Meldung (etwa alle 5 min) weckt Haze, auch gesperrt: Wert sofort zeigen, Share dabei mitlesen.
    func g7Reading(_ value: Double, _ time: Date, _ trend: Double?) async {
        let t = time.timeIntervalSince1970 * 1000
        g7Data = g7Data.filter { ($0[0] ?? 0) > t - 86_400_000 } + [[t, value, trend]]
        guard !simulate, !loading else { return }
        let task = UIApplication.shared.beginBackgroundTask(withName: "haze.g7")
        await refresh(health: false)
        UIApplication.shared.endBackgroundTask(task)
    }

    func refresh(health readHealth: Bool) async {
        refreshedAt = .now
        loading = true
        link.measure()
        defer { loading = false }
        do {
            if simulate {
                await apply(try await engine.demo())
                if readHealth { resetAnalyses() }
                error = nil
                return
            }
            if readHealth, Health.available {
                health = try await Health.load(days: healthDays)
                healthRead = .now
            }
            if let c = credentials {
                do { shareData = try await share.readings(c); shareError = nil } catch { shareError = error.localizedDescription }
            } else { shareData = [] }
            if let t = tandemCredentials {
                do {
                    for e in try await tandem.events(t, days: tandemEvents.isEmpty ? healthDays : 2) {
                        tandemEvents["\(e["sequenceGroup"] ?? ""):\(e["sequenceNumber"] ?? "")"] = e
                    }
                    tandemError = nil
                } catch { tandemError = error.localizedDescription }
            } else { tandemEvents = [:] }
            await apply(try await engine.load(health: health, share: shareData, tandem: Array(tandemEvents.values), garmin: garminInput(), g7: g7Data))
            if readHealth { resetAnalyses(); await notifyMorning() }
            error = nil
            // Garmin läuft über ein Web-Fenster: nur im Vordergrund.
            if UIApplication.shared.applicationState == .active {
                Task { if await syncGarmin() { await refresh(health: false); resetAnalyses() } }
            }
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func apply(_ result: LoadResult) async {
        current = result.current
        g7Check = result.g7
        pump = result.pump
        body = result.body
        basalSteps = (result.basal ?? []).compactMap { r in
            guard r.count == 3, let t = r[0], let v = r[1] else { return nil }
            return BasalStep(date: Date(timeIntervalSince1970: t / 1000), rate: v, profile: r[2])
        }
        counts = result.counts
        recent = result.recent.compactMap { $0.count == 2 ? Point(date: Date(timeIntervalSince1970: $0[0] / 1000), value: $0[1]) : nil }
        await meals.loadTimeline()
        outlookAt = nil
        await updateOutlook()
        forecast = try? await engine.forecast()
        controlIQ = try? await engine.controlIQ()
        basalNeed = try? await engine.basalNeed()
        await meals.refresh()
        writeSnapshot()
        await live.refresh()
        if let c = current { speaker.newValue(c.value, time: c.date, change: change(within: 330), arrow: c.arrow, training: training) }
    }

    // Momentaufnahme fürs Widget; neu geladen wird es nur bei einem neuen Messwert.
    private func writeSnapshot() {
        guard let c = current else { return }
        let ms = { (t: Double) in Date(timeIntervalSince1970: t / 1000) }
        let effort = outlook.flatMap { o in o.horizons.first { $0.minutes == 30 }?.change.map { "\(o.zone): in 30 min meist \($0 > 0 ? "+" : "")\(Int($0))" } }
        let night = body?.lastNight.map { n in
            Snapshot.Night(start: ms(n.start), end: ms(n.end), stages: n.stages.map { Snapshot.Stage(start: ms($0.start), end: ms($0.end), stage: $0.stage) },
                           glucose: n.glucose.compactMap { $0.count == 2 ? Snapshot.Point(time: ms($0[0]), value: $0[1]) : nil })
        }
        Snapshot(time: c.date, value: c.value, arrow: c.arrow, delta: c.delta, source: c.source,
                 recent: recent.filter { $0.date > c.date.addingTimeInterval(-3 * 3600) }.map { Snapshot.Point(time: $0.date, value: $0.value) },
                 forecast: !UserDefaults.standard.bool(forKey: "forecast") ? nil : forecast?.points.map { Snapshot.Point(time: ms($0.time), value: $0.value, lo: $0.lo, hi: $0.hi) },
                 effort: effort, iob: pump?.iob?.value, basalNeed: basalNeed?.today?.ratio,
                 hrv: body?.hrv?.value, hrvBase: body?.hrv?.base, rhr: body?.rhr?.value, rhrBase: body?.rhr?.base,
                 night: night, day: recent.map { Snapshot.Point(time: $0.date, value: $0.value) }).save()
        if widgetValueAt != c.time { widgetValueAt = c.time; WidgetCenter.shared.reloadAllTimelines() }
    }

    // Höchstens alle 30 s neu nachschlagen; der Puls kommt jede Sekunde.
    func updateOutlook() async {
        guard let hr = heart.mean10, let g = current?.value else { outlook = nil; return }
        if let outlookAt, Date.now.timeIntervalSince(outlookAt) < 30 { return }
        outlookAt = .now
        outlook = try? await engine.outlook(hr: hr, glucose: g)
    }

    // Wochen und Monate (alles Geladene) und Schlaf und Tag: einmal je Datenstand, erst wenn die Auswertung sichtbar wird.
    func loadLongterm() async {
        guard longterm == nil, !loadingLong, current != nil else { return }
        loadingLong = true
        defer { loadingLong = false }
        longterm = try? await engine.longterm()
    }

    func loadBodyDay() async {
        guard bodyDay == nil, current != nil else { return }
        bodyDay = try? await engine.body()
    }

    func resetAnalyses() {
        generation += 1
        analyses = [:]
        checked = []
        longterm = nil
        bodyDay = nil
    }

    // Schrittweise: erst schnell ohne Tests (Zeit im Bereich, Profil, Karten), später prüft check() die Zusammenhänge.
    func analysis(days: Int) async {
        guard analyses[days] == nil, !analyzing.contains(days), current != nil else { return }
        analyzing.insert(days)
        defer { analyzing.remove(days) }
        let gen = generation
        do {
            let a = try await engine.analyze(days: days, quick: true)
            if gen == generation, analyses[days] == nil { analyses[days] = a }
        } catch { self.error = error.localizedDescription }
    }

    func check(days: Int) async {
        guard !checked.contains(days), analyses[days] != nil, current != nil else { return }
        let gen = generation
        if let a = try? await engine.analyze(days: days), gen == generation {
            analyses[days] = a
            checked.insert(days)
        }
    }

    func saveShare(_ c: ShareCredentials) async {
        do {
            try Keychain.share.save(c)
            credentials = c
            await share.reset()
            await refresh(health: false)
        } catch { shareError = error.localizedDescription }
    }

    func removeShare() async {
        Keychain.share.delete()
        credentials = nil
        shareError = nil
        await share.reset()
        await refresh(health: false)
    }

    func saveTandem(_ c: TandemCredentials) async {
        do {
            try Keychain.tandem.save(c)
            tandemCredentials = c
            tandemEvents = [:]
            await tandem.reset()
            await refresh(health: false)
            resetAnalyses()
        } catch { tandemError = error.localizedDescription }
    }

    func removeTandem() async {
        Keychain.tandem.delete()
        tandemCredentials = nil
        tandemError = nil
        await tandem.reset()
        await refresh(health: false)
        resetAnalyses()
    }
}

extension Model {
    func setSimulation(_ on: Bool) async {
        UserDefaults.standard.set(on, forKey: "simulate")
        simulate = on
        if on { heart.simulate(); link.simulate(lost: false) } else {
            heart.stop()
            link.endSimulation()
            if Health.available { try? await Health.authorize() }
        }
        resetAnalyses()
        await refresh(health: true)
    }
}

// Garmin Connect: höchstens alle 15 min, je Lauf bis zu 40 Tage (das erste Auffüllen von 98 Tagen braucht drei Läufe),
// 0,3 s Abstand je Abruf. Fehlt nur eine Datenart (HTTP-Fehler), bleibt sie offen und kommt beim nächsten Lauf.
extension Model {
    private static let garminBudget = 40

    func syncGarmin() async -> Bool {
        guard let name = garminName, !simulate, !garminSyncing,
              garminSyncedAt.map({ Date.now.timeIntervalSince($0) > 900 }) ?? true else { return false }
        garminSyncing = true
        defer { garminSyncing = false }
        garminSyncedAt = .now
        do {
            guard await garmin.ready() != nil else { throw GarminClient.Failure.auth }
            let plan = try await engine.garminPlan(displayName: name, fetched: garminDays.mapValues(\.fetched), budget: Self.garminBudget)
            for p in plan {
                var day = GarminStore.read(p.date) ?? GarminDay()
                for (kind, path) in p.paths.sorted(by: { $0.key < $1.key }) {
                    do {
                        day.raw[kind] = try await garmin.get(path) ?? "null"
                        day.fetched[kind] = Date.now.timeIntervalSince1970 * 1000
                    } catch GarminClient.Failure.http(_) { }
                    try? await Task.sleep(for: .milliseconds(300))
                }
                let out = try await engine.garminDay(date: p.date, raw: day.raw)
                day.rows = out.rows
                day.series = out.series
                GarminStore.write(day, p.date)
                day.raw = [:]
                garminDays[p.date] = day
            }
            // Volles Budget: es fehlt noch mehr, der nächste Lauf darf gleich starten.
            if plan.count == Self.garminBudget { garminSyncedAt = nil }
            garminError = nil
            return !plan.isEmpty
        } catch {
            garminError = error.localizedDescription
            return false
        }
    }

    // Tageszeilen aller Tage, Stress und Body Battery nur der letzten 3 Tage (für „jetzt“).
    fileprivate func garminInput() -> [String: Any] {
        let recent = garminDays.keys.sorted().suffix(3)
        return ["rows": garminDays.values.compactMap(\.rows), "series": recent.compactMap { garminDays[$0]?.series }]
    }

    func connectGarmin() async {
        guard let name = await garmin.ready(timeout: 15) else {
            garminError = "Noch nicht angemeldet. Bitte auf Garmins Seite fertig anmelden, dann „Fertig“."
            return
        }
        UserDefaults.standard.set(name, forKey: "garminName")
        garminName = name
        garminError = nil
        garminSyncedAt = nil
        Task { if await syncGarmin() { await refresh(health: false); resetAnalyses() } }
    }

    func removeGarmin() async {
        await garmin.signOut()
        UserDefaults.standard.removeObject(forKey: "garminName")
        garminName = nil
        garminError = nil
        GarminStore.clear()
        garminDays = [:]
        await refresh(health: false)
        resetAnalyses()
    }
}
