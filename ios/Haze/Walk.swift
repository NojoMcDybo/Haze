import Foundation

// Durchlauf im Simulator (ios/HazeUITests, CI-Job „Durchlauf“): Dort gibt es weder Kamera noch Mikro noch Apple Intelligence.
// Startet die App mit `-walk YES`, liefern Beispielworte und eine feste Zuordnung den Rest; alles danach ist der echte Weg.
// Auf dem iPhone immer aus.
enum Walk {
    #if targetEnvironment(simulator)
    static let on = UserDefaults.standard.bool(forKey: "walk")
    static let pumpLost = UserDefaults.standard.bool(forKey: "pumpLost")
    #else
    static let on = false
    static let pumpLost = false
    #endif

    // Zwei Sätze wie gesprochen, mit einem Lebensmittel, das im BLS fehlt, und einem langen Namen.
    static let said = ["Heute gibt es zweihundert Gramm Nudeln mit Tomatensoße und etwas Parmesan", "dazu ein großes Glas Apfelsaft und einen Zwumbelkeks"]
    static var scanned: MealItem { MealItem(name: "Bio Vollkorn Müsliriegel mit Haselnuss", suche: "Müsliriegel", menge: 40, einheit: "g", src: "barcode") }

    private static let foods: [(String, Parsed)] = [
        ("nudeln", Parsed(name: "Nudeln", suche: "Teigwaren gekocht", menge: 200, einheit: "g", von: -1)),
        ("tomatenso", Parsed(name: "Tomatensoße", suche: "Tomatensoße", menge: 150, einheit: "g", von: -1)),
        ("parmesan", Parsed(name: "Parmesan", suche: "Parmesan", menge: 15, einheit: "g", von: -1)),
        ("apfelsaft", Parsed(name: "Apfelsaft", suche: "Apfelsaft", menge: 300, einheit: "ml", von: -1)),
        ("zwumbelkeks", Parsed(name: "Zwumbelkeks", suche: "Zwumbelkeks", menge: 30, einheit: "g", von: -1)),
    ]

    static func parse(_ prompt: String) async throws -> [Parsed] {
        try await Task.sleep(for: .milliseconds(700))
        let p = (prompt.components(separatedBy: "Gesagt:").last ?? prompt).lowercased()
        return foods.filter { p.contains($0.0) }.map(\.1)
    }
}
