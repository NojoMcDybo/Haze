import Foundation

// Läuft im CI vor dem Archiv: swiftc Haze/DexcomG7Message.swift Checks/main.swift. Beispiel aus G7SensorKit (G7GlucoseMessage.swift).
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
