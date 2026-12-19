import Foundation
import FoundationModels
import HealthKit
import Observation
import Security

// Mahlzeiten: eintragen (Aufnahme oder Diktat → Bestandteile → BLS/Barcode), speichern, nach Health schreiben, im Verlauf zeigen.
// Haze schätzt Lebensmittel und Mengen und zeigt, was war. Keine Dosis, keine Hinweise zum Insulin, keine Übergabe an Pumpe
// oder Bolusrechner; FPE nur als Nährwert (MDCG 2019-11). Gespeichert wird nur auf diesem iPhone, ohne iCloud-Backup.

struct Food: Codable, Hashable {
    let code: String
    let name: String
    var kcal: Double?, ew: Double?, f: Double?, kh: Double?, bst: Double?, zu: Double?, salz: Double?, alk: Double?
    var unit: String?
    var pack: Double?
}

struct MealItem: Codable, Hashable, Identifiable {
    var id = UUID()
    var name: String
    var suche: String
    var menge: Double
    var einheit: String
    // barcode, gesagt, video, getippt, geschaetzt
    var src: String
    var food: Food?
    var kh = 0.0, f = 0.0, ew = 0.0, kcal = 0.0, lo = 0.0, hi = 0.0

    var srcLabel: String { ["barcode": "Barcode", "gesagt": "gesagt", "video": "Video", "getippt": "getippt"][src] ?? "geschätzt" }
}

struct MealTotal: Codable, Hashable {
    var kh = 0.0, f = 0.0, ew = 0.0, kcal = 0.0, lo = 0.0, hi = 0.0, fpe = 0.0
}

struct LoggedMeal: Codable, Identifiable {
    var id: String
    var time: Date
    var name: String
    var items: [MealItem]
    var total: MealTotal
    var plateCm: Double?
    var inHealth = false
}

struct MealSummary: Decodable, Identifiable, Hashable {
    struct Bolus: Decodable, Hashable { let time: Double, insulin: Double, carbs: Double? }
    let id: String, time: Double, name: String
    let kh: Double?, f: Double?, ew: Double?
    let source: String
    let bolus: Bolus?
    var date: Date { Date(timeIntervalSince1970: time / 1000) }
}

struct MealDetail: Decodable {
    struct Bolus: Decodable { let time: Double, insulin: Double, auto: Bool }
    struct Similar: Decodable { let n: Int, names: [String], points: [[Double]], tiles: Tiles? }
    struct At: Decodable { let value: Double, after: Double }
    struct Tiles: Decodable { let start: Double?, rise: Double?, peak: At?, late: At?, inRange: Double? }
    let meal: MealSummary
    let hours: Double
    let points: [[Double]]
    let boluses: [Bolus]
    // [Zeit, KH, Eiweiß, Fett] in g/h, Schema
    let curves: [[Double]]
    let similar: Similar
    let tiles: Tiles
    // KH-Faktor bei diesem Essen: gebolt (KH / Bolus) → laut Verlauf nachträglich, mit der Belastung des Tages. Nur privat.
    struct Factor: Decodable { let bolused: Double, after: Double?, auto: Double, load: Load }
    let factor: Factor?
}

// Belastung des Tages bis zur Mahlzeit (shared/analysis/carbfactor.mjs): Garmin-Trainingslast, sonst Trainingsminuten.
struct Load: Decodable, Hashable {
    struct Top: Decodable, Hashable { let type: String?, minutes: Int, part: String }
    let load: Double?, minutes: Int, high: Bool, top: Top?

    var value: String { load.map { "Belastung \(Int($0))" } ?? (minutes > 0 ? "\(minutes) min Training" : "ruhiger Tag") }
    var reason: String? {
        guard let t = top else { return nil }
        return "\(Load.kind(t.type)) \(t.minutes) min am \(t.part)"
    }

