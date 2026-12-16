import ActivityKit
import Foundation
import Observation
import UIKit

// Reihenfolge und Schalter der Live-Aktivitäten (Einstellungen › Live-Aktivitäten). Es läuft die oberste eingeschaltete,
// deren Bedingung gerade zutrifft. Größe und Dynamic Island links/rechts gelten je Ansicht.
struct LiveItem: Codable, Hashable, Identifiable {
    var mode: HazeLive.Mode
    var on = true
    var size = HazeLive.Size.mittel
    var left = HazeLive.Left.wertPfeil
    var right: HazeLive.Right
    var id: HazeLive.Mode { mode }
}

extension HazeLive.Mode {
    var title: String { ["training": "Training", "ketone": "Ketone", "basal": "Basal", "nacht": "Nacht", "glukose": "Glukose"][rawValue] ?? rawValue }
    // shortcut: Bedingungen sind Platzhalter aus der Vorlage; mit echten Daten (Trainingserkennung, Ketonmessung) nachschärfen.
    var when: String {
        switch self {
        case .training: "wenn ein Training läuft"
        case .ketone: "über 250 mg/dl oder bei „Krank“"
        case .basal: "wenn der Bedarf ≥ 15 % abweicht"
        case .nacht: "nachts am Ladekabel"
        case .glukose: "sonst immer"
        }
    }
    var icon: Folio {
        switch self {
        case .training: .bolt
        case .ketone: .ketone
        case .basal: .basal
        case .nacht: .moon
        case .glukose: .drop
        }
    }
}

extension HazeLive.Size { var title: String { ["klein": "klein", "mittel": "mittel", "gross": "groß"][rawValue] ?? rawValue } }
extension HazeLive.Left { var title: String { self == .wert ? "Wert" : "Wert + Pfeil" } }
extension HazeLive.Right {
    var title: String { ["aenderung": "Änderung", "pfeil": "Pfeil", "puls": "Puls", "laufzeit": "Laufzeit", "keton": "Keton", "basal": "Basal"][rawValue] ?? rawValue }
}

// Selbst eingetragene Ketone (Schritt 8 legt sie an); nur lokal, nichts geht an Nightscout.
enum KetoneLog {
    struct Entry: Codable { var time: Date, value: Double, kind: String }
    static func all() -> [Entry] {
        UserDefaults.standard.data(forKey: "ketones").flatMap { try? JSONDecoder().decode([Entry].self, from: $0) } ?? []
    }
    static func save(_ e: [Entry]) { if let d = try? JSONEncoder().encode(e) { UserDefaults.standard.set(d, forKey: "ketones") } }
}

@MainActor @Observable
final class Live {
    var items: [LiveItem] { didSet { save(); Task { await refresh() } } }
    // Welche Ansicht gerade zutrifft (für die Plakette „läuft“).
    private(set) var active: HazeLive.Mode?
    @ObservationIgnored weak var model: Model?
    @ObservationIgnored private var trainingStart: Date?
    @ObservationIgnored private var trainingEnd: Date?
    @ObservationIgnored private var pushedAt: Date?
    @ObservationIgnored private var lastState: HazeLive.ContentState?

    static let defaults: [LiveItem] = [
        LiveItem(mode: .training, right: .puls), LiveItem(mode: .ketone, right: .keton), LiveItem(mode: .basal, right: .basal),
        LiveItem(mode: .nacht, right: .aenderung), LiveItem(mode: .glukose, right: .aenderung),
    ]

    init() {
        let saved = UserDefaults.standard.data(forKey: "liveItems").flatMap { try? JSONDecoder().decode([LiveItem].self, from: $0) } ?? []
        // Neue Ansichten aus späteren Versionen hinten anhängen.
        items = saved + Self.defaults.filter { d in !saved.contains { $0.mode == d.mode } }
        UIDevice.current.isBatteryMonitoringEnabled = true
    }

    private func save() { if let d = try? JSONEncoder().encode(items) { UserDefaults.standard.set(d, forKey: "liveItems") } }

