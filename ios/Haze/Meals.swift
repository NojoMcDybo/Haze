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
    // Nur ein Teil der Suchwörter passte (shared/food/foods.mjs): Haze sucht dann zuerst online.
    var loose: Bool?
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
    // Barcode der Packung (Runde 10): eigene Werte dazu findet der nächste Scan.
    var ean: String? = nil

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

// Ein Schritt der Auswertung, sichtbar im Ergebnis (Runde 8): was Haze gerade tut und was dabei herauskam.
struct MealStep: Identifiable, Hashable {
    enum State: Hashable { case running, done, failed }
    let id = UUID()
    var title: String
    var detail: String?
    var state = State.running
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
    // Runde 10: Zurück aus dem Verlauf öffnet die gespeicherte Mahlzeit wieder im Ergebnis; „Eintragen“ ersetzt sie dann.
    private(set) var editing: String?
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
    // Protokoll der letzten Auswertung.
    private(set) var steps: [MealStep] = []
    // Runde 10: eigene Produkte (von Hand eingetragen oder vom Etikett gelesen), Werte je 100 g. Werden vor dem BLS gefunden.
    private(set) var own: [Food] = Meals.readOwn()
    private(set) var factor: CarbFactor?
    @ObservationIgnored weak var model: Model?
    @ObservationIgnored private var hearing: Task<Void, Never>?
    @ObservationIgnored private var heardAt = Date.distantPast
    @ObservationIgnored private var heardText = ""
    @ObservationIgnored private var latest = ""
    @ObservationIgnored private var barcodes: [String: Food] = [:]

    private var engine: Engine? { model?.engine }
    // Runde 11: Lebensmittel rechnen auf einer eigenen Engine (eigene Warteschlange). Vorher warteten Suche und Nährwerte hinter der
    // großen Auswertung der Glukosewerte (ohne JIT teils Minuten), und die Mahlzeit blieb nach „Gehört“ stehen.
    @ObservationIgnored private let kitchen = Engine()

    // MARK: Liste und Verlauf

    func refresh() async {
        guard let engine else { return }
        list = (try? await engine.meals(Self.payload(logged))) ?? []
        factor = try? await engine.factor(Self.payload(logged))
        // Verlauf auf „Jetzt“ (48 h) mit denselben Einträgen, damit eine neue Mahlzeit gleich dort erscheint.
        await loadTimeline()
    }

    // Themen hängen nicht an den Daten: einmal genügt.
    func loadTopics() async {
        guard model?.topics.isEmpty == true, let t = try? await engine?.topics() else { return }
        model?.topics = t
    }

    // Runde 8: gleich nach dem Laden der Werte (vorher erst nach Prognose und Auswertungen, Schlaf erschien spät).
    func loadTimeline() async {
        guard let engine else { return }
        if let t = try? await engine.timeline(Self.payload(logged)) { model?.timeline = t }
        // Situationen gleich mit dem Verlauf (etwa 15 ms), nicht erst nach Mahlzeiten und Faktor.
        await loadTopics()
        if let l = try? await engine.learn(Self.payload(logged)) { model?.moments = l }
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
        listening = false; said = ""; fallback = []; heardText = ""; latest = ""; heardAt = .distantPast; steps = []
        editing = nil
    }

    /// Gespeicherte Mahlzeit zurück ins Ergebnis (Zurück im Verlauf).
    func reopen(_ id: String) {
        guard let l = loggedMeal(id) else { return }
        begin()
        editing = id
        draft = l.items; total = l.total; name = l.name; time = l.time; plateCm = l.plateCm
    }

    /// Zurück im Ergebnis: neue Aufnahme, die das Bisherige behält (und bei einer gespeicherten Mahlzeit diese ersetzt).
    func again() -> (items: [MealItem], editing: String?, name: String) {
        let out = (draft, editing, name)
        begin()
        return out
    }

    func resume(editing id: String?, name n: String) { editing = id; if name.isEmpty { name = n } }