    // Kurzname der Trainingsart (Garmin- und Health-Namen), sonst „Training“.
    static func kind(_ type: String?) -> String {
        ["running": "Lauf", "trail_running": "Lauf", "treadmill_running": "Lauf", "cycling": "Rad", "road_biking": "Rad", "indoor_cycling": "Rad", "mountain_biking": "Rad",
         "walking": "Gehen", "hiking": "Wandern", "swimming": "Schwimmen", "lap_swimming": "Schwimmen", "strength_training": "Kraft", "soccer": "Fußball", "basketball": "Basketball"][type ?? ""] ?? "Training"
    }
}

// KH-Faktor jetzt (Schätzung aus 14 Tagen, getrennt nach Belastung) und der Faktor aus der Pumpe. Nur Anzeige, nur privat.
struct CarbFactor: Decodable {
    struct Day: Decodable, Hashable { let day: String, value: Double?, high: Bool, today: Bool }
    let value: Double?, n: Int, split: Bool, load: Load, pump: Double?, isf: Bool, days: [Day]
}

// Beim Sprechen erkannt: Name, Menge (oder „Menge?“, wenn keine genannt wurde) und ob KH, Fett oder Eiweiß überwiegt.
struct Heard: Hashable {
    let name: String, menge: Double, einheit: String, kind: String, stated: Bool
    var label: String { stated ? "\(Int(menge)) \(einheit)" : "Menge?" }
}

// Antwort der Zuordnung: wie Daedalos /eintraege, nur was und wie viel.
struct Parsed: Codable, Hashable { var name: String, suche: String, menge: Double, einheit: String, von: Int }

extension Engine {
    private struct Resolved: Decodable {
        struct Row: Decodable { let name: String, suche: String, menge: Double, einheit: String, src: String, food: Food?, kh: Double, f: Double, ew: Double, kcal: Double, lo: Double, hi: Double }
        let rows: [Row]
        let total: MealTotal
    }

    func meals(_ logged: [[String: Any]], now: Date = .now) async throws -> [MealSummary] {
        let data = try await run { try self.call("meals", ["logged": logged, "now": now.timeIntervalSince1970 * 1000]) }
        return try JSONDecoder().decode([MealSummary].self, from: data)
    }

    func factor(_ logged: [[String: Any]], now: Date = .now) async throws -> CarbFactor? {
        let data = try await run { try self.call("factor", ["logged": logged, "now": now.timeIntervalSince1970 * 1000]) }
        if data == Data("null".utf8) { return nil }
        return try JSONDecoder().decode(CarbFactor.self, from: data)
    }

    func meal(_ logged: [[String: Any]], id: String, hours: Int) async throws -> MealDetail? {
        let data = try await run { try self.call("meal", ["logged": logged, "id": id, "hours": hours]) }
        if data == Data("null".utf8) { return nil }
        return try JSONDecoder().decode(MealDetail.self, from: data)
    }

    func foods(_ query: String) async throws -> [Food] {
        let data = try await run { try self.call("foods", ["query": query, "n": 8]) }
        return try JSONDecoder().decode([Food].self, from: data)
    }

    func offFood(code: String, json: Any) async throws -> Food? {
        let data = try await run { try self.call("offFood", ["code": code, "json": json]) }
        if data == Data("null".utf8) { return nil }
        return try JSONDecoder().decode(Food.self, from: data)
    }

    // Nur gültige Mengen gehen hinein (wie resolve in shared/food/nutrients.mjs), damit die Zeilen in derselben Reihenfolge zurückkommen.
    func nutrients(_ items: [MealItem]) async throws -> ([MealItem], MealTotal) {
        let valid = items.filter { $0.menge > 0 && $0.menge <= 5000 }
        let list = try valid.map { try JSONSerialization.jsonObject(with: JSONEncoder().encode($0)) }
        let data = try await run { try self.call("nutrients", ["items": list]) }
        let r = try JSONDecoder().decode(Resolved.self, from: data)
        let rows = zip(valid, r.rows).map { item, row in
            var i = item
            i.food = row.food; i.kh = row.kh; i.f = row.f; i.ew = row.ew; i.kcal = row.kcal; i.lo = row.lo; i.hi = row.hi
            return i
        }
        return (rows, r.total)
    }
}

