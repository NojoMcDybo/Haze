import CoreBluetooth
import Foundation
import Observation
import UserNotifications

// Bluetooth-Verbindung zwischen iPhone und Tandem-Pumpe beobachten. Gekoppelt ist die Pumpe mit der Tandem-App; Haze hängt sich
// nur an deren bestehende Verbindung, liest die Signalstärke am iPhone und merkt Abbrüche. Haze sucht keine Dienste, liest und
// schreibt nichts an der Pumpe und koppelt nicht. Dienst-Kennung aus pumpX2 (ServiceUUID.java), im Verbund mit der Tandem-App
// nur am echten Gerät prüfbar.
@MainActor @Observable
final class PumpLink: NSObject {
    enum State: Equatable { case off, searching, connected(Date), lost(Date), unavailable(String) }
    private(set) var state: State = .off
    private(set) var samples: [Int] = []
    private(set) var log = PumpLog()
    // Mitteilungen erlaubt? Ohne sie warnt nur die Anzeige in der App.
    private(set) var notes = true

    static let wantedKey = "pumpLink"
    static var wanted: Bool { UserDefaults.standard.bool(forKey: wantedKey) }
    // Kurze Abbrüche (Pumpe unter dem Körper, anderes Zimmer) sind normal: erst danach warnen.
    static let grace: TimeInterval = 600
    private static let knownKey = "pumpPeripheral", linkedKey = "pumpLinked", logKey = "pumpLinkLog", note = "pump-link"
    private static let service = CBUUID(string: "FDFB")

    @ObservationIgnored private var central: CBCentralManager?
    @ObservationIgnored private var pump: CBPeripheral?
    @ObservationIgnored private var since: Date?
    // Verbindungen, die gleich wieder abrissen. Ohne Tandem-App könnte die Pumpe Haze abweisen: dann nicht weiter anklopfen.
    @ObservationIgnored private var flaps = 0
    @ObservationIgnored private var simulated = false

    var signal: PumpSignal? { if case .connected = state { PumpSignal(samples) } else { nil } }
    var dBm: Int? { PumpSignal.median(samples) }
    // Seit wann getrennt, sobald die Schonfrist vorbei ist.
    func overdue(_ now: Date) -> Date? { log.open.flatMap { now.timeIntervalSince($0) >= Self.grace ? $0 : nil } }

    func start() {
        guard !simulated else { return }
        UserDefaults.standard.set(true, forKey: Self.wantedKey)
        if let d = UserDefaults.standard.data(forKey: Self.logKey), let l = try? JSONDecoder().decode(PumpLog.self, from: d) { log = l }
        state = log.open.map { .lost($0) } ?? .searching
        Task { await readNotes() }
        if let central { begin(central); return }
        central = CBCentralManager(delegate: self, queue: .main, options: [CBCentralManagerOptionRestoreIdentifierKey: "de.nojo.haze.pump"])
    }

    func stop() {
        guard !simulated else { return }
        UserDefaults.standard.set(false, forKey: Self.wantedKey)
        for k in [Self.logKey, Self.linkedKey] { UserDefaults.standard.removeObject(forKey: k) }
        if let pump { central?.cancelPeripheralConnection(pump) }
        pump = nil; since = nil; samples = []; log = PumpLog(); flaps = 0
        clearWarning()
        state = .off
    }

    // Entwicklermodus und Durchlauf: verbunden mit einem kurzen Ausfall, oder seit 25 min getrennt.
    func simulate(lost: Bool) {
        simulated = true
        clearWarning()
        let now = Date.now
        log = PumpLog()
        log.lost(now.addingTimeInterval(-5 * 3600)); log.back(now.addingTimeInterval(-5 * 3600 + 420))
        samples = [-64, -61, -66, -63, -62]
        state = .connected(now.addingTimeInterval(-5 * 3600 + 420))
        if lost { log.lost(now.addingTimeInterval(-1500)); state = .lost(now.addingTimeInterval(-1500)) }
    }

    func endSimulation() {
        guard simulated else { return }
        simulated = false
        samples = []; log = PumpLog(); state = .off
        if Self.wanted { start() }
    }

    // Beim Aktualisieren und solange das Blatt offen ist: Signalstärke lesen, ohne Verbindung noch einmal nachsehen.
    func measure() {
        guard Self.wanted, !simulated, let central, central.state == .poweredOn else { return }
        if let pump, pump.state == .connected { pump.readRSSI() } else { begin(central) }
    }

    func readNotes() async { notes = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus == .authorized }

    private static func isPump(_ name: String?) -> Bool { name.map { $0.hasPrefix("tslim X2") || $0.hasPrefix("Tandem") } ?? false }

    private func begin(_ c: CBCentralManager) {
        guard c.state == .poweredOn else { return }
        // Zuerst die Verbindung, die die Tandem-App gerade hält; sonst auf die bekannte Pumpe warten.
        if let p = c.retrieveConnectedPeripherals(withServices: [Self.service]).first(where: { Self.isPump($0.name) }) {
            flaps = 0
            join(p, c)
            return
        }
        // Beim letzten Mal verbunden, jetzt nicht mehr: iOS hat Haze zwischendurch beendet.
        if pump?.state != .connected { down() }
        if flaps < 2, let id = UserDefaults.standard.string(forKey: Self.knownKey).flatMap({ UUID(uuidString: $0) }),
                  let p = c.retrievePeripherals(withIdentifiers: [id]).first {
            join(p, c)
        }
    }