    // Von Hand gewählt (Schnellwahl, Kontrollzentrum): gilt bis `until`, auch wenn die Ansicht ausgeschaltet ist.
    var forced: HazeLive.Mode? {
        let d = UserDefaults.standard
        guard let raw = d.string(forKey: "liveForce"), let until = d.object(forKey: "liveForceUntil") as? Date, until > .now else { return nil }
        return HazeLive.Mode(rawValue: raw)
    }

    func force(_ mode: HazeLive.Mode?, hours: Double = 6) {
        UserDefaults.standard.set(mode?.rawValue, forKey: "liveForce")
        UserDefaults.standard.set(Date.now.addingTimeInterval(hours * 3600), forKey: "liveForceUntil")
        Task { await refresh() }
    }

    func applies(_ mode: HazeLive.Mode) -> Bool {
        guard let model else { return false }
        switch mode {
        case .training:
            if case .connected = model.heart.state { return true }
            return trainingEnd.map { Date.now.timeIntervalSince($0) < 7200 } ?? false
        case .ketone:
            return (model.current?.value ?? 0) > 250 || UserDefaults.standard.bool(forKey: "sick")
        case .basal:
            return abs(model.basalNeed?.today?.ratio ?? 0) >= 15
        case .nacht:
            let charging = [UIDevice.BatteryState.charging, .full].contains(UIDevice.current.batteryState), h = Calendar.current.component(.hour, from: .now)
            return charging && (h >= 21 || h < 9)
        case .glukose:
            return true
        }
    }

    // Puls kommt jede Sekunde: höchstens alle 15 s neu zeichnen, neue Messwerte und Einstellungen sofort.
    func heartbeat() async {
        if let pushedAt, Date.now.timeIntervalSince(pushedAt) < 15 { return }
        await refresh()
    }

    func refresh() async {
        guard let model else { return }
        trackTraining(model)
        let item = forced.flatMap { f in items.first { $0.mode == f } } ?? items.first { $0.on && applies($0.mode) }
        active = item?.mode
        guard let item, let state = state(item, model) else { await push(nil); return }
        await push(state)
    }

    private func trackTraining(_ model: Model) {
        if case .connected = model.heart.state {
            if trainingStart == nil || trainingEnd != nil { trainingStart = .now; trainingEnd = nil }
        } else if trainingStart != nil, trainingEnd == nil {
            trainingEnd = .now
        }
    }

    // Vorschau in den Einstellungen: echte Werte, sonst ein Beispiel wie in der Vorlage.
    func preview(_ item: LiveItem) -> HazeLive.ContentState {
        if let model, let s = state(item, model) { return s }
        let hour: [Double] = [124, 125, 127, 129, 131, 130, 128, 125, 122, 120, 121, 124]
        let long = (0..<36).map { 128 + 30 * sin(Double($0) / 6) }
        return HazeLive.ContentState(
            mode: item.mode, size: item.size, left: item.left, right: item.right, value: 124, time: .now, arrow: "↗", delta: "+3",
            hour: hour, long: long, iob: 1.2, bpm: 163, hard: true, start: .now.addingTimeInterval(-38 * 60), after: false,
            ketone: 0.7, ketoneAt: .now.addingTimeInterval(-40 * 60), ketones: [], highSince: .now.addingTimeInterval(-5 * 3600),
            basalNow: 0.95, basalProfile: 0.8, basalNeed: 18, basalBars: [], context: HazeLive.Context(kind: "hrv", label: "HRV · dein Bereich", value: "41 ms", alert: true))
    }