@MainActor @Observable
final class Meals {
    private(set) var logged: [LoggedMeal] = Meals.read()
    private(set) var list: [MealSummary] = []
    // Entwurf: Ergebnis der Aufnahme oder des Diktats, bis „Eintragen“.
    var draft: [MealItem] = []
    private(set) var total = MealTotal()
    var name = ""
    var time = Date.now
    var plateCm: Double?
    private(set) var assigning = false
    var note: String?
    // Beim Sprechen (nur Ton): erkannte Zeilen, noch ohne Nährwerte; `listening` = die Zuordnung rechnet gerade.
    private(set) var heard: [Heard] = []
    private(set) var listening = false
    // Nach dem Loslassen: was gesagt wurde und wer zuordnet (für die Karte „Haze ordnet zu“).
    private(set) var said = ""
    // Zuordnung leer: Treffer der gesagten Wörter direkt im BLS, zum Antippen.
    private(set) var fallback: [Food] = []
    private(set) var factor: CarbFactor?
    @ObservationIgnored weak var model: Model?
    @ObservationIgnored private var hearing: Task<Void, Never>?
    @ObservationIgnored private var heardAt = Date.distantPast
    @ObservationIgnored private var heardText = ""
    @ObservationIgnored private var latest = ""
    @ObservationIgnored private var barcodes: [String: Food] = [:]

    private var engine: Engine? { model?.engine }

    // MARK: Liste und Verlauf

    func refresh() async {
        guard let engine else { return }
        list = (try? await engine.meals(Self.payload(logged))) ?? []
        factor = try? await engine.factor(Self.payload(logged))
        // Verlauf auf „Jetzt“ (48 h) mit denselben Einträgen, damit eine neue Mahlzeit gleich dort erscheint.
        if let t = try? await engine.timeline(Self.payload(logged)) { model?.timeline = t }
    }

    func detail(_ id: String, hours: Int) async -> MealDetail? {
        try? await engine?.meal(Self.payload(logged), id: id, hours: hours)
    }

    func loggedMeal(_ id: String) -> LoggedMeal? { logged.first { $0.id == id } }

    private static func payload(_ l: [LoggedMeal]) -> [[String: Any]] {
        l.map { m in
            ["id": m.id, "time": m.time.timeIntervalSince1970 * 1000, "name": m.name, "kh": m.total.kh, "f": m.total.f, "ew": m.total.ew, "kcal": m.total.kcal,
             "items": m.items.map { ["name": $0.name, "suche": $0.suche] }]
        }
    }

    // MARK: Entwurf

    func begin() {
        hearing?.cancel(); hearing = nil
        draft = []; total = MealTotal(); name = ""; time = .now; plateCm = nil; note = nil; heard = []; assigning = false
        listening = false; said = ""; fallback = []; heardText = ""; latest = ""; heardAt = .distantPast
    }

    func resolve() async {
        guard let engine else { return }
        if let r = try? await engine.nutrients(draft) {
            // Zeilen, die beim Rechnen geändert wurden, nicht zurücksetzen: nur übernehmen, was noch gleich ist.
            for row in r.0 { if let i = draft.firstIndex(where: { $0.id == row.id }), draft[i].menge == row.menge { draft[i] = row } }
            total = r.1
        }
        if name.isEmpty { name = Self.title(draft) }
    }

    func step(_ id: UUID, by d: Double) {
        guard let i = draft.firstIndex(where: { $0.id == id }) else { return }
        draft[i].menge = max(5, (draft[i].menge + d).rounded())
        Task { await resolve() }
    }

    func remove(_ id: UUID) { draft.removeAll { $0.id == id }; Task { await resolve() } }

    func add(_ food: Food) {
        draft.append(MealItem(name: food.name, suche: food.name, menge: food.pack.map { min($0, 100) } ?? 100, einheit: food.unit == "ml" ? "ml" : "g", src: "getippt", food: food))
        Task { await resolve() }
    }

    func search(_ q: String) async -> [Food] { (try? await engine?.foods(q)) ?? [] }

    // MARK: Barcode (Open Food Facts, ODbL); 15 Abfragen je Minute erlaubt, daher je Code nur einmal je Start.

