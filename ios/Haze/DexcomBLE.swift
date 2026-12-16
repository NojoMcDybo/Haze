import CoreBluetooth
import Foundation
import Observation

// Dexcom G7 direkt mitlesen, wie G7SensorKit von LoopKit (MIT) und Gluroo: Die Dexcom-App koppelt und authentifiziert den Sensor,
// Haze hängt sich an dieselbe Verbindung und schaltet nur die Meldungen der Control-Characteristic ein. Haze schreibt keine
// Befehle an den Sensor, fragt keine Nachträge ab und braucht die Dexcom-App installiert und gekoppelt.
// Jede Meldung (etwa alle 5 min) weckt Haze auch gesperrt; der Wert geht danach durch den Abgleich mit Share (dexcom-g7.mjs).
@MainActor @Observable
final class DexcomBLE: NSObject {
    enum State: Equatable { case off, searching, listening(String), unavailable(String) }
    private(set) var state: State = .off
    private(set) var lastReading: Date?
    // Wert mg/dl, Messzeit, Trend mg/dl je Minute
    var onReading: ((Double, Date, Double?) -> Void)?

    static let wantedKey = "g7Direct"
    static var wanted: Bool { UserDefaults.standard.bool(forKey: wantedKey) }
    private static let knownKey = "g7Peripheral"
    private static let advertisement = CBUUID(string: "FEBC")
    private static let service = CBUUID(string: "F8083532-849E-531C-C594-30F1F86A4EA5")
    private static let control = CBUUID(string: "F8083534-849E-531C-C594-30F1F86A4EA5")
    private static let authentication = CBUUID(string: "F8083535-849E-531C-C594-30F1F86A4EA5")

    @ObservationIgnored private var central: CBCentralManager?
    @ObservationIgnored private var sensor: CBPeripheral?
    @ObservationIgnored private var lastSequence: (String, UInt16)?
    // Vom System (also der Dexcom-App auf diesem iPhone) verbunden und damit gekoppelt: Control darf sofort mitgelesen werden.
    @ObservationIgnored private var trusted: Set<UUID> = []

    func start() {
        UserDefaults.standard.set(true, forKey: Self.wantedKey)
        state = .searching
        if let central { begin(central); return }
        central = CBCentralManager(delegate: self, queue: .main, options: [CBCentralManagerOptionRestoreIdentifierKey: "de.nojo.haze.g7"])
    }

    func stop() {
        UserDefaults.standard.set(false, forKey: Self.wantedKey)
        if let s = sensor { central?.cancelPeripheralConnection(s) }
        central?.stopScan()
        sensor = nil
        state = .off
    }

    // Bekannter Sensor zuerst, sonst einer, den das System (die Dexcom-App) schon verbunden hat, sonst suchen.
    private func begin(_ c: CBCentralManager) {
        guard c.state == .poweredOn else { return }
        if let s = sensor, s.state != .disconnected { return }
        if let id = UserDefaults.standard.string(forKey: Self.knownKey).flatMap { UUID(uuidString: $0) }, let p = c.retrievePeripherals(withIdentifiers: [id]).first {
            follow(p, c)
        }
        for p in c.retrieveConnectedPeripherals(withServices: [Self.advertisement, Self.service]) where Self.isG7(p.name) {
            trusted.insert(p.identifier); follow(p, c)
        }
        c.registerForConnectionEvents(options: [.serviceUUIDs: [Self.advertisement, Self.service]])
        if sensor == nil { c.scanForPeripherals(withServices: [Self.advertisement]) }
    }

    // G7 meldet sich als „DXCMxx“, Dexcom ONE+ als „DX02xx“.
    private static func isG7(_ name: String?) -> Bool { name.map { $0.hasPrefix("DXCM") || $0.hasPrefix("DX02") || $0.hasPrefix("Dexcom") } ?? false }

    private func follow(_ p: CBPeripheral, _ c: CBCentralManager) {
        if let s = sensor, s.identifier != p.identifier, s.state != .disconnected { return }
        sensor = p
        p.delegate = self
        // Ausstehende Verbindung: kommt zustande, sobald der Sensor sendet, auch im Hintergrund.
        if p.state == .disconnected { c.connect(p) }
        else if p.state == .connected { p.discoverServices([Self.service]) }
    }

    private func handle(_ data: Data, from p: CBPeripheral) {
        guard let m = DexcomG7Message(data), m.reliable, let g = m.glucose else { return }
        // Dieselbe Meldung kommt bei erneutem Verbinden mitunter doppelt.
        let name = p.name ?? p.identifier.uuidString
        if let (n, seq) = lastSequence, n == name, seq == m.sequence { return }
        lastSequence = (name, m.sequence)
        UserDefaults.standard.set(p.identifier.uuidString, forKey: Self.knownKey)
        let time = Date.now.addingTimeInterval(-Double(m.age))
        lastReading = time
        state = .listening(name)
        onReading?(Double(g), time, m.trend)
    }
}

