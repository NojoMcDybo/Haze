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
        // Aufgezogen zeigt HazeNotify die Kacheln aus diesen Zeilen.
        c.categoryIdentifier = "morning"
        if let d = try? JSONEncoder().encode(m.rows), let s = String(data: d, encoding: .utf8) { c.userInfo = ["rows": s] }
        c.interruptionLevel = .passive
        let r = UNNotificationRequest(identifier: "morning-\(m.night)", content: c, trigger: nil)
        if (try? await UNUserNotificationCenter.current().add(r)) != nil, !test {
            UserDefaults.standard.set(m.night, forKey: "morningNight")
        }
    }

    // Kategorie „morning“ bei jedem Start setzen, sonst nimmt iOS die Erweiterung HazeNotify nicht.
    static func registerCategories() {
        UNUserNotificationCenter.current().setNotificationCategories([UNNotificationCategory(identifier: "morning", actions: [], intentIdentifiers: [])])
    }

    static func allowNotes() async -> Bool {
        (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])) ?? false
    }
}