    func barcode(_ code: String) async -> Food? {
        if let f = barcodes[code] { return f }
        guard code.allSatisfy(\.isNumber), [8, 12, 13, 14].contains(code.count), let engine,
              let url = URL(string: "https://world.openfoodfacts.org/api/v2/product/\(code).json?fields=code,product_name,product_name_de,brands,quantity,product_quantity,product_quantity_unit,nutriments")
        else { return nil }
        var r = URLRequest(url: url, timeoutInterval: 8)
        r.setValue("Haze/0.4 (iOS)", forHTTPHeaderField: "User-Agent")
        guard let (d, resp) = try? await URLSession.shared.data(for: r), (resp as? HTTPURLResponse)?.statusCode == 200,
              let json = try? JSONSerialization.jsonObject(with: d), let food = try? await engine.offFood(code: code, json: json) else { return nil }
        barcodes[code] = food
        return food
    }

    // MARK: Zuordnung durch die KI

    // Live beim Sprechen: höchstens alle 1,5 s und nur mit dem Modell auf dem Gerät (kostet nichts, verlässt das iPhone nicht).
    // Runde 7: schon ab einem Wort mit 3 Buchstaben (vorher erst ab 7 Zeichen, „Apfel“ kam nie an), und was während einer
    // laufenden Zuordnung dazukommt, wird danach noch einmal zugeordnet (vorher fehlten die letzten Wörter).
    func hear(_ text: String) {
        latest = text
        guard Assistant.onDevice, text != heardText, text.contains(where: \.isLetter),
              text.split(whereSeparator: { !$0.isLetter }).contains(where: { $0.count >= 3 }) else { return }
        listening = true
        guard hearing == nil else { return }
        let wait = max(0, 1.5 - Date.now.timeIntervalSince(heardAt))
        hearing = Task {
            if wait > 0 { try? await Task.sleep(for: .seconds(wait)) }
            guard !Task.isCancelled else { return }
            let t = latest
            heardText = t
            heardAt = .now
            if let p = try? await Assistant.local(Assistant.prompt(text: t, bisher: [], plateCm: nil, images: 0)), !Task.isCancelled {
                let items = p.map { MealItem(name: $0.name, suche: $0.suche, menge: $0.menge, einheit: $0.einheit == "ml" ? "ml" : "g", src: "gesagt") }
                let rows = (try? await engine?.nutrients(items))?.0 ?? items
                guard !Task.isCancelled else { return }
                heard = rows.map { r in
                    let kind = r.f * 9 > r.kh * 4 && r.f * 9 >= r.ew * 4 ? "f" : r.ew > r.kh && r.ew * 4 > r.f * 9 ? "ew" : "kh"
                    return Heard(name: r.name, menge: r.menge, einheit: r.einheit, kind: kind, stated: Meals.stated(r.name, in: t))
                }
            }
            guard !Task.isCancelled else { return }
            hearing = nil
            listening = false
            if latest != heardText { hear(latest) }
        }
    }

    // shortcut: Menge gilt als genannt, wenn bis zu drei Wörter vor dem Lebensmittel eine Zahl oder ein Mengenwort steht; reicht für „Menge?“, ersetzt keine Grammatik.
    static func stated(_ name: String, in text: String) -> Bool {
        let words = text.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
        let key = name.lowercased().split { !$0.isLetter }.first.map { String($0.prefix(5)) } ?? ""
        guard !key.isEmpty, let i = words.firstIndex(where: { $0.hasPrefix(key) }) else { return false }
        let units: Set<String> = ["ein", "eine", "einen", "einem", "zwei", "drei", "vier", "halbe", "halben", "halb", "viertel", "löffel", "el", "tl", "esslöffel", "teelöffel", "packung", "scheibe", "scheiben", "stück", "glas", "tasse", "portion", "schüssel", "becher", "dose", "hand", "handvoll", "prise", "g", "gramm", "ml", "liter", "kilo"]
        return words[max(0, i - 3)..<i].contains { units.contains($0) || $0.allSatisfy(\.isNumber) }
    }