    private func join(_ p: CBPeripheral, _ c: CBCentralManager) {
        pump = p
        p.delegate = self
        if p.state == .connected { up(p) } else if p.state == .disconnected { c.connect(p) }
    }

    private func up(_ p: CBPeripheral) {
        guard Self.wanted, !simulated else { return }
        if case .connected = state { p.readRSSI(); return }
        let now = Date.now
        UserDefaults.standard.set(p.identifier.uuidString, forKey: Self.knownKey)
        UserDefaults.standard.set(true, forKey: Self.linkedKey)
        since = now
        samples = []
        log.back(now); save()
        clearWarning()
        state = .connected(now)
        p.readRSSI()
    }

    private func down() {
        // Gemerkt statt aus `state`: Weckt iOS Haze wegen des Abbruchs neu, steht `state` noch auf „sucht“.
        guard Self.wanted, !simulated, UserDefaults.standard.bool(forKey: Self.linkedKey) else { return }
        UserDefaults.standard.set(false, forKey: Self.linkedKey)
        let now = Date.now
        flaps = since.map { now.timeIntervalSince($0) < 60 } == true ? flaps + 1 : 0
        since = nil
        samples = []
        log.lost(now); save()
        state = .lost(now)
        warn(now)
    }

    private func save() { UserDefaults.standard.set(try? JSONEncoder().encode(log), forKey: Self.logKey) }

    // Sofort beim Abbruch für später geplant: iOS zeigt sie auch, wenn Haze inzwischen schläft. Kommt die Pumpe zurück, fällt sie weg.
    private func warn(_ t: Date) {
        let c = UNMutableNotificationContent()
        c.title = "Keine Verbindung zur Pumpe"
        c.body = "Seit \(t.formatted(date: .omitted, time: .shortened)) erreicht das iPhone sie nicht. Ob sie abgibt, siehst du an der Pumpe selbst."
        c.sound = .default
        c.threadIdentifier = Self.note
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: Self.note, content: c, trigger: UNTimeIntervalNotificationTrigger(timeInterval: Self.grace, repeats: false)))
    }

    private func clearWarning() {
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [Self.note])
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [Self.note])
    }
}

extension PumpLink: CBCentralManagerDelegate, CBPeripheralDelegate {
    nonisolated func centralManagerDidUpdateState(_ c: CBCentralManager) {
        MainActor.assumeIsolated {
            guard Self.wanted, !simulated else { return }
            switch c.state {
            case .poweredOn:
                if case .unavailable = state { state = log.open.map { .lost($0) } ?? .searching }
                c.registerForConnectionEvents(options: [.serviceUUIDs: [Self.service]])
                begin(c)
            // Bluetooth aus trennt auch die Pumpe: Ausfall festhalten und warnen, angezeigt wird der Grund.
            case .poweredOff: down(); state = .unavailable("Bluetooth ist aus")
            case .unauthorized: state = .unavailable("Bluetooth für Haze ist aus (iOS-Einstellungen)")
            case .unsupported: state = .unavailable("Kein Bluetooth")
            default: break
            }
        }
    }

    nonisolated func centralManager(_ c: CBCentralManager, willRestoreState dict: [String: Any]) {
        MainActor.assumeIsolated {
            if let p = (dict[CBCentralManagerRestoredStatePeripheralsKey] as? [CBPeripheral])?.first { pump = p; p.delegate = self }
        }
    }

    // Die Tandem-App hat verbunden.
    nonisolated func centralManager(_ c: CBCentralManager, connectionEventDidOccur event: CBConnectionEvent, for p: CBPeripheral) {
        MainActor.assumeIsolated { if event == .peerConnected, Self.wanted, !simulated, Self.isPump(p.name) { flaps = 0; join(p, c) } }
    }

    nonisolated func centralManager(_ c: CBCentralManager, didConnect p: CBPeripheral) {
        MainActor.assumeIsolated { up(p) }
    }

    nonisolated func centralManager(_ c: CBCentralManager, didDisconnectPeripheral p: CBPeripheral, error: Error?) {
        MainActor.assumeIsolated {
            guard Self.wanted, !simulated, p.identifier == pump?.identifier else { return }
            down()
            // Ausstehende Anfrage: weckt Haze, sobald die Pumpe wieder da ist, und nimmt die Warnung zurück.
            if flaps < 2, c.state == .poweredOn { c.connect(p) }
        }
    }

    nonisolated func peripheral(_ p: CBPeripheral, didReadRSSI RSSI: NSNumber, error: Error?) {
        MainActor.assumeIsolated { if error == nil, RSSI.intValue < 0 { samples = samples.suffix(4) + [RSSI.intValue] } }
    }
}