extension DexcomBLE: CBCentralManagerDelegate {
    nonisolated func centralManagerDidUpdateState(_ c: CBCentralManager) {
        MainActor.assumeIsolated {
            switch c.state {
            case .poweredOn: if Self.wanted { begin(c) }
            case .unauthorized: state = .unavailable("Bluetooth für Haze ist aus (iOS-Einstellungen)")
            case .poweredOff: state = .unavailable("Bluetooth ist aus")
            case .unsupported: state = .unavailable("Kein Bluetooth")
            default: break
            }
        }
    }

    nonisolated func centralManager(_ c: CBCentralManager, willRestoreState dict: [String: Any]) {
        MainActor.assumeIsolated {
            if let p = (dict[CBCentralManagerRestoredStatePeripheralsKey] as? [CBPeripheral])?.first { sensor = p; p.delegate = self }
        }
    }

    nonisolated func centralManager(_ c: CBCentralManager, didDiscover p: CBPeripheral, advertisementData: [String: Any], rssi: NSNumber) {
        MainActor.assumeIsolated { if Self.isG7(p.name) { c.stopScan(); follow(p, c) } }
    }

    // Die Dexcom-App hat verbunden: mitlesen.
    nonisolated func centralManager(_ c: CBCentralManager, connectionEventDidOccur event: CBConnectionEvent, for p: CBPeripheral) {
        MainActor.assumeIsolated { if event == .peerConnected, Self.isG7(p.name) { trusted.insert(p.identifier); follow(p, c) } }
    }

    nonisolated func centralManager(_ c: CBCentralManager, didConnect p: CBPeripheral) {
        MainActor.assumeIsolated { p.discoverServices([Self.service]) }
    }

    // Bekannter Sensor: gleich wieder ausstehend verbinden. Gefundener, der nie einen Wert lieferte (etwa ein fremder in der Nähe): loslassen, weitersuchen.
    nonisolated func centralManager(_ c: CBCentralManager, didDisconnectPeripheral p: CBPeripheral, error: Error?) {
        MainActor.assumeIsolated {
            guard Self.wanted, p.identifier == sensor?.identifier else { return }
            if UserDefaults.standard.string(forKey: Self.knownKey) == p.identifier.uuidString || trusted.contains(p.identifier) { c.connect(p) }
            else { sensor = nil; begin(c) }
        }
    }

    nonisolated func centralManager(_ c: CBCentralManager, didFailToConnect p: CBPeripheral, error: Error?) {
        MainActor.assumeIsolated { if Self.wanted, p.identifier == sensor?.identifier { c.connect(p) } }
    }
}

extension DexcomBLE: CBPeripheralDelegate {
    nonisolated func peripheral(_ p: CBPeripheral, didDiscoverServices error: Error?) {
        MainActor.assumeIsolated {
            for s in p.services ?? [] where s.uuid == Self.service { p.discoverCharacteristics([Self.control, Self.authentication], for: s) }
        }
    }

    // Erst die Authentifizierung beobachten; Control nur, wenn der Sensor schon bekannt (also gekoppelt) ist, sonst löst iOS
    // eine Kopplung aus, die scheitert (Hinweis in G7SensorKit).
    nonisolated func peripheral(_ p: CBPeripheral, didDiscoverCharacteristicsFor s: CBService, error: Error?) {
        MainActor.assumeIsolated {
            let known = UserDefaults.standard.string(forKey: Self.knownKey) == p.identifier.uuidString || trusted.contains(p.identifier)
            for ch in s.characteristics ?? [] {
                if ch.uuid == Self.authentication || (known && ch.uuid == Self.control) { p.setNotifyValue(true, for: ch) }
            }
        }
    }

    nonisolated func peripheral(_ p: CBPeripheral, didUpdateValueFor ch: CBCharacteristic, error: Error?) {
        MainActor.assumeIsolated {
            guard let d = ch.value, !d.isEmpty else { return }
            if ch.uuid == Self.authentication {
                // 05 · authentifiziert · gekoppelt: jetzt ist Control lesbar
                let b = [UInt8](d)
                if b.count >= 3, b[0] == 0x05, b[1] == 1, b[2] == 1,
                   let c = p.services?.first(where: { $0.uuid == Self.service })?.characteristics?.first(where: { $0.uuid == Self.control }), !c.isNotifying {
                    p.setNotifyValue(true, for: c)
                }
            } else if ch.uuid == Self.control {
                handle(d, from: p)
            }
        }
    }
}
