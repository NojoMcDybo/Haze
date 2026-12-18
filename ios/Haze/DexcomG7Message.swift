import Foundation

// Wert-Meldung des Dexcom G7 (Opcode 0x4E auf der Control-Characteristic), Aufbau nach G7SensorKit von LoopKit
// (MIT, Copyright 2022 LoopKit Authors, G7GlucoseMessage.swift). Ohne Fremdcode, nur Foundation, damit ios/Checks sie prüfen kann.
//   0  1  2 3 4 5  6 7  8 9  1011 1213 14 15 1617 18
//   4e 00 TTTTTTTT SQSQ .. .. AGAG BGBG SS TR PRPR C
struct DexcomG7Message: Equatable {
    let messageTime: UInt32     // Sekunden seit Sensorstart, zur Zeit der Meldung
    let sequence: UInt16
    let age: UInt16             // Sekunden von der Messung bis zur Meldung
    let glucose: UInt16?        // mg/dl, nil wenn kein Wert
    let state: UInt8            // 6 = ok (AlgorithmState in G7SensorKit)
    let trend: Double?          // mg/dl je Minute
    let displayOnly: Bool

    // Nur Werte mit Zustand „ok“ zählen (G7SensorKit: hasReliableGlucose).
    var reliable: Bool { state == 6 && glucose != nil }

    init?(_ d: Data) {
        let b = [UInt8](d)
        guard b.count >= 19, b[0] == 0x4e, b[1] == 0 else { return nil }
        func u16(_ i: Int) -> UInt16 { UInt16(b[i]) | UInt16(b[i + 1]) << 8 }
        messageTime = UInt32(b[2]) | UInt32(b[3]) << 8 | UInt32(b[4]) << 16 | UInt32(b[5]) << 24
        sequence = u16(6)
        age = u16(10)
        let g = u16(12)
        glucose = g == 0xffff ? nil : g & 0xfff
        displayOnly = g != 0xffff && b[18] & 0x10 != 0
        state = b[14]
        trend = b[15] == 0x7f ? nil : Double(Int8(bitPattern: b[15])) / 10
    }
}
