import Foundation
import JavaScriptCore

// Die Analyse-Engine aus shared/ (gebündelt als engine.js) in JavaScriptCore. Ein Kontext, eine Warteschlange:
// load() behält die Daten im Kontext, analyze() rechnet darauf. Ein- und Ausgabe als JSON-Text.
final class Engine: @unchecked Sendable {
    enum Failure: LocalizedError {
        case missing, script(String)
        var errorDescription: String? {
            switch self {
            case .missing: "Die Analyse-Engine fehlt im App-Paket."
            case .script(let m): "Analyse-Engine: \(m)"
            }
        }
    }

    private let queue = DispatchQueue(label: "de.nojo.haze.engine", qos: .userInitiated)
    private var context: JSContext?
    private var lastError: String?

    func load(health: [String: Any], share: Any, tandem: [Any], garmin: [String: Any], g7: [[Double?]] = [], now: Date = .now) async throws -> LoadResult {
        let data = try await run {
            try self.call("load", ["health": health, "share": share, "tandem": tandem, "garmin": garmin, "g7": g7, "zone": TimeZone.current.identifier, "now": now.timeIntervalSince1970 * 1000])
        }
        return try JSONDecoder().decode(LoadResult.self, from: data)
    }

    func forecast(now: Date = .now) async throws -> Forecast? {
        let data = try await run { try self.call("forecast", ["now": now.timeIntervalSince1970 * 1000]) }
        if data == Data("null".utf8) { return nil }
        return try JSONDecoder().decode(Forecast.self, from: data)
    }

    func demo(now: Date = .now) async throws -> LoadResult {
        let data = try await run { try self.call("demo", ["zone": TimeZone.current.identifier, "now": now.timeIntervalSince1970 * 1000]) }
        return try JSONDecoder().decode(LoadResult.self, from: data)
    }

    func controlIQ(now: Date = .now) async throws -> ControlIQ? {
        let data = try await run { try self.call("controlIq", ["now": now.timeIntervalSince1970 * 1000]) }
        if data == Data("null".utf8) { return nil }
        return try JSONDecoder().decode(ControlIQ.self, from: data)
    }

    func morning(test: Bool = false, now: Date = .now) async throws -> Morning? {
        let data = try await run { try self.call("morningNote", ["now": now.timeIntervalSince1970 * 1000, "test": test]) }
        if data == Data("null".utf8) { return nil }
        return try JSONDecoder().decode(Morning.self, from: data)
    }

    func basalNeed(now: Date = .now) async throws -> BasalNeed? {
        let data = try await run { try self.call("basalDays", ["now": now.timeIntervalSince1970 * 1000]) }
        if data == Data("null".utf8) { return nil }
        return try JSONDecoder().decode(BasalNeed.self, from: data)
    }

    func longterm() async throws -> Longterm? {
        let data = try await run { try self.call("longterm", ["permutations": 199]) }
        if data == Data("null".utf8) { return nil }
        return try JSONDecoder().decode(Longterm.self, from: data)
    }

    func body(now: Date = .now) async throws -> BodyDay? {
        let data = try await run { try self.call("body", ["now": now.timeIntervalSince1970 * 1000]) }
        if data == Data("null".utf8) { return nil }
        return try JSONDecoder().decode(BodyDay.self, from: data)
    }

    struct GarminPlan: Decodable { let date: String, paths: [String: String] }
    struct GarminRows: Decodable { let rows: String, series: String }

    func garminPlan(displayName: String, fetched: [String: [String: Double]], budget: Int, now: Date = .now) async throws -> [GarminPlan] {
        let data = try await run {
            try self.call("garminPlan", ["displayName": displayName, "fetched": fetched, "budget": budget, "zone": TimeZone.current.identifier, "now": now.timeIntervalSince1970 * 1000])
        }
        return try JSONDecoder().decode([GarminPlan].self, from: data)
    }

    func garminDay(date: String, raw: [String: String]) async throws -> GarminRows {
        let data = try await run { try self.call("garminDay", ["date": date, "raw": raw]) }
        return try JSONDecoder().decode(GarminRows.self, from: data)
    }

    func outlook(hr: Double, glucose: Double) async throws -> Outlook? {
        let data = try await run { try self.call("outlook", ["hr": hr, "glucose": glucose]) }
        if data == Data("null".utf8) { return nil }
        return try JSONDecoder().decode(Outlook.self, from: data)
    }

    // Weniger Permutationen bei 90 Tagen: ohne JIT rechnet JavaScriptCore etwa viermal langsamer als Node.
    // Ohne Permutationen etwa achtmal schneller, dann aber ohne geprüfte Zusammenhänge (insights.found leer).
    func analyze(days: Int, quick: Bool = false) async throws -> Analysis? {
        let data = try await run { try self.call("analyze", ["days": days, "permutations": quick ? 0 : days > 14 ? 199 : 999]) }
        if data == Data("null".utf8) { return nil }
        return try JSONDecoder().decode(Analysis.self, from: data)
    }

    // Auch für Erweiterungen in anderen Dateien (Meals.swift).
    func run(_ work: @escaping () throws -> Data) async throws -> Data {
        try await withCheckedThrowingContinuation { cont in
            queue.async {
                do { cont.resume(returning: try work()) } catch { cont.resume(throwing: error) }
            }
        }
    }

    func call(_ name: String, _ input: [String: Any]) throws -> Data {
        let ctx = try prepared()
        let json = String(decoding: try JSONSerialization.data(withJSONObject: input), as: UTF8.self)
        lastError = nil
        let result = ctx.objectForKeyedSubscript("HazeEngine")?.objectForKeyedSubscript(name)?.call(withArguments: [json])
        if let message = lastError { throw Failure.script(message) }
        guard let result, result.isString, let text = result.toString() else { throw Failure.script("keine Antwort von \(name)") }
        return Data(text.utf8)
    }

    private func prepared() throws -> JSContext {
        if let context { return context }
        guard let url = Bundle.main.url(forResource: "engine", withExtension: "js"),
              let code = try? String(contentsOf: url, encoding: .utf8),
              let ctx = JSContext() else { throw Failure.missing }
        ctx.exceptionHandler = { [weak self] _, exception in self?.lastError = exception?.toString() ?? "unbekannter Fehler" }
        ctx.evaluateScript(code, withSourceURL: url)
        if let message = lastError { throw Failure.script(message) }
        context = ctx
        return ctx
    }
}
