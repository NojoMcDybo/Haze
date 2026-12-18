import Foundation

extension Model {
    var training: Bool { if case .connected = heart.state { return true }; return false }

    // Änderung zum vorherigen Messwert, wenn er höchstens `within` Sekunden davor liegt.
    func change(within: TimeInterval = 1200) -> Double? {
        guard let b = recent.last, let a = recent.dropLast().last, b.date.timeIntervalSince(a.date) <= within else { return nil }
        return b.value - a.value
    }

    // „Wert vorlesen“ (Schnellwahl, Probehören): sagt sofort an, auch über den Lautsprecher, weil ausdrücklich gewünscht.
    func speakNow() {
        guard let c = current else { return }
        speaker.speak(c.value, change: change(), arrow: c.arrow)
    }
}
