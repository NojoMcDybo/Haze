import Foundation
import UserNotifications

// Morgenmeldung beim Aufstehen: einmal je Nacht, wenn Health eine frische Nacht liefert (höchstens 12 h alt).
// Eingeklappt nur Text (iOS); die aufgezogene Ansicht braucht eine Mitteilungs-Erweiterung mit eigener App-ID (offen).
extension Model {
    static let morningKey = "morningNote"

    func notifyMorning(test: Bool = false) async {
        guard test || UserDefaults.standard.bool(forKey: Self.morningKey) else { return }
        guard let m = try? await engine.morning(test: test) else { return }
        if !test, UserDefaults.standard.string(forKey: "morningNight") == m.night { return }
        let c = UNMutableNotificationContent()
        c.body = m.body
        c.threadIdentifier = "morning"
        c.interruptionLevel = .passive
        let r = UNNotificationRequest(identifier: "morning-\(m.night)", content: c, trigger: nil)
        if (try? await UNUserNotificationCenter.current().add(r)) != nil, !test {
            UserDefaults.standard.set(m.night, forKey: "morningNight")
        }
    }

    static func allowNotes() async -> Bool {
        (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])) ?? false
    }
}
