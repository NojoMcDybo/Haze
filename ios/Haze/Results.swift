import Foundation

// Ausgaben der Engine (ios/engine-entry.mjs und shared/analysis/index.mjs), nur die Felder, die die App zeigt.
struct LoadResult: Decodable {
    struct Current: Decodable {
        let time: Double, value: Double, source: String
        let arrow: String?, status: String, category: String, age: String, stale: Bool, delta: String?
        var date: Date { Date(timeIntervalSince1970: time / 1000) }
    }
    // Garmin jetzt (ios/engine-entry.mjs, bodyNow): HRV der letzten Nacht mit dem Mittel der 4 Wochen davor, letzte Tageswerte.
    struct Body: Decodable {
        struct HRV: Decodable { let value: Double, base: Double?, night: String }
        struct Sample: Decodable { let value: Double, time: Double }
        struct Mark: Decodable { let value: Double }
        let hrv: HRV?, bodyBattery: Sample?, stress: Sample?, readiness: Mark?, sleepScore: Mark?
    }
    struct Counts: Decodable { let treatments: Int, glucose: Int, hr: Int, sleeps: Int, activities: Int, days: Int }
    // Letzter Stand der Pumpe aus Tandem Source (shared/sync/tandem-source.mjs); Zeiten in ms.
    struct Pump: Decodable {
        struct IOB: Decodable { let value: Double?, time: Double }
        struct Basal: Decodable { let rate: Double?, profile: Double?, source: String?, time: Double }
        struct Mode: Decodable { let text: String?, since: Double }
        let time: Double, iob: IOB?, basal: Basal?, mode: Mode?, closedLoop: Bool?
    }
    let current: Current?
    let pump: Pump?
    let body: Body?
    let recent: [[Double]]
    let counts: Counts
}

struct Analysis: Decodable {
    struct Period: Decodable { let days: Int, firstDay: String, lastDay: String }
    struct Bands: Decodable { let veryLow: Double, low: Double, target: Double, high: Double, veryHigh: Double }
    struct Summary: Decodable {
        let mean: Double?, cv: Double?, gmi: Double?, gri: Double?, tir: Double?, tbr: Double?, tar: Double?
        let coverage: Double, readings: Int, sufficient: Bool, bands: Bands?
    }
    struct AGP: Decodable { let minute: Int, n: Int, p5: Double?, p25: Double?, p50: Double?, p75: Double?, p95: Double? }
    struct MoveBand: Decodable { let from: Double, to: Double?, n: Int, change: Double? }
    struct Zone: Decodable { let label: String, n: Int, minutes: Double?, hr: Double?, change: Double?, rest: Double?, bands: [MoveBand] }
    struct Movement: Decodable { let n: Int, zones: [Zone] }
    struct Finding: Decodable, Identifiable { let id: String, strength: String, text: String }
    struct Insights: Decodable { let found: [Finding]? }

    let period: Period
    let summary: Summary
    let agp: [AGP]
    let movement: Movement
    let insights: Insights
    let caveats: [String]
}

// Belastungs-Vorschau (shared/analysis/effort.mjs): Änderungen in mg/dL, Rückwärtsprüfung als mittlerer Fehler.
struct Outlook: Decodable {
    struct Band: Decodable { let from: Double, to: Double? }
    struct Check: Decodable { let minutes: Int, n: Int, model: Double?, same: Double?, trend: Double?, better: Bool }
    struct Horizon: Decodable, Identifiable {
        let minutes: Int, n: Int, change: Double?, low: Double?, high: Double?, value: Double?, rest: Double?, check: Check?
        var id: Int { minutes }
    }
    let zone: String, band: Band, horizons: [Horizon]
}

// Prognose aus shared/analysis/forecast.mjs (über ios/engine-entry.mjs), Zeiten in ms.
struct Forecast: Decodable {
    struct Point: Decodable { let time: Double, value: Double, lo: Double, hi: Double }
    let best: String, label: String, gain: Double, points: [Point]
}

// Control-IQ-Schätzung (shared/analysis/controliq.mjs): veröffentlichte Regeln, rückwärts geprüft an der eigenen Pumpe.
struct ControlIQ: Decodable {
    struct Estimate: Decodable {
        struct Range: Decodable { let low: Double, high: Double, stop: Double }
        let now: Double, predicted: Double, mode: String, modeLabel: String, range: Range, action: String, text: String, autoDue: Bool, autoText: String?
    }
    struct Check: Decodable {
        struct Auto: Decodable { let n: Int, predictedAbove: Int }
        let n: Int, agreement: Double?, auto: Auto, shown: Bool
    }
    let estimate: Estimate?
    let check: Check
}

// Basalbedarf je Tagesart (shared/analysis/basal.mjs): abgegebenes Basal gegen das Profil in Prozent.
struct BasalNeed: Decodable {
    struct Day: Decodable { let date: String, ratio: Double?, type: String }
    struct Window: Decodable { let from: Int, to: Int }
    struct Kind: Decodable { let key: String, label: String, n: Int, median: Double?, low: Double?, high: Double?, diff: Double?, window: Window? }
    struct Switch: Decodable { let direction: String, start: String, end: String, days: Int, median: Double?, base: Double?, types: [String: Int] }
    struct Today: Decodable { let type: String, label: String, ratio: Double?, hours: Int, rhrDelta: Double? }
    let days: [Day], types: [Kind], switches: [Switch], today: Today?
}
