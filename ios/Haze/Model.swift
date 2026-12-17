import Foundation
import Observation

// Zustand der App: Health wird selten neu gelesen (teuer), Dexcom Share alle 5 Minuten.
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
    var credentials: ShareCredentials? = Keychain.load()

    @ObservationIgnored private let engine = Engine()
    @ObservationIgnored private let share = ShareClient()
    @ObservationIgnored private var health: [String: Any] = [:]
    @ObservationIgnored private var healthRead: Date?
    @ObservationIgnored private var shareData: Any = []

    // 90 Tage Auswertung plus eine Woche davor (Ruhevergleich der Bewegung, Katheter-Alter).
    private let healthDays = 98

    func start() async {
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
            if readHealth, Health.available {
                health = try await Health.load(days: healthDays)
                healthRead = .now
            }
            if let c = credentials {
                do { shareData = try await share.readings(c); shareError = nil } catch { shareError = error.localizedDescription }
            } else { shareData = [] }
            let result = try await engine.load(health: health, share: shareData)
            current = result.current
            counts = result.counts
            recent = result.recent.compactMap { $0.count == 2 ? Point(date: Date(timeIntervalSince1970: $0[0] / 1000), value: $0[1]) : nil }
            if readHealth { analyses = [:] }
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
    }

    func analysis(days: Int) async {
        guard analyses[days] == nil, !analyzing.contains(days), current != nil else { return }
        analyzing.insert(days)
        defer { analyzing.remove(days) }
        do { analyses[days] = try await engine.analyze(days: days) } catch { self.error = error.localizedDescription }
    }

    func saveShare(_ c: ShareCredentials) async {
        do {
            try Keychain.save(c)
            credentials = c
            await share.reset()
            await refresh(health: false)
        } catch { shareError = error.localizedDescription }
    }

    func removeShare() async {
        Keychain.delete()
        credentials = nil
        shareError = nil
        await share.reset()
        await refresh(health: false)
    }
}