    /// Sofort beim Loslassen, noch bevor das Ergebnis aufgeht: Haze zeigt dort gleich „ordnet zu“ statt kurz einer leeren Liste.
    func prepare(said text: String) {
        said = text.trimmingCharacters(in: .whitespacesAndNewlines)
        note = nil
        fallback = []
        assigning = true
    }

    /// Nach der Aufnahme: Gesagtes, Bilder (nur mit eigenem Schlüssel) und Barcode-Zeilen → Bestandteile → Nährwerte.
    /// Was beim Sprechen schon erkannt war, steht sofort als Zeile da und wird danach durch die genaue Zuordnung ersetzt.
    func assign(text: String, images: [Data], found: [MealItem]) async {
        hearing?.cancel(); hearing = nil; listening = false
        let said = text.trimmingCharacters(in: .whitespacesAndNewlines)
        self.said = said
        guard !said.isEmpty || !images.isEmpty else {
            draft = found
            await resolve()
            assigning = false
            if found.isEmpty { note = "Nichts gehört oder gesehen. Unten kannst du etwas ergänzen." }
            return
        }
        assigning = true
        defer { assigning = false }
        draft = found + heard.map { MealItem(name: $0.name, suche: $0.name, menge: $0.menge, einheit: $0.einheit, src: "gesagt") }
        await resolve()
        do {
            let parsed = try await Assistant.entries(text: said, bisher: found, images: images, plateCm: plateCm)
            let lower = said.lowercased()
            let rows: [MealItem] = parsed.map { p in
                if p.von >= 0, p.von < found.count {
                    var i = found[p.von]
                    if i.menge != p.menge { i.menge = p.menge; i.src = "gesagt" }
                    return i
                }
                // shortcut: „gesagt“, wenn der Name im Gesagten vorkommt, sonst aus dem Bild; das Modell sagt nicht, woher die Menge kommt.
                let spoken = lower.contains(p.name.lowercased()) || lower.contains(p.suche.lowercased())
                return MealItem(name: p.name, suche: p.suche, menge: p.menge, einheit: p.einheit == "ml" ? "ml" : "g", src: spoken ? "gesagt" : images.isEmpty ? "geschaetzt" : "video")
            }
            // Leere Antwort, aber beim Sprechen schon etwas erkannt: das Erkannte behalten statt alles zu löschen.
            if !rows.isEmpty || draft.isEmpty { draft = rows }
            name = ""
            await resolve()
            if draft.isEmpty { await nothing(said) }
            if !images.isEmpty && !Assistant.cloudReady { note = "Bilder ausgewertet nur mit eigenem Schlüssel (Einstellungen › Mahlzeit)." }
        } catch {
            note = error.localizedDescription
            if draft.isEmpty { fallback = await words(said) }
        }
    }

    // Zuordnung ohne Ergebnis: sagen, dass nichts kam, und die gesagten Wörter direkt im BLS suchen.
    private func nothing(_ said: String) async {
        fallback = await words(said)
        note = said.isEmpty ? "Auf den Bildern nichts erkannt." : "Zu „\(said)“ hat die Zuordnung nichts geliefert."
    }

    private func words(_ said: String) async -> [Food] {
        var out: [Food] = []
        let words = said.split(whereSeparator: { !$0.isLetter }).map(String.init).filter { $0.count >= 3 }
        for q in [said] + words where out.count < 3 {
            for f in await search(q) where out.count < 3 && !out.contains(where: { $0.code == f.code }) { out.append(f) }
        }
        return out
    }

    // Treffer aus dem BLS übernehmen (100 g, wie beim Ergänzen von Hand).
    func take(_ food: Food) {
        fallback = []
        note = nil
        draft.append(MealItem(name: food.name, suche: food.name, menge: 100, einheit: food.unit == "ml" ? "ml" : "g", src: "getippt", food: food))
        Task { await resolve() }
    }

    static var assigner: String { Assistant.onDevice ? "Apple Intelligence auf dem iPhone" : Assistant.cloudReady ? "Claude mit deinem Schlüssel" : "keine KI verfügbar" }

    // MARK: Speichern

