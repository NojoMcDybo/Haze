import Foundation

// Güte der Verbindung aus der Signalstärke (dBm). Die Stufen sind Faustwerte für Bluetooth, nicht von Tandem.
enum PumpSignal: Int {
    case weak = 1, fair, good

    // Mittlerer der letzten fünf Werte, damit ein einzelner Ausreißer nichts umwirft. 127 heißt bei Bluetooth „nicht messbar“.
    static func median(_ samples: [Int]) -> Int? {
        let s = samples.filter { $0 < 0 }.suffix(5).sorted()
        return s.isEmpty ? nil : s[s.count / 2]
    }

    init?(_ samples: [Int]) {
        guard let m = Self.median(samples) else { return nil }
        self = m >= -70 ? .good : m >= -85 ? .fair : .weak
    }

    var label: String { switch self { case .good: "gut"; case .fair: "mittel"; case .weak: "schwach" } }
}

// Ausfälle der letzten 24 h, soweit Haze sie gesehen hat. Der letzte kann noch offen sein.
struct PumpLog: Codable, Equatable {
    struct Drop: Codable, Equatable { let start: Date; var end: Date? }
    private(set) var drops: [Drop] = []

    var open: Date? { drops.last.flatMap { $0.end == nil ? $0.start : nil } }

    mutating func lost(_ t: Date) { if open == nil { drops.append(Drop(start: t)) } }

    mutating func back(_ t: Date) {
        if open != nil { drops[drops.count - 1].end = t }
        drops.removeAll { ($0.end ?? t) < t.addingTimeInterval(-86_400) }
    }

    func recent(_ now: Date) -> [Drop] { drops.filter { ($0.end ?? now) >= now.addingTimeInterval(-86_400) } }
}