    private func state(_ item: LiveItem, _ model: Model) -> HazeLive.ContentState? {
        guard let c = model.current else { return nil }
        let values = model.recent.map(\.value)
        // Änderung zum vorherigen Wert, nur bis 20 min Abstand (wie shared/model.mjs delta), ohne Einheit.
        var delta: String?
        if let a = model.recent.dropLast().last, let b = model.recent.last, b.date.timeIntervalSince(a.date) <= 1200 {
            let d = Int((b.value - a.value).rounded())
            delta = d == 0 ? "±0" : (d > 0 ? "+" : "−") + String(abs(d))
        }
        let window = c.date.addingTimeInterval(-3 * 3600)
        let ketones = KetoneLog.all().filter { $0.kind == "blood" && $0.time >= window }.map { HazeLive.KetonePoint(time: $0.time, value: $0.value) }
        let lastKetone = KetoneLog.all().filter { $0.kind == "blood" }.last
        let bpm = model.heart.bpm
        return HazeLive.ContentState(
            mode: item.mode, size: item.size, left: item.left, right: item.right,
            value: c.value, time: c.date, arrow: c.arrow, delta: delta,
            hour: Array(values.suffix(12)), long: Array(values.suffix(36)),
            iob: model.pump?.iob?.value, bpm: bpm, hard: (bpm ?? 0) >= 130,
            start: trainingStart, after: trainingEnd != nil,
            ketone: lastKetone?.value, ketoneAt: lastKetone?.time, ketones: ketones,
            highSince: highSince(model),
            basalNow: model.pump?.basal?.rate, basalProfile: model.pump?.basal?.profile, basalNeed: model.basalNeed?.today?.ratio,
            basalBars: basalBars(model), context: context(model))
    }

    // Seit wann ununterbrochen über 250, oder seit „Krank“ eingeschaltet ist.
    private func highSince(_ model: Model) -> Date? {
        if UserDefaults.standard.bool(forKey: "sick"), let t = UserDefaults.standard.object(forKey: "sickSince") as? Date { return t }
        guard (model.current?.value ?? 0) > 250 else { return nil }
        return model.recent.reversed().prefix { $0.value > 250 }.last?.date
    }

    // Abgegebenes Basal der letzten 6 h als 15-min-Mittel (24 Balken).
    private func basalBars(_ model: Model) -> [Double] {
        let steps = model.basalSteps
        guard !steps.isEmpty else { return [] }
        let end = Date.now, start = end.addingTimeInterval(-6 * 3600)
        return (0..<24).map { i in
            let a = start.addingTimeInterval(Double(i) * 900), b = a.addingTimeInterval(900)
            var sum = 0.0
            for (k, s) in steps.enumerated() {
                let to = k + 1 < steps.count ? steps[k + 1].date : end
                let overlap = min(to, b).timeIntervalSince(max(s.date, a))
                if overlap > 0 { sum += s.rate * overlap }
            }
            return sum / 900
        }
    }

    private func context(_ model: Model) -> HazeLive.Context? {
        if case .connected = model.heart.state, let bpm = model.heart.bpm {
            return HazeLive.Context(kind: "puls", label: "Puls", value: "\(bpm)", alert: false)
        }
        if let h = model.body?.hrv {
            let low = h.base.map { h.value <= $0 * 0.85 } ?? false
            return HazeLive.Context(kind: "hrv", label: "HRV · dein Bereich", value: "\(Int(h.value.rounded())) ms", alert: low)
        }
        return nil
    }

    // Eine Aktivität: im Vordergrund starten, sonst nur den Inhalt wechseln. Veraltet nach 15 min ohne neuen Wert.
    private func push(_ state: HazeLive.ContentState?) async {
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        let running = Activity<HazeLive>.activities
        for extra in running.dropFirst() { await extra.end(nil, dismissalPolicy: .immediate) }
        guard let state else {
            for a in running { await a.end(nil, dismissalPolicy: .immediate) }
            lastState = nil
            return
        }
        guard state != lastState || running.isEmpty else { return }
        let content = ActivityContent(state: state, staleDate: state.time.addingTimeInterval(15 * 60))
        if let a = running.first {
            await a.update(content)
        } else if UIApplication.shared.applicationState == .active {
            _ = try? Activity.request(attributes: HazeLive(), content: content)
        } else { return }
        lastState = state
        pushedAt = .now
    }
}