    @discardableResult func save() async -> String {
        await resolve()
        let id = UUID().uuidString
        var m = LoggedMeal(id: id, time: time, name: name.isEmpty ? Self.title(draft) : name, items: draft, total: total, plateCm: plateCm)
        m.inHealth = (try? await MealHealth.write(m)) ?? false
        logged.append(m)
        logged.sort { $0.time < $1.time }
        Self.write(logged)
        await refresh()
        return id
    }

    func delete(_ id: String) async {
        guard let m = loggedMeal(id) else { return }
        if m.inHealth { try? await MealHealth.delete(id) }
        logged.removeAll { $0.id == id }
        Self.write(logged)
        await refresh()
    }

    private static func title(_ items: [MealItem]) -> String {
        let n = items.prefix(2).map(\.name)
        return n.isEmpty ? "Mahlzeit" : n.joined(separator: " mit ")
    }

    // Datei statt UserDefaults: mehr als ein paar Einträge, und vom iCloud-Backup ausgenommen (Gesundheitsdaten).
    private static var file: URL {
        let dir = URL.applicationSupportDirectory
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appending(path: "meals.json")
    }

    private static func read() -> [LoggedMeal] {
        (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode([LoggedMeal].self, from: $0) } ?? []
    }

    private static func write(_ l: [LoggedMeal]) {
        guard let d = try? JSONEncoder().encode(l) else { return }
        var url = file
        // Bis zum ersten Entsperren geschützt, danach lesbar: Haze rechnet auch gesperrt (G7, Puls) und darf die Liste nie leer sehen.
        try? d.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        var v = URLResourceValues()
        v.isExcludedFromBackup = true
        try? url.setResourceValues(v)
    }
}

// KH, Fett, Eiweiß und kcal als Lebensmittel-Korrelation nach Health. FPE bleibt in Haze (kein Typ dafür, und keine KH).
enum MealHealth {
    static let key = "de.nojo.haze.meal"
    static let types: [(HKQuantityTypeIdentifier, HKUnit, KeyPath<MealTotal, Double>)] = [
        (.dietaryCarbohydrates, .gram(), \.kh), (.dietaryFatTotal, .gram(), \.f), (.dietaryProtein, .gram(), \.ew), (.dietaryEnergyConsumed, .kilocalorie(), \.kcal),
    ]

    static func write(_ m: LoggedMeal) async throws -> Bool {
        guard Health.available else { return false }
        try await Health.store.requestAuthorization(toShare: Set(types.map { HKQuantityType($0.0) }), read: [])
        let meta: [String: Any] = [HKMetadataKeyFoodType: m.name, key: m.id]
        let samples = Set(types.compactMap { id, unit, path -> HKSample? in
            let v = m.total[keyPath: path]
            guard v > 0, Health.store.authorizationStatus(for: HKQuantityType(id)) == .sharingAuthorized else { return nil }
            return HKQuantitySample(type: HKQuantityType(id), quantity: HKQuantity(unit: unit, doubleValue: v), start: m.time, end: m.time, metadata: meta)
        })
        guard !samples.isEmpty else { return false }
        try await Health.store.save(HKCorrelation(type: HKCorrelationType(.food), start: m.time, end: m.time, objects: samples, metadata: meta))
        return true
    }

    static func delete(_ id: String) async throws {
        let p = HKQuery.predicateForObjects(withMetadataKey: key, allowedValues: [id])
        for t in types.map({ HKQuantityType($0.0) as HKObjectType }) + [HKCorrelationType(.food)] {
            try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
                Health.store.deleteObjects(of: t, predicate: p) { _, _, e in if let e { c.resume(throwing: e) } else { c.resume() } }
            }
        }
    }
}

// Eigener Claude-Schlüssel je Person: nur im Schlüsselbund dieses Geräts, nur entsperrt lesbar, ohne App Group und ohne iCloud.
enum ApiKey {
    private static let base: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "de.nojo.haze.anthropic", kSecAttrAccount as String: "key"]

    static func load() -> String? {
        var q = base
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &item) == errSecSuccess, let d = item as? Data else { return nil }
        return String(data: d, encoding: .utf8)
    }

    static func save(_ key: String) throws {
        delete()
        var q = base
        q[kSecValueData as String] = Data(key.utf8)
        q[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        let s = SecItemAdd(q as CFDictionary, nil)
        guard s == errSecSuccess else { throw Problem("Schlüsselbund: Fehler \(s)") }
    }

    static func delete() { SecItemDelete(base as CFDictionary) }
}

