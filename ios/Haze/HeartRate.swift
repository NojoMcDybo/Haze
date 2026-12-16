import CoreBluetooth
import Observation

// Live-Puls über den Bluetooth-Herzfrequenzdienst (0x180D, Messung 0x2A37), wie Brustgurte und Garmin-Uhren ihn senden.
// Am Forerunner: Einstellungen › Sensoren und Zubehör › Herzfrequenz übertragen. Mit dem Hintergrundmodus bluetooth-central
// weckt jede Pulsmessung die App auch bei gesperrtem iPhone; iOS stellt die Verbindung nach einem Neustart der App wieder her
// (Wiederherstellungskennung), und eine offene Verbindungsanfrage zur bekannten Uhr läuft ohne Zeitlimit weiter.
@MainActor @Observable
final class HeartRate: NSObject {
    enum State: Equatable { case off, searching, connected(String), unavailable(String) }
    var bpm: Int?
    var state: State = .off
    @ObservationIgnored var onSample: (() -> Void)?
    @ObservationIgnored private var samples: [(date: Date, bpm: Int)] = []
    @ObservationIgnored private var central: CBCentralManager?
    @ObservationIgnored private var peripheral: CBPeripheral?
    @ObservationIgnored private var simulation: Task<Void, Never>?
    private static let service = CBUUID(string: "180D"), measurement = CBUUID(string: "2A37")
    private static let restoreID = "de.nojo.haze.heart", knownKey = "heartPeripheral", autoKey = "heartAuto"
    // War der Puls beim letzten Mal verbunden, startet die App ihn von selbst wieder (auch beim Wecken durch iOS).
    static var wanted: Bool { UserDefaults.standard.bool(forKey: autoKey) }

    func start() {
        state = .searching
        UserDefaults.standard.set(true, forKey: Self.autoKey)
        if central == nil {
            central = CBCentralManager(delegate: self, queue: .main, options: [CBCentralManagerOptionRestoreIdentifierKey: Self.restoreID])
        } else { scan() }
    }

    // Entwicklermodus: Puls um 140 wie bei einem zügigen Lauf, die letzten 10 min schon vorhanden.
    func simulate() {
        stop()
        state = .connected("Simulation")
        samples = (0..<600).map { (Date.now.addingTimeInterval(Double($0 - 600)), 136 + $0 % 9) }
        simulation = Task { [weak self] in
            while !Task.isCancelled {
                self?.record(136 + Int.random(in: 0...8))
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    func stop() {
        UserDefaults.standard.set(false, forKey: Self.autoKey)
        simulation?.cancel()
        simulation = nil
        central?.stopScan()
        if let peripheral { central?.cancelPeripheralConnection(peripheral) }
        peripheral = nil
        samples = []
        bpm = nil
        state = .off
    }

    // Mittel der letzten 10 min wie beim Lernen in shared/analysis/effort.mjs; erst ab 3 min Daten.
    var mean10: Double? {
        let recent = samples.filter { $0.date > .now.addingTimeInterval(-600) }
        guard let first = recent.first, Date.now.timeIntervalSince(first.date) >= 180 else { return nil }
        return Double(recent.map(\.bpm).reduce(0, +)) / Double(recent.count)
    }

    // shortcut: verbindet mit dem ersten Gerät, das Puls sendet; bei mehreren Sendern in der Nähe eine Auswahl nachrüsten.
    private func scan() {
        guard let central, central.state == .poweredOn, peripheral == nil else { return }
        if let known = central.retrieveConnectedPeripherals(withServices: [Self.service]).first { connect(known); return }
        if let id = UserDefaults.standard.string(forKey: Self.knownKey).flatMap(UUID.init(uuidString:)),
           let known = central.retrievePeripherals(withIdentifiers: [id]).first { connect(known); return }
        central.scanForPeripherals(withServices: [Self.service])
    }

    private func connect(_ p: CBPeripheral) {
        central?.stopScan()
        peripheral = p
        p.delegate = self
        central?.connect(p)
    }

    fileprivate func received(_ data: Data) {
        guard data.count >= 2 else { return }
        let value = data[data.startIndex] & 1 == 1 && data.count >= 3
            ? Int(data[data.startIndex + 1]) | Int(data[data.startIndex + 2]) << 8 : Int(data[data.startIndex + 1])
        record(value)
    }

    private func record(_ value: Int) {
        guard (25...250).contains(value) else { return }
        bpm = value
        samples.append((.now, value))
        samples.removeAll { $0.date < .now.addingTimeInterval(-900) }
        onSample?()
    }
}

extension HeartRate: CBCentralManagerDelegate, CBPeripheralDelegate {
    nonisolated func centralManagerDidUpdateState(_ central: CBCentralManager) {
        MainActor.assumeIsolated {
            switch central.state {
            case .poweredOn: if state != .off { scan() }
            case .unauthorized: state = .unavailable("Bluetooth ist für Haze nicht erlaubt (Einstellungen › Haze).")
            case .poweredOff: state = .unavailable("Bluetooth ist aus.")
            case .unsupported: state = .unavailable("Dieses Gerät hat kein Bluetooth LE.")
            default: break
            }
        }
    }

    // iOS hat die App für Bluetooth neu gestartet: die Uhr kommt mit, Messungen laufen weiter.
    nonisolated func centralManager(_ central: CBCentralManager, willRestoreState dict: [String: Any]) {
        MainActor.assumeIsolated {
            guard let p = (dict[CBCentralManagerRestoredStatePeripheralsKey] as? [CBPeripheral])?.first else { return }
            peripheral = p
            p.delegate = self
            if state == .off { state = .searching }
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral, advertisementData: [String: Any], rssi: NSNumber) {
        MainActor.assumeIsolated { if self.peripheral == nil { connect(peripheral) } }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        MainActor.assumeIsolated {
            state = .connected(peripheral.name ?? "Pulssender")
            UserDefaults.standard.set(peripheral.identifier.uuidString, forKey: Self.knownKey)
            peripheral.discoverServices([Self.service])
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        MainActor.assumeIsolated { self.peripheral = nil; if state != .off { state = .searching; scan() } }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        // Uhr außer Reichweite oder Übertragen beendet: Verbindungsanfrage bleibt offen und greift, sobald sie wieder sendet.
        MainActor.assumeIsolated {
            bpm = nil
            guard state != .off else { self.peripheral = nil; return }
            state = .searching
            central.connect(peripheral)
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        MainActor.assumeIsolated {
            for s in peripheral.services ?? [] where s.uuid == Self.service { peripheral.discoverCharacteristics([Self.measurement], for: s) }
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        MainActor.assumeIsolated {
            for c in service.characteristics ?? [] where c.uuid == Self.measurement { peripheral.setNotifyValue(true, for: c) }
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        MainActor.assumeIsolated { if let data = characteristic.value { received(data) } }
    }
}