    @discardableResult private func log(_ title: String, _ detail: String? = nil, _ state: MealStep.State = .running) -> UUID {
        let s = MealStep(title: title, detail: detail, state: state)
        steps.append(s)
        return s.id
    }

    private func mark(_ id: UUID, _ state: MealStep.State, _ detail: String? = nil) {
        guard let i = steps.firstIndex(where: { $0.id == id }) else { return }
        steps[i].state = state
        if let detail { steps[i].detail = detail }
    }

    func resolve() async {
        for i in draft.indices where draft[i].food == nil || draft[i].food?.loose == true {
            if let f = ownMatch(draft[i].suche) ?? ownMatch(draft[i].name) { draft[i].food = f }
        }
        let items = draft, kitchen = kitchen
        if let r = try? await Self.deadline(10, "Nährwerte", { try await kitchen.nutrients(items) }) {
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

    func search(_ q: String) async -> [Food] { (try? await kitchen.foods(q)) ?? [] }

    // MARK: Barcode (Open Food Facts, ODbL); 15 Abfragen je Minute erlaubt, daher je Code nur einmal je Start.

    func barcode(_ code: String) async -> Food? {
        if let f = own.first(where: { $0.code == "eigen:\(code)" }) { return f }
        if let f = barcodes[code] { return f }
        let engine = kitchen
        guard code.allSatisfy(\.isNumber), [8, 12, 13, 14].contains(code.count),
              let url = URL(string: "https://world.openfoodfacts.org/api/v2/product/\(code).json?fields=code,product_name,product_name_de,brands,quantity,product_quantity,product_quantity_unit,nutriments")
        else { return nil }
        // Runde 8: ein zweiter Versuch bei Netzfehlern; hat das Produkt keine Nährwerte, Werte aus dem BLS über seinen Namen.
        var got = await Self.fetch(url)
        if got == nil {
            try? await Task.sleep(for: .milliseconds(600))
            got = await Self.fetch(url)
        }
        guard let json = got else { return nil }
        if let food = try? await engine.offFood(code: code, json: json) {
            barcodes[code] = food
            return food
        }
        let p = (json as? [String: Any])?["product"] as? [String: Any]
        let name = ((p?["product_name_de"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? p?["product_name"] as? String ?? "").trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty, let bls = await search(name).first else { return nil }
        let food = Food(code: bls.code, name: "\(name) (Werte: \(bls.name))", kcal: bls.kcal, ew: bls.ew, f: bls.f, kh: bls.kh, bst: bls.bst, zu: bls.zu,
                        salz: bls.salz, alk: bls.alk, unit: bls.unit, pack: nil, loose: true)
        barcodes[code] = food
        return food
    }

    private static func fetch(_ url: URL) async -> Any? {
        var r = URLRequest(url: url, timeoutInterval: 8)
        r.setValue("Haze/0.5 (iOS)", forHTTPHeaderField: "User-Agent")
        guard let (d, resp) = try? await URLSession.shared.data(for: r) else { return nil }
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        // 404 = unbekannt: das ist eine Antwort, kein Fehler (kein zweiter Versuch).
        if code == 404 { return ["status": 0] }
        return code == 200 ? try? JSONSerialization.jsonObject(with: d) : nil
    }

    /// Runde 8: Was im BLS fehlt oder nur teilweise passt (Markenprodukte, Proteinriegel, Energy Drinks …), sucht Haze in
    /// Open Food Facts (deutsche Produkte, meistgescannte zuerst). Online geht nur das Suchwort, nichts sonst.
    func offSearch(_ q: String) async -> Food? {
        let engine = kitchen
        guard var c = URLComponents(string: "https://world.openfoodfacts.org/cgi/search.pl") else { return nil }
        c.queryItems = [
            .init(name: "search_terms", value: q), .init(name: "search_simple", value: "1"), .init(name: "action", value: "process"),
            .init(name: "json", value: "1"), .init(name: "page_size", value: "8"), .init(name: "sort_by", value: "unique_scans_n"),
            .init(name: "tagtype_0", value: "countries"), .init(name: "tag_contains_0", value: "contains"), .init(name: "tag_0", value: "germany"),
            .init(name: "fields", value: "code,product_name,product_name_de,brands,quantity,product_quantity,product_quantity_unit,nutriments"),
        ]
        guard let url = c.url, let json = await Self.fetch(url) as? [String: Any], let products = json["products"] as? [[String: Any]] else { return nil }
        for p in products {
            guard let code = p["code"] as? String else { continue }
            if let f = try? await engine.offFood(code: code, json: ["status": 1, "product": p]), f.kh != nil { return f }
        }
        return nil
    }

    // Für die Zeilen, die im BLS fehlen oder nur ersatzweise passen; höchstens vier Anfragen (Open Food Facts erlaubt 10 je Minute).
    private func online() async -> [String] {
        var out: [String] = []
        let ids = draft.filter { $0.src != "barcode" && ($0.food == nil || $0.food?.loose == true) }.prefix(4).map(\.id)
        for id in ids {
            guard let i = draft.firstIndex(where: { $0.id == id }) else { continue }
            let item = draft[i], q = item.suche.isEmpty ? item.name : item.suche
            if let f = await offSearch(q), let j = draft.firstIndex(where: { $0.id == id }) {
                draft[j].food = f
                out.append("\(item.name) → \(f.name) (Open Food Facts)")
            } else {
                out.append(item.food.map { "\(item.name) → \($0.name) (BLS, ähnlich)" } ?? "\(item.name) → auch online nicht gefunden")
            }
        }
        return out
    }

    // Antwortet ein Schritt nicht, bricht Haze ihn nach `seconds` ab, statt stehen zu bleiben (Runde 8).
    static func deadline<T>(_ seconds: Double, _ what: String, _ op: @escaping () async throws -> T) async throws -> T {
        let first = Flag()
        return try await withCheckedThrowingContinuation { (c: CheckedContinuation<T, Error>) in
            Task {
                do { let v = try await op(); if first.claim() { c.resume(returning: v) } } catch { if first.claim() { c.resume(throwing: error) } }
            }
            Task {
                try? await Task.sleep(for: .seconds(seconds))
                if first.claim() { c.resume(throwing: Assistant.Failure(errorDescription: "\(what) hat nach \(Int(seconds)) s nicht geantwortet")) }
            }
        }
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
                let rows = (try? await kitchen.nutrients(items))?.0 ?? items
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
        steps = []
        assigning = true
        log("Letzte Wörter abwarten")
    }

    /// Nach der Aufnahme: Gesagtes (mit Zeitpunkten), Bilder (nur mit eigenem Schlüssel) und Barcode-Zeilen → Bestandteile → Nährwerte.
    /// Runde 8: Jeder Schritt steht im Protokoll. Ohne Bilder ordnet das Modell auf dem Gerät Satz für Satz zu (bei einem langen
    /// Diktat am Stück ließ es Bestandteile weg); mit Bildern bekommt Claude zu jedem Bild den Zeitpunkt und das dabei Gesagte.
    func assign(said parts: [Said], shots: [Capture.Shot], found scanned: [MealItem], kept: [MealItem] = [], missed: [String] = [],
                label: NutritionLabel? = nil, labelCode: String? = nil, speech: String = "") async {
        let found = kept + scanned
        hearing?.cancel(); hearing = nil; listening = false
        let said = parts.map(\.text).joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        self.said = said
        if let i = steps.firstIndex(where: { $0.title == "Letzte Wörter abwarten" }) { steps.remove(at: i) }
        if !said.isEmpty { log("Gehört", "„\(said)“" + (speech.isEmpty ? "" : "\n\(speech) · \(parts.count) \(parts.count == 1 ? "Abschnitt" : "Abschnitte")"), .done) }
        if !kept.isEmpty { log("Bisher", kept.map(\.name).joined(separator: ", "), .done) }
        if !scanned.isEmpty { log("Barcode", scanned.map(\.name).joined(separator: ", "), .done) }
        for code in missed { log("Barcode \(code)", "nicht in Open Food Facts (oder keine Verbindung); unten von Hand ergänzen", .failed) }
        guard !said.isEmpty || !shots.isEmpty || label != nil else {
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
        let key = ApiKey.load()
        do {
            if let key, !shots.isEmpty {
                let picked = Assistant.pick(shots, said: parts)
                let spoken = picked.filter(\.spoken).count
                log("Bilder ausgewählt", "\(picked.count) von \(shots.count)" + (spoken > 0 ? ", davon \(spoken) beim Sprechen aufgenommen" : ""), .done)
                let id = log("Claude sieht Bilder und Gesagtes", "Bilder mit Zeitpunkt, dazu was du dabei gesagt hast")
                let prompt = Assistant.prompt(said: parts, bisher: found, plateCm: plateCm, shots: picked), jpgs = picked.map(\.jpg)
                let parsed = try await Self.deadline(75, "Claude") { try await Assistant.cloud(prompt, images: jpgs, key: key) }
                mark(id, .done, Self.listed(parsed))
                draft = rows(parsed, found: found, said: said, video: true)
            } else if Assistant.onDevice, !said.isEmpty {
                var list = found
                for chunk in Assistant.chunks(parts) {
                    let id = log("„\(chunk)“", "Apple Intelligence ordnet zu …")
                    do {
                        let prompt = Assistant.prompt(text: chunk, bisher: list, plateCm: plateCm, images: 0)
                        let parsed = try await Self.deadline(20, "Apple Intelligence") { try await Assistant.local(prompt) }
                        let next = Self.merge(rows(parsed, found: list, said: chunk, video: false), keeping: list, chunk: chunk)
                        let added = next.filter { n in !list.contains { $0.id == n.id } }
                        mark(id, .done, added.isEmpty ? "nichts Neues" : added.map { "\($0.name) \(Int($0.menge)) \($0.einheit)" }.joined(separator: ", "))
                        list = next
                        draft = list
                    } catch {
                        mark(id, .failed, error.localizedDescription)
                    }
                }
                if list.isEmpty && !draft.isEmpty { list = draft }
                draft = list
            } else if let key {
                let id = log("Claude ordnet das Gesagte zu")
                let prompt = Assistant.prompt(said: parts, bisher: found, plateCm: plateCm, shots: [])
                let parsed = try await Self.deadline(75, "Claude") { try await Assistant.cloud(prompt, images: [], key: key) }
                mark(id, .done, Self.listed(parsed))
                draft = rows(parsed, found: found, said: said, video: false)
            } else if found.isEmpty && label == nil {
                throw Assistant.Failure(errorDescription: "Zuordnen braucht Apple Intelligence oder einen eigenen Schlüssel (Einstellungen › Mahlzeit).")
            } else {
                draft = found
            }
            if let label { apply(label, code: labelCode) }
            name = ""
            let id = log("Nährwerte aus dem BLS", "\(draft.count) Bestandteile")
            await resolve()
            mark(id, .done, draft.map { i in i.food.map { "\(i.name) → \($0.name)" + ($0.loose == true ? " (ähnlich)" : "") } ?? "\(i.name) → nicht gefunden" }.joined(separator: "\n"))
            if draft.contains(where: { $0.src != "barcode" && ($0.food == nil || $0.food?.loose == true) }) {
                let o = log("Online gesucht (Open Food Facts)", "nur das Suchwort geht hinaus")
                let found = await online()
                await resolve()
                mark(o, .done, found.joined(separator: "\n"))
            }
            await rescue()
            if draft.isEmpty { await nothing(said) }
            if !shots.isEmpty && key == nil { note = "Bilder ausgewertet nur mit eigenem Schlüssel (Einstellungen › Mahlzeit)." }
        } catch {
            if let i = steps.lastIndex(where: { $0.state == .running }) { steps[i].state = .failed; steps[i].detail = error.localizedDescription }
            note = error.localizedDescription
            if draft.isEmpty { fallback = await words(said) }
        }
    }

    // Etikett: gehört zur Zeile mit demselben Barcode, sonst zur ersten ohne (sichere) Werte, sonst als eigene Zeile.
    // Wird als eigenes Produkt gemerkt (mit Barcode, wenn einer im Bild war).
    private func apply(_ l: NutritionLabel, code: String?) {
        var i = draft.firstIndex { code != nil && $0.ean == code }
            ?? draft.firstIndex { $0.food == nil || $0.food?.loose == true }
        if i == nil {
            draft.append(MealItem(name: code.map { "Produkt \($0)" } ?? "Produkt vom Etikett", suche: "", menge: 100, einheit: l.ml ? "ml" : "g", src: "barcode", ean: code))
            i = draft.count - 1
        }
        guard let i else { return }
        let food = l.food(code: "eigen:\(code ?? draft[i].ean ?? UUID().uuidString)", name: draft[i].name)
        draft[i].food = food
        remember(food)
        log("Etikett gelesen", "\(l.summary)" + (l.checked ? " · Brennwert passt" : " · zweimal gleich gelesen") + "\nfür „\(draft[i].name)“", .done)
    }

    // Was jetzt noch fehlt: Apple schlägt andere Suchbegriffe für den BLS vor; bleibt es leer, schätzt Claude Werte je 100 g
    // (nur mit eigenem Schlüssel, als „geschätzt“ markiert, Spanne wie geschätzt).
    private func rescue() async {
        var missing = draft.filter { $0.food == nil }
        if !missing.isEmpty, Assistant.onDevice {
            let id = log("Apple sucht andere Begriffe")
            var out: [String] = []
            for item in missing.prefix(4) {
                let terms = (try? await Self.deadline(12, "Apple Intelligence") { try await Assistant.terms(item.name) }) ?? []
                var hit: (String, Food)?
                for t in terms where hit == nil { if let f = await search(t).first { hit = (t, f) } }
                if let (t, f) = hit, let k = draft.firstIndex(where: { $0.id == item.id }) {
                    var f = f
                    f.loose = true
                    draft[k].food = f
                    out.append("\(item.name) → „\(t)“ → \(f.name)")
                } else {
                    out.append("\(item.name) → nichts (\(terms.joined(separator: ", ")))")
                }
            }
            mark(id, .done, out.joined(separator: "\n"))
            await resolve()
        }
        missing = draft.filter { $0.food == nil }
        guard !missing.isEmpty, let key = ApiKey.load() else { return }
        let id = log("Claude schätzt Nährwerte", "typische Werte je 100 g, als geschätzt markiert")
        do {
            let names = missing.map(\.name)
            let est = try await Self.deadline(60, "Claude") { try await Assistant.estimate(names, key: key) }
            var out: [String] = []
            for item in missing {
                guard let e = est.first(where: { Self.key($0.name) == Self.key(item.name) }) ?? est.first(where: { Self.key(item.name).contains(Self.key($0.name)) }),
                      let k = draft.firstIndex(where: { $0.id == item.id }) else { continue }
                draft[k].food = Food(code: "ki:\(UUID().uuidString)", name: "\(item.name) (geschätzt)", kcal: e.kcal, ew: e.ew, f: e.f, kh: e.kh, bst: nil, zu: nil,
                                     salz: nil, alk: nil, unit: item.einheit, pack: nil, loose: true)
                draft[k].src = "geschaetzt"
                out.append("\(item.name): \(e.kh.whole) g KH · \(e.f.whole) g Fett · \(e.ew.whole) g Eiweiß je 100 \(item.einheit)")
            }
            mark(id, .done, out.isEmpty ? "keine Schätzung" : out.joined(separator: "\n"))
            await resolve()
        } catch {
            mark(id, .failed, error.localizedDescription)
        }
    }

    private func rows(_ parsed: [Parsed], found: [MealItem], said: String, video: Bool) -> [MealItem] {
        let lower = said.lowercased()
        return parsed.map { p -> MealItem in
            if p.von >= 0, p.von < found.count {
                var i = found[p.von]
                if i.menge != p.menge { i.menge = p.menge; i.src = i.src == "barcode" ? "barcode" : "gesagt" }
                return i
            }
            // shortcut: „gesagt“, wenn der Name im Gesagten vorkommt, sonst aus dem Bild; das Modell sagt nicht, woher die Menge kommt.
            let spoken = lower.contains(p.name.lowercased()) || lower.contains(p.suche.lowercased())
            return MealItem(name: p.name, suche: p.suche, menge: p.menge, einheit: p.einheit == "ml" ? "ml" : "g", src: spoken ? "gesagt" : video ? "video" : "geschaetzt")
        }
    }

    // Satzweise: Was das Modell von der bisherigen Liste weglässt, bleibt, außer der Satz streicht ausdrücklich etwas.
    static func merge(_ next: [MealItem], keeping old: [MealItem], chunk: String) -> [MealItem] {
        let c = chunk.lowercased()
        let strikes = ["doch nicht", "streich", "lösch", "weg damit", "ohne ", "kein ", "keine ", "nicht "].contains { c.contains($0) }
        if strikes { return next }
        let names = Set(next.map { $0.name.lowercased() })
        let missing = old.filter { o in !next.contains { $0.id == o.id } && !names.contains(o.name.lowercased()) }
        return missing + next
    }

    private static func listed(_ p: [Parsed]) -> String {
        p.isEmpty ? "nichts erkannt" : p.map { "\($0.name) \(Int($0.menge)) \($0.einheit)" }.joined(separator: ", ")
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

    // MARK: Eigene Produkte und Werte von Hand (Runde 10)

    private static func key(_ s: String) -> String {
        s.lowercased().folding(options: .diacriticInsensitive, locale: Locale(identifier: "de_DE")).split { !$0.isLetter && !$0.isNumber }.joined(separator: " ")
    }

    func ownMatch(_ q: String) -> Food? {
        let k = Self.key(q)
        guard k.count >= 3 else { return nil }
        return own.first { Self.key($0.name) == k } ?? own.first { let n = Self.key($0.name); return n.count >= 4 && (k.contains(n) || n.contains(k)) }
    }

    /// Merkt sich ein Produkt (gleicher Code oder gleicher Name wird ersetzt).
    func remember(_ f: Food) {
        own.removeAll { $0.code == f.code || Self.key($0.name) == Self.key(f.name) }
        own.append(f)
        Self.writeOwn(own)
    }

    /// Zeile im Ergebnis mit neuen Werten oder neuer Menge.
    func setItem(_ item: MealItem, remember keep: Bool) {
        if let k = draft.firstIndex(where: { $0.id == item.id }) { draft[k] = item }
        if keep, let f = item.food { remember(f) }
        Task { await resolve() }
    }

    /// Bestandteil einer schon eingetragenen Mahlzeit ändern: Summen neu, Health neu geschrieben.
    func update(meal id: String, item: MealItem, remember keep: Bool) async {
        let engine = kitchen
        guard let k = logged.firstIndex(where: { $0.id == id }) else { return }
        var m = logged[k]
        if let j = m.items.firstIndex(where: { $0.id == item.id }) { m.items[j] = item }
        if keep, let f = item.food { remember(f) }
        if let (rows, total) = try? await engine.nutrients(m.items) { m.items = rows; m.total = total }
        if m.inHealth {
            try? await MealHealth.delete(id)
            m.inHealth = (try? await MealHealth.write(m)) ?? false
        }
        logged[k] = m
        Self.write(logged)
        await refresh()
    }

    private static var ownFile: URL { URL.applicationSupportDirectory.appending(path: "own-foods.json") }

    private static func readOwn() -> [Food] {
        (try? Data(contentsOf: ownFile)).flatMap { try? JSONDecoder().decode([Food].self, from: $0) } ?? []
    }

    private static func writeOwn(_ l: [Food]) {
        guard let d = try? JSONEncoder().encode(l) else { return }
        try? FileManager.default.createDirectory(at: URL.applicationSupportDirectory, withIntermediateDirectories: true)
        var url = ownFile
        try? d.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        var v = URLResourceValues()
        v.isExcludedFromBackup = true
        try? url.setResourceValues(v)
    }

    // MARK: Speichern

    @discardableResult func save() async -> String {
        await resolve()
        let id = editing ?? UUID().uuidString
        if let old = loggedMeal(id) {
            if old.inHealth { try? await MealHealth.delete(id) }
            logged.removeAll { $0.id == id }
        }
        editing = nil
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
        // Im Entwicklermodus eingetragene Mahlzeiten sind Proben und gehören nicht ins echte Health.
        guard Health.available, !UserDefaults.standard.bool(forKey: "simulate") else { return false }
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
struct GenTerms {
    @Guide(description: "zwei bis drei kurze Suchbegriffe in Grundform, ohne Marke")
    var begriffe: [String]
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

    static var onDevice: Bool { if Walk.on { true } else if case .available = SystemLanguageModel.default.availability { true } else { false } }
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

    // Gesagtes mit Zeitpunkten und Bilder mit Zeitpunkten: was jemand sagt, zeigt er meist im selben Moment.
    static func prompt(said: [Said], bisher: [MealItem], plateCm: Double?, shots: [Capture.Shot]) -> String {
        var p = prompt(text: said.map(\.text).joined(separator: " "), bisher: bisher, plateCm: plateCm, images: 0)
        let sec = { (t: Double) in t.formatted(.number.precision(.fractionLength(1))) }
        if said.count > 1 || !shots.isEmpty {
            p += "\n\nGesagt mit Zeit (Sekunden ab Start):\n" + said.map { "[\(sec($0.start))–\(sec($0.end)) s] „\($0.text)“" }.joined(separator: "\n")
        }
        if !shots.isEmpty {
            p += "\n\n\(shots.count) Bilder derselben Mahlzeit, in dieser Reihenfolge aufgenommen bei: " + shots.enumerated().map { "Bild \($0.offset + 1) \(sec($0.element.t)) s" }.joined(separator: ", ")
            p += ".\nWas zu einer Zeit gesagt wird, ist meist auf dem Bild zur selben Zeit zu sehen: nutze das, um Gesagtes und Gezeigtes zusammenzubringen. Zähle nichts doppelt, was gesagt und gezeigt wird."
        }
        return p
    }

    // Höchstens 8 Bilder: zuerst die beim Sprechen aufgenommenen, die einem Abschnitt am nächsten liegen, dann gleichmäßig verteilt.
    static func pick(_ shots: [Capture.Shot], said: [Said], limit: Int = 8) -> [Capture.Shot] {
        guard shots.count > limit else { return shots }
        var keep = Set<Int>()
        for s in said {
            let mid = (s.start + s.end) / 2
            if let i = shots.indices.min(by: { abs(shots[$0].t - mid) < abs(shots[$1].t - mid) }), keep.count < limit / 2 { keep.insert(i) }
        }
        let rest = shots.indices.filter { !keep.contains($0) }
        let need = limit - keep.count
        if need > 0, !rest.isEmpty {
            for k in 0..<need { keep.insert(rest[min(rest.count - 1, k * rest.count / need)]) }
        }
        return keep.sorted().map { shots[$0] }
    }

    // Diktat in Sätze für das Modell auf dem Gerät: Abschnitte der Erkennung, lange davon an Satzenden getrennt; sehr kurze
    // Stücke hängen am nächsten.
    static func chunks(_ said: [Said]) -> [String] {
        var out: [String] = []
        var carry = ""
        for s in said {
            for part in s.text.split(whereSeparator: { ".!?;".contains($0) }) {
                let t = (carry + " " + part).trimmingCharacters(in: .whitespaces)
                if t.split(separator: " ").count < 2 { carry = t } else { out.append(t); carry = "" }
            }
        }
        if !carry.isEmpty { if out.isEmpty { out.append(carry) } else { out[out.count - 1] += " " + carry } }
        return out
    }

    // Runde 10: andere Suchbegriffe für den BLS (Apple auf dem Gerät; nennt keine Nährwerte, die würde das kleine Modell erfinden).
    static func terms(_ name: String) async throws -> [String] {
        if Walk.on { return [] }
        let session = LanguageModelSession(instructions: """
        Du hilfst, ein Lebensmittel im Bundeslebensmittelschlüssel zu finden. Gib zwei bis drei kurze deutsche Suchbegriffe zurück: \
        Grundform, ohne Marke, Oberbegriffe oder ein ähnliches Grundlebensmittel. Beispiele: „Kombucha“ → „Teegetränk“, „Limonade“; \
        „Proteinriegel“ → „Müsliriegel“, „Schokoriegel“.
        """)
        let r = try await session.respond(to: name, generating: GenTerms.self)
        return r.content.begriffe.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.prefix(3).map { $0 }
    }

    struct Estimate: Decodable { let name: String, kh: Double, f: Double, ew: Double, kcal: Double }

    // Runde 10: letzter Ausweg, nur mit eigenem Schlüssel: typische Werte je 100 g. Hinaus gehen nur die Namen.
    static func estimate(_ names: [String], key: String) async throws -> [Estimate] {
        let schema: [String: Any] = [
            "type": "object", "additionalProperties": false, "required": ["werte"],
            "properties": ["werte": ["type": "array", "items": [
                "type": "object", "additionalProperties": false, "required": ["name", "kh", "f", "ew", "kcal"],
                "properties": ["name": ["type": "string"], "kh": ["type": "number"], "f": ["type": "number"], "ew": ["type": "number"], "kcal": ["type": "number"]],
            ]]],
        ]
        let system = "Du schätzt typische Nährwerte je 100 g (Getränke je 100 ml) für Lebensmittel, wie sie in deutschen Supermärkten verkauft werden. Gib für jeden Namen genau einen Eintrag mit demselben Namen zurück. Nur Zahlen: keine Ratschläge, keine Insulin- oder Dosisangaben."
        let body: [String: Any] = ["model": model, "max_tokens": 1500, "system": system,
                                   "messages": [["role": "user", "content": names.map { "- \($0)" }.joined(separator: "\n")]],
                                   "output_config": ["format": ["type": "json_schema", "schema": schema]]]
        struct Out: Decodable { let werte: [Estimate] }
        let text = try await post(body, key: key)
        guard let out = try? JSONDecoder().decode(Out.self, from: Data(text.utf8)) else { throw Failure(errorDescription: "Antwort der KI unlesbar") }
        return out.werte.filter { [$0.kh, $0.f, $0.ew].allSatisfy { (0...100).contains($0) } && $0.kh + $0.f + $0.ew <= 101 }
    }

    private static func post(_ body: [String: Any], key: String) async throws -> String {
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
        let reply = try JSONDecoder().decode(Reply.self, from: d)
        guard reply.stop_reason != "refusal", let text = reply.content.first(where: { $0.type == "text" })?.text else { throw Failure(errorDescription: "Antwort der KI unlesbar") }
        return text
    }

    static func local(_ prompt: String) async throws -> [Parsed] {
        if Walk.on { return try await Walk.parse(prompt) }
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
