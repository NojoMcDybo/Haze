import AppIntents
import SwiftUI
import WidgetKit

// Steuerelemente fürs Kontrollzentrum und die Aktionstaste (iOS 18): öffnen Haze mit einer Aktion (OpenHazeIntent).
// Auf dem iPhone 13 ohne Aktionstaste: Kontrollzentrum oder Kurzbefehl über „Auf Rückseite tippen“.
// shortcut: SF Symbols statt Folio, weil Steuerelemente nur Symbole zeigen; mit .symbolset-Vorlagen nachziehen.
private func control(_ kind: String, _ title: LocalizedStringResource, _ action: String, _ symbol: String) -> some ControlWidgetConfiguration {
    StaticControlConfiguration(kind: "de.nojo.haze.\(kind)") {
        ControlWidgetButton(action: OpenHazeIntent(action)) { Label(title, systemImage: symbol) }
    }
    .displayName(title)
}

struct QuickControl: ControlWidget {
    var body: some ControlWidgetConfiguration { control("quick", "Haze Schnellwahl", "schnellwahl", "square.grid.2x2") }
}
struct TrainingControl: ControlWidget {
    var body: some ControlWidgetConfiguration { control("training", "Training", "training", "bolt") }
}
struct BasalControl: ControlWidget {
    var body: some ControlWidgetConfiguration { control("basal", "Basal live", "basal", "stairs") }
}
struct SickControl: ControlWidget {
    var body: some ControlWidgetConfiguration { control("krank", "Krank", "krank", "thermometer.medium") }
}
struct KetoneControl: ControlWidget {
    var body: some ControlWidgetConfiguration { control("keton", "Keton eintragen", "keton", "flask") }
}
