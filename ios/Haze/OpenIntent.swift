import AppIntents
import Foundation

// Öffnet Haze mit einer Aktion (Steuerelemente im Kontrollzentrum, Aktionstaste). Liegt in App und Widget;
// ausgeführt wird es in der App, die beim Aktivwerden `pending` abholt (HazeApp, Model.act).
struct OpenHazeIntent: AppIntent {
    static var title: LocalizedStringResource = "Haze öffnen"
    static var openAppWhenRun = true
    static var isDiscoverable = false
    static let key = "pendingAction"

    @Parameter(title: "Aktion") var action: String

    init() { action = "schnellwahl" }
    init(_ action: String) { self.action = action }

    func perform() async throws -> some IntentResult {
        UserDefaults(suiteName: Snapshot.group)?.set(action, forKey: Self.key)
        return .result()
    }
}
