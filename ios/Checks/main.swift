import Foundation

// Läuft im CI vor dem Archiv: swiftc Haze/DexcomG7Message.swift Haze/PumpSignal.swift Checks/main.swift. Beispiel aus G7SensorKit (G7GlucoseMessage.swift).
func hex(_ s: String) -> Data {
    var d = Data(), chars = Array(s.replacingOccurrences(of: " ", with: ""))
    while chars.count >= 2 { d.append(UInt8(String(chars.prefix(2)), radix: 16)!); chars.removeFirst(2) }
    return d
}
func check(_ ok: Bool, _ what: String) { if !ok { print("FEHLER: \(what)"); exit(1) } }

let m = DexcomG7Message(hex("4e 00 d5070000 0900 00 01 0500 6100 06 01 ffff 0e"))!
check(m.messageTime == 2005, "Zeit"); check(m.sequence == 9, "Folge"); check(m.age == 5, "Alter")
check(m.glucose == 97, "Glukose"); check(m.state == 6 && m.reliable, "Zustand"); check(m.trend == 0.1, "Trend"); check(!m.displayOnly, "nur Anzeige")
let none = DexcomG7Message(hex("4e 00 d5070000 0900 00 01 0500 ffff 02 7f ffff 0e"))!
check(none.glucose == nil && !none.reliable && none.trend == nil, "ohne Wert")
let falling = DexcomG7Message(hex("4e 00 d5070000 0900 00 01 0500 4800 06 e2 ffff 1e"))!
check(falling.glucose == 72 && falling.trend == -3.0 && falling.displayOnly, "fallend")
check(DexcomG7Message(hex("4e 00 d507")) == nil, "zu kurz"); check(DexcomG7Message(hex("05 00 d5070000 0900 00 01 0500 6100 06 01 ffff 0e")) == nil, "anderer Opcode")
print("DexcomG7Message: alle Prüfungen bestanden")

// Güte und Ausfälle der Pumpen-Verbindung
check(PumpSignal([-60, -61, -95, -62, -60]) == .good, "Ausreißer zählt nicht"); check(PumpSignal([-80]) == .fair && PumpSignal([-86]) == .weak, "Stufen")
check(PumpSignal([]) == nil && PumpSignal([127, 0]) == nil, "nicht messbar"); check(PumpSignal([-90, -90, -90, -60, -60, -60]) == .good, "nur die letzten fünf")
let t0 = Date(timeIntervalSince1970: 1_000_000)
var log = PumpLog()
log.back(t0); check(log.drops.isEmpty, "verbunden ohne Ausfall")
log.lost(t0); log.lost(t0 + 60); check(log.drops.count == 1 && log.open == t0, "ein Ausfall, Beginn bleibt")
log.back(t0 + 300); check(log.open == nil && log.recent(t0 + 400).count == 1, "beendet"); check(log.recent(t0 + 300 + 86_401).isEmpty, "nach 24 h weg")
log.lost(t0 + 90_000); check(log.recent(t0 + 200_000).count == 1, "offener Ausfall bleibt"); log.back(t0 + 200_000); check(log.drops.count == 1, "alte weg, gerade beendeter bleibt")
print("PumpSignal: alle Prüfungen bestanden")
