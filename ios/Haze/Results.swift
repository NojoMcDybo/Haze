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
        // [Nacht, ms] und [Zeit ms, Wert]; fehlen ohne Garmin.
        let hrvNights: [HRVNight]?, batteryToday: [[Double]]?, stressToday: [[Double]]?
        // Ruhepuls des letzten Tages mit dem Median der 28 Tage davor; letzte Nacht mit Phasen [start, ende, Phase] und Glukose.
        struct RHR: Decodable { let value: Double, base: Double? }
        struct Night: Decodable {
            struct Stage: Decodable {
                let start: Double, end: Double, stage: String
                init(from d: Decoder) throws {
                    var c = try d.unkeyedContainer()
                    start = try c.decode(Double.self); end = try c.decode(Double.self); stage = try c.decode(String.self)
                }
            }
            let start: Double, end: Double, stages: [Stage], glucose: [[Double]]
        }
        let rhr: RHR?, lastNight: Night?
        struct HRVNight: Decodable {
            let night: String, value: Double
            init(from d: Decoder) throws {
                var c = try d.unkeyedContainer()
                night = try c.decode(String.self)
                value = try c.decode(Double.self)
            }
        }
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
    // Abgleich G7 per Bluetooth mit Share (shared/sync/dexcom-g7.mjs); fehlt ohne G7-Werte nicht, ist dann matched 0.
    struct G7Check: Decodable {
        struct Mismatch: Decodable { let time: Double, g7: Double, share: Double }
        let matched: Int, mismatch: Mismatch?
    }
    let g7: G7Check?
    // Basal der letzten 6 h: [Zeit ms, Rate, Profil oder null].
    let basal: [[Double?]]?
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

    // Nächte, Training, Sportmodus und Katheter-Alter wie am PC (src/Analysis.tsx).
    struct Night: Decodable { let night: String, source: String?, hours: Double?, score: Double?, tir: Double?, min: Double?, mean: Double?, hypos: Int?, compression: Int?, alarms: Int? }
    struct Activity: Decodable { let type: String, n: Int, minutes: Double?, startValue: Double?, drop: Double?, hypoDuring: Int?, withLateHypo: Int? }
    struct ModeGroup: Decodable { let n: Int, drop: Double?, hypoShare: Double?, lateShare: Double? }
    struct Modes: Decodable { let with: ModeGroup, without: ModeGroup }
    struct SiteAge: Decodable { let age: Int, n: Int, mean: Double?, tir: Double?, tar: Double? }

    let period: Period
    let summary: Summary
    let agp: [AGP]
    let movement: Movement
    let insights: Insights
    let caveats: [String]
    let nights: [Night]?
    let activityTypes: [Activity]?
    let activityModes: Modes?
    let siteAges: [SiteAge]?
}

// Wochen und Monate, Vergleiche, Wendepunkte und Muster (shared/analysis/longterm.mjs) über alles Geladene.
struct Longterm: Decodable {
    struct Metric: Decodable { let label: String, unit: String }
    struct Period: Decodable { let key: String, label: String?, enough: Bool?, partial: Bool?, tir: Double?, mean: Double?, tbr: Double? }
    struct Diff: Decodable { let key: String, a: Double?, b: Double?, diff: Double?, status: String? }
    struct Comparison: Decodable { let id: String, label: String, metrics: [Diff] }
    struct Shift: Decodable { let key: String, before: Double?, after: Double?, diff: Double? }
    struct Change: Decodable { let date: String, shifts: [Shift] }
    struct Peak: Decodable { let hour: Int, value: Double?, window: String? }
    struct DayType: Decodable { let letter: String, name: String?, n: Int, share: Double?, mean: Double?, tir: Double?, peak: Peak?, profile: [Double?]? }
    struct DayTypes: Decodable { let status: String, types: [DayType]? }
    struct Rule: Decodable { let id: String, text: String, confirmation: String? }
    struct Rules: Decodable { let found: [Rule]? }
    struct Hit: Decodable { let label: String, unit: String?, value: Double?, usual: Double? }
    struct Unusual: Decodable { let date: String, hits: [Hit] }
    struct Patterns: Decodable { let dayTypes: DayTypes?, rules: Rules?, unusual: [Unusual]? }
    let weeks: [Period], months: [Period], comparisons: [Comparison], changes: [Change]
    let metrics: [String: Metric]?
    let patterns: Patterns?
}

// Schlaf und Tag (shared/analysis/body.mjs): letzte Nacht und heute gegen die 14 Tage davor.
struct BodyDay: Decodable {
    struct GSum: Decodable { let tir: Double?, mean: Double?, min: Double?, lows: Int? }
    struct Night: Decodable { let night: String, hours: Double?, score: Double?, deep: Double?, light: Double?, rem: Double?, awake: Double?, hrv: Double?, rhr: Double?, glucoseSummary: GSum? }
    struct Daily: Decodable { let steps: Double?, stressAvg: Double?, bbMax: Double?, bbMin: Double?, readiness: Double? }
    struct Today: Decodable { let daily: Daily?, glucoseSummary: GSum? }
    struct Metrics: Decodable { let score: Double?, hours: Double?, deep: Double?, light: Double?, rem: Double?, awake: Double?, hrv: Double?, rhr: Double?, steps: Double?, stressAvg: Double?, bbMax: Double?, bbMin: Double?, readiness: Double? }
    struct Part: Decodable { let metrics: Metrics? }
    struct Usual: Decodable { let days: Int, night: Part?, day: Part?, glucoseSummary: GSum? }
    struct Range: Decodable { let median: Double?, lo: Double?, hi: Double? }
    struct Trend: Decodable { let key: String, label: String, unit: String, value: Double?, usual: Range?, status: String? }
    let day: String?, days: [String], night: Night?, today: Today?, usual: Usual?, trends: [Trend]?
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
// Morgenmeldung (shared/analysis/morning.mjs): je Größe Wert, Pfeil, Abweichung, deutlich, letzte 7 Morgen 0..1.
struct Morning: Decodable {
    struct Row: Codable { let key: String, text: String, unit: String, dir: String, devText: String, off: Bool, week: [Double] }
    let night: String, rows: [Row], body: String
}

struct BasalNeed: Decodable {
    struct Day: Decodable { let date: String, ratio: Double?, type: String }
    struct Window: Decodable { let from: Int, to: Int }
    struct Kind: Decodable { let key: String, label: String, n: Int, median: Double?, low: Double?, high: Double?, diff: Double?, window: Window? }
    struct Switch: Decodable { let direction: String, start: String, end: String, days: Int, median: Double?, base: Double?, types: [String: Int] }
    struct Today: Decodable { let type: String, label: String, ratio: Double?, hours: Int, rhrDelta: Double? }
    let days: [Day], types: [Kind], switches: [Switch], today: Today?
}
