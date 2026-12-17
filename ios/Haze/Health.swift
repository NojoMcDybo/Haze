import Foundation
import HealthKit

// Liest aus Apple Health, was Dexcom G7 und Garmin Connect dort ablegen, im Rohformat für shared/sync/health.mjs.
// Zeiten in UTC-ms. Nur lesen, nie schreiben.
enum Health {
    static let store = HKHealthStore()
    static var available: Bool { HKHealthStore.isHealthDataAvailable() }

    private static let readTypes: Set<HKObjectType> = [
        HKQuantityType(.bloodGlucose), HKQuantityType(.heartRate), HKQuantityType(.restingHeartRate),
        HKQuantityType(.stepCount), HKQuantityType(.activeEnergyBurned), HKCategoryType(.sleepAnalysis), HKObjectType.workoutType(),
    ]
    private static let mgdl = HKUnit(from: "mg/dL")
    private static let bpm = HKUnit.count().unitDivided(by: .minute())

    static func authorize() async throws {
        try await store.requestAuthorization(toShare: [], read: readTypes)
    }

    static func load(days: Int) async throws -> [String: Any] {
        let since = Calendar.current.date(byAdding: .day, value: -days, to: .now)!
        async let glucose = quantities(.bloodGlucose, mgdl, since)
        async let hr = quantities(.heartRate, bpm, since)
        async let rhr = quantities(.restingHeartRate, bpm, since)
        async let steps = dailySteps(since)
        async let sleep = readSleep(since)
        async let workouts = readWorkouts(since)
        return ["glucose": try await glucose, "hr": try await hr, "rhr": try await rhr, "steps": try await steps,
                "sleep": try await sleep, "workouts": try await workouts]
    }

    private static func ms(_ d: Date) -> Double { (d.timeIntervalSince1970 * 1000).rounded() }
    private static func range(_ since: Date) -> NSPredicate { HKQuery.predicateForSamples(withStart: since, end: nil) }

    private static func quantities(_ id: HKQuantityTypeIdentifier, _ unit: HKUnit, _ since: Date) async throws -> [[Double]] {
        let query = HKSampleQueryDescriptor(predicates: [.quantitySample(type: HKQuantityType(id), predicate: range(since))],
                                            sortDescriptors: [SortDescriptor(\.startDate)])
        return try await query.result(for: store).map { [ms($0.startDate), $0.quantity.doubleValue(for: unit)] }
    }

    // Tagessummen über alle Quellen; HealthKit entfernt dabei Doppelzählungen von iPhone und Uhr.
    private static func dailySteps(_ since: Date) async throws -> [[Double]] {
        let start = Calendar.current.startOfDay(for: since)
        let query = HKStatisticsCollectionQueryDescriptor(
            predicate: .quantitySample(type: HKQuantityType(.stepCount), predicate: range(start)),
            options: .cumulativeSum, anchorDate: start, intervalComponents: DateComponents(day: 1))
        let collection = try await query.result(for: store)
        var out: [[Double]] = []
        collection.enumerateStatistics(from: start, to: .now) { stats, _ in
            if let sum = stats.sumQuantity() { out.append([ms(stats.startDate), sum.doubleValue(for: .count())]) }
        }
        return out
    }

    private static func readSleep(_ since: Date) async throws -> [[String: Any]] {
        let query = HKSampleQueryDescriptor(predicates: [.categorySample(type: HKCategoryType(.sleepAnalysis), predicate: range(since))],
                                            sortDescriptors: [SortDescriptor(\.startDate)])
        return try await query.result(for: store).map { s -> [String: Any] in
            let stage = switch s.value {
            case HKCategoryValueSleepAnalysis.inBed.rawValue: "inBed"
            case HKCategoryValueSleepAnalysis.awake.rawValue: "awake"
            case HKCategoryValueSleepAnalysis.asleepCore.rawValue: "core"
            case HKCategoryValueSleepAnalysis.asleepDeep.rawValue: "deep"
            case HKCategoryValueSleepAnalysis.asleepREM.rawValue: "rem"
            default: "asleep"
            }
            return ["start": ms(s.startDate), "end": ms(s.endDate), "stage": stage, "source": s.sourceRevision.source.bundleIdentifier]
        }
    }

    private static func readWorkouts(_ since: Date) async throws -> [[String: Any]] {
        let query = HKSampleQueryDescriptor(predicates: [.workout(range(since))], sortDescriptors: [SortDescriptor(\.startDate)])
        return try await query.result(for: store).map { w -> [String: Any] in
            let heart = w.statistics(for: HKQuantityType(.heartRate))
            let energy = w.statistics(for: HKQuantityType(.activeEnergyBurned))
            return ["id": w.uuid.uuidString, "start": ms(w.startDate), "end": ms(w.endDate), "type": typeKey(w.workoutActivityType),
                    "avgHr": heart?.averageQuantity()?.doubleValue(for: bpm) ?? NSNull(),
                    "maxHr": heart?.maximumQuantity()?.doubleValue(for: bpm) ?? NSNull(),
                    "kcal": energy?.sumQuantity()?.doubleValue(for: .kilocalorie()) ?? NSNull()]
        }
    }

    // Namen wie bei Garmin (activityType.typeKey), damit die Engine sie gleich behandelt.
    private static func typeKey(_ t: HKWorkoutActivityType) -> String {
        switch t {
        case .running: "running"
        case .cycling: "cycling"
        case .walking: "walking"
        case .hiking: "hiking"
        case .swimming: "lap_swimming"
        case .traditionalStrengthTraining, .functionalStrengthTraining: "strength_training"
        case .highIntensityIntervalTraining: "hiit"
        case .yoga: "yoga"
        case .elliptical: "elliptical"
        case .rowing: "indoor_rowing"
        default: "sonstige"
        }
    }
}