@Generable
struct GenEntries {
    @Guide(description: "Vollständige neue Liste der Einträge")
    var eintraege: [GenEntry]
}

@Generable
struct GenEntry {
    @Guide(description: "kurzer deutscher Name, so wie ihn ein Mensch sagt")
    var name: String
    @Guide(description: "ein bis drei Wörter zum Finden im Bundeslebensmittelschlüssel, Grundform ohne Marke")
    var suche: String
    @Guide(description: "Gesamtmenge in Gramm, bei Getränken in Millilitern")
    var menge: Double
    @Guide(description: "ml für Getränke, sonst g")
    var einheit: String
    @Guide(description: "Nummer des bisherigen Eintrags, den dieser fortführt, sonst -1")
    var von: Int
}

// Zuerst das Apple-Modell auf dem Gerät (nur Text; Bilder nimmt es erst ab iOS 27), sonst der eigene Schlüssel.
// In die Cloud gehen nur Bilder ohne EXIF, das Gesagte und der Tellerdurchmesser, keine Glukose-, Bolus- oder Diagnosedaten.
enum Assistant {
    struct Failure: LocalizedError { let errorDescription: String? }

    static var onDevice: Bool { if case .available = SystemLanguageModel.default.availability { true } else { false } }
    static var cloudReady: Bool { ApiKey.load() != nil }
    static let model = "claude-sonnet-5-5"

    // Wie Daedalos server/src/handler.js (SYSTEM), ergänzt um Barcode und Tellermaß.
    static let system = """
    Du führst ein Ernährungsprotokoll. Du bekommst die bisherigen Einträge (nummeriert ab 0), dazu einen diktierten Satz, manchmal Bilder einer Mahlzeit aus mehreren Blickwinkeln und den gemessenen Tellerdurchmesser. Gib die vollständige neue Liste der Einträge zurück.

    - name: kurzer deutscher Name, so wie ihn ein Mensch sagt, z. B. „Haferflocken“, „Orangensaft“.
    - suche: ein bis drei Wörter, mit denen man das Lebensmittel im Bundeslebensmittelschlüssel findet: Grundform, ohne Marke, ohne Mengenangabe, z. B. „Banane“, „Speisequark mager“, „Vollmilch“, „Teigwaren gekocht“.
    - menge: Gesamtmenge in Gramm, bei Getränken in Millilitern. Rechne Stück, Scheiben, Löffel, Tassen, Gläser, Packungsanteile und Portionen in typische deutsche Mengen um; auf den Bildern schätze die sichtbare Portion, der Tellerdurchmesser gibt den Maßstab.
    - einheit: "ml" für Getränke, sonst "g".
    - von: Nummer des bisherigen Eintrags, den dieser fortführt (auch wenn sich die Menge ändert, z. B. „die halbe Packung“); -1 für einen neuen Eintrag.

    Übernimm bisherige Einträge, die der Satz nicht ändert, unverändert. Lass Einträge weg, die der Satz streicht. Wenn nichts Essbares erkennbar ist, gib die bisherige Liste zurück.
    Nur Lebensmittel und Getränke: keine Nährwerte, keine Ratschläge, keine Insulin- oder Dosisangaben.
    """

    static func prompt(text: String, bisher: [MealItem], plateCm: Double?, images: Int) -> String {
        let list = bisher.enumerated().map { "\($0): \($1.name)\($1.src == "barcode" ? " (Barcode, ganze Packung)" : ""), \(Int($1.menge)) \($1.einheit)" }.joined(separator: "\n")
        var p = "Bisherige Einträge:\n\(list.isEmpty ? "(keine)" : list)\n\n"
        p += text.isEmpty ? "Nichts gesagt." : "Gesagt: „\(text)“"
        if let plateCm { p += "\nTeller Ø \(Int(plateCm.rounded())) cm (gemessen)." }
        if images > 0 { p += "\n\(images) Bilder derselben Mahlzeit aus verschiedenen Winkeln." }
        return p
    }

