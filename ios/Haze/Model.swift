import Foundation
import Observation
import WidgetKit

// Zustand der App: Health wird selten neu gelesen (teuer), Dexcom Share und Tandem alle 5 Minuten.
@MainActor @Observable
final class Model {
    struct Point: Identifiable { let date: Date, value: Double; var id: Date { date } }

    var current: LoadResult.Current?
    var recent: [Point] = []
    var counts: LoadResult.Counts?
    var analyses: [Int: Analysis] = [:]
    var analyzing: Set<Int> = []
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
    var outlook: Outlook?
    var forecast: Forecast?
    var controlIQ: ControlIQ?
    var basalNeed: BasalNeed?

    @ObservationIgnored private let engine = Engine()
    @ObservationIgnored private let share = ShareClient()
    @ObservationIgnored private var health: [String: Any] = [:]
    @ObservationIgnored private var healthRead: Date?
    @ObservationIgnored private var shareData: Any = []
    @ObservationIgnored private var outlookAt: Date?
    @ObservationIgnored private var widgetValueAt: Double?
    @ObservationIgnored private let tandem = TandemClient()
    // Pumpenereignisse nach (sequenceGroup, sequenceNumber): einmal alles, danach nur die letzten 2 Tage nachladen.
    @ObservationIgnored private var tandemEvents: [String: [String: Any]] = [:]

    // 90 Tage Auswertung plus eine Woche davor (Ruhevergleich der Bewegung, Katheter-Alter).
    private let healthDays = 98

    func start() async {
        if simulate { heart.simulate() }
        // Einträge aus v0.1 liegen noch außerhalb der App Group: einmal neu speichern, dann sieht sie auch das Widget.
        if let c = credentials { try? Keychain.share.save(c) }
        heart.onSample = { [weak self] in Task { await self?.updateOutlook() } }
        if Health.available { try? await Health.authorize() }
        await refresh(health: true)
        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(300))
            await refresh(health: (healthRead.map { Date.now.timeIntervalSince($0) > 1800 }) ?? true)
        }
    }

    func refresh(health readHealth: Bool) async {
        loading = true
        defer { loading = false }
        do {
            if simulate {
                await apply(try await engine.demo())
                if readHealth { analyses = [:] }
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
            await apply(try await engine.load(health: health, share: shareData, tandem: Array(tandemEvents.values)))
            if readHealth { analyses = [:] }
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func apply(_ result: LoadResult) async {
        current = result.current
        pump = result.pump
        counts = result.counts
        recent = result.recent.compactMap { $0.count == 2 ? Point(date: Date(timeIntervalSince1970: $0[0] / 1000), value: $0[1]) : nil }
        outlookAt = nil
        await updateOutlook()
        forecast = try? await engine.forecast()
        controlIQ = try? await engine.controlIQ()
        basalNeed = try? await engine.basalNeed()
        writeSnapshot()
    }

    // Momentaufnahme fürs Widget; neu geladen wird es nur bei einem neuen Messwert.
    private func writeSnapshot() {
        guard let c = current else { return }
        let ms = { (t: Double) in Date(timeIntervalSince1970: t / 1000) }
        let effort = outlook.flatMap { o in o.horizons.first { $0.minutes == 30 }?.change.map { "\(o.zone): in 30 min meist \($0 > 0 ? "+" : "")\(Int($0))" } }
        Snapshot(time: c.date, value: c.value, arrow: c.arrow, delta: c.delta, source: c.source,
                 recent: recent.filter { $0.date > c.date.addingTimeInterval(-3 * 3600) }.map { Snapshot.Point(time: $0.date, value: $0.value) },
                 forecast: forecast?.points.map { Snapshot.Point(time: ms($0.time), value: $0.value, lo: $0.lo, hi: $0.hi) },
                 effort: effort).save()
        if widgetValueAt != c.time { widgetValueAt = c.time; WidgetCenter.shared.reloadAllTimelines() }
    }

    // Höchstens alle 30 s neu nachschlagen; der Puls kommt jede Sekunde.
    func updateOutlook() async {
        guard let hr = heart.mean10, let g = current?.value else { outlook = nil; return }
        if let outlookAt, Date.now.timeIntervalSince(outlookAt) < 30 { return }
        outlookAt = .now
        outlook = try? await engine.outlook(hr: hr, glucose: g)
    }

    func analysis(days: Int) async {
        guard analyses[days] == nil, !analyzing.contains(days), current != nil else { return }
        analyzing.insert(days)
        defer { analyzing.remove(days) }
        do { analyses[days] = try await engine.analyze(days: days) } catch { self.error = error.localizedDescription }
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
            analyses = [:]
        } catch { tandemError = error.localizedDescription }
    }

    func removeTandem() async {
        Keychain.tandem.delete()
        tandemCredentials = nil
        tandemError = nil
        await tandem.reset()
        await refresh(health: false)
        analyses = [:]
    }
}

extension Model {
    func setSimulation(_ on: Bool) async {
        UserDefaults.standard.set(on, forKey: "simulate")
        simulate = on
        if on { heart.simulate() } else { heart.stop() }
        analyses = [:]
        await refresh(health: true)
    }
}