    static func entries(text: String, bisher: [MealItem], images: [Data], plateCm: Double?) async throws -> [Parsed] {
        let key = ApiKey.load()
        if let key, !images.isEmpty { return try await cloud(prompt(text: text, bisher: bisher, plateCm: plateCm, images: images.count), images: images, key: key) }
        if onDevice, !text.isEmpty { return try await local(prompt(text: text, bisher: bisher, plateCm: plateCm, images: 0)) }
        if let key { return try await cloud(prompt(text: text, bisher: bisher, plateCm: plateCm, images: 0), images: [], key: key) }
        throw Failure(errorDescription: "Zuordnen braucht Apple Intelligence oder einen eigenen Schlüssel (Einstellungen › Mahlzeit).")
    }

    static func local(_ prompt: String) async throws -> [Parsed] {
        let session = LanguageModelSession(instructions: system)
        let r = try await session.respond(to: prompt, generating: GenEntries.self)
        return clean(r.content.eintraege.map { Parsed(name: $0.name, suche: $0.suche, menge: $0.menge, einheit: $0.einheit, von: $0.von) })
    }

    private static let schema: [String: Any] = [
        "type": "object", "additionalProperties": false, "required": ["eintraege"],
        "properties": ["eintraege": ["type": "array", "items": [
            "type": "object", "additionalProperties": false, "required": ["name", "suche", "menge", "einheit", "von"],
            "properties": ["name": ["type": "string"], "suche": ["type": "string"], "menge": ["type": "number"], "einheit": ["type": "string", "enum": ["g", "ml"]], "von": ["type": "integer"]],
        ]]],
    ]

    static func cloud(_ prompt: String, images: [Data], key: String) async throws -> [Parsed] {
        var content: [[String: Any]] = images.prefix(8).map { ["type": "image", "source": ["type": "base64", "media_type": "image/jpeg", "data": $0.base64EncodedString()]] }
        content.append(["type": "text", "text": prompt])
        let body: [String: Any] = ["model": model, "max_tokens": 4000, "system": system, "messages": [["role": "user", "content": content]],
                                   "output_config": ["format": ["type": "json_schema", "schema": schema]]]
        var r = URLRequest(url: URL(string: "https://api.anthropic.com/v1/messages")!, timeoutInterval: 60)
        r.httpMethod = "POST"
        r.setValue(key, forHTTPHeaderField: "x-api-key")
        r.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        r.setValue("application/json", forHTTPHeaderField: "content-type")
        r.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (d, resp) = try await URLSession.shared.data(for: r)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard code == 200 else {
            throw Failure(errorDescription: code == 401 ? "Schlüssel ungültig" : code == 429 || code == 529 ? "KI gerade ausgelastet, später nochmal" : "KI: Fehler \(code)")
        }
        struct Reply: Decodable { struct Block: Decodable { let type: String, text: String? }; let content: [Block], stop_reason: String? }
        struct Out: Decodable { let eintraege: [Parsed] }
        let reply = try JSONDecoder().decode(Reply.self, from: d)
        guard reply.stop_reason != "refusal", let text = reply.content.first(where: { $0.type == "text" })?.text,
              let out = try? JSONDecoder().decode(Out.self, from: Data(text.utf8)) else { throw Failure(errorDescription: "Antwort der KI unlesbar") }
        return clean(out.eintraege)
    }

    // Wie saeubere() in Daedalos: nur sinnvolle Mengen, kurze Namen.
    static func clean(_ l: [Parsed]) -> [Parsed] {
        l.filter { !$0.name.trimmingCharacters(in: .whitespaces).isEmpty && $0.menge > 0 && $0.menge <= 5000 }.prefix(20).map {
            Parsed(name: String($0.name.prefix(80)), suche: String(($0.suche.isEmpty ? $0.name : $0.suche).prefix(80)), menge: $0.menge.rounded(), einheit: $0.einheit == "ml" ? "ml" : "g", von: $0.von)
        }
    }
}
