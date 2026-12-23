import SwiftUI
import UserNotifications

// Mitteilungen auch zeigen, während Haze offen ist (Morgenmeldung testen).
final class NoteDelegate: NSObject, UNUserNotificationCenterDelegate {
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .list]
    }
}

@main
struct HazeApp: App {
    private let notes = NoteDelegate()
    @State private var model = Model()
    @State private var ui = UI()
    @AppStorage("theme") private var theme = ""
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
                .environment(ui)
                .tint(Theme.ink)
                .toggleStyle(HazeSwitch())
                .preferredColorScheme(theme == "dark" ? .dark : theme == "light" ? .light : nil)
                .task { UNUserNotificationCenter.current().delegate = notes; Model.registerCategories(); model.takePending(ui: ui); await model.start() }
                // haze://keton, haze://schnellwahl … aus Live-Aktivität, Steuerelementen und Aktionstaste
                .onOpenURL { url in
                    if let a = url.host() { model.act(a, ui: ui) }
                }
                .onChange(of: phase) { _, now in
                    if now == .active { model.takePending(ui: ui) }
                    if now == .active, model.counts != nil { Task { await model.refresh(health: false) } }
                }
        }
    }
}

// Alle Schalter: iOS-Schalter mit eigener Farbe für „an“, unabhängig vom Tint der App.
struct HazeSwitch: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Toggle(configuration).toggleStyle(.switch).tint(Theme.switchOn)
    }
}

// Flächen aus der gemeinsamen Nojo-Sprache (src/nojo/nojo-ui.css, wie Haze am PC seit 1.4): Grau ohne Grünstich.
// Glukose: hellblau im Zielbereich, Rot unter 70, Gelb über 180. Bewegung wie Nebel (app/template.html): --spring und --bounce.
enum Theme {
    static let paper = dyn(0xf2f2f4, 0x1c1c1e)
    static let card = dyn(0xffffff, 0x242426)
    static let sink = dyn(0xebebee, 0x2c2c2e)
    static let ink = dyn(0x1c1c1e, 0xf5f5f7)
    static let ink2 = dyn(0x6e6e73, 0xa1a1a6)
    // Schalter „an“: im Dunkeln nicht Tinte (fast weiß wie der Knopf), sondern Mittelgrau.
    static let switchOn = dyn(0x1c1c1e, 0x8e8e93)
    static let ink3 = dyn(0x6e6e73, 0x7c7c82)
    static let hair = Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? UIColor(white: 1, alpha: 0.12) : UIColor(white: 0, alpha: 0.1) })
    static let low = dyn(0xc33a31, 0xff7971)
    static let high = dyn(0x9a6a00, 0xedbc56)
    // Zielbereich hellblau statt Tinte (mit Rot und Gelb im dataviz-Validator geprüft: CVD-Abstand ≥ 20).
    static let range = dyn(0x3a8fe0, 0x75b8ff)
    // Garmin-Reihen wie Haze am PC (src/analysis.css): Schlafphasen, Body Battery, Stress; Schritte in Grau.
    static let awake = dyn(0xeda100, 0xc98500)
    static let rem = dyn(0xe87ba4, 0xd55181)
    static let lightSleep = dyn(0x2a78d6, 0x3987e5)
    static let deep = dyn(0x1baf7a, 0x199e70)
    static let battery = dyn(0x4a3aa7, 0x9085e9)
    static let stress = dyn(0xeb6834, 0xd95926)
    // Karte mit möglicher Erklärung (Learn.swift): Blau und Serifen statt Grau, hell ein klares Blau, dunkel Nachtblau. Die Zeichen im Verlauf haben dieselbe Farbe.
    static let learn = dyn(0xd8e7fd, 0x1a2234)
    static let learnCard = dyn(0xf6faff, 0x253049)
    static let learnInk = dyn(0x2b5490, 0xa9bde0)
    static let spring = Animation.spring(duration: 0.56, bounce: 0)
    static let bounce = Animation.spring(duration: 0.5, bounce: 0.35)
    static let sheet = Animation.spring(duration: 0.44, bounce: 0)
    static let sheetIn = Animation.spring(duration: 0.52, bounce: 0.12)
    static let sheetOut = Animation.spring(duration: 0.34, bounce: 0)

    static func serif(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font { .system(size: size, weight: weight, design: .serif) }
    static func mono(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font { .system(size: size, weight: weight, design: .monospaced) }

    private static func dyn(_ light: UInt32, _ dark: UInt32) -> Color {
        Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? rgb(dark) : rgb(light) })
    }
    private static func rgb(_ v: UInt32) -> UIColor {
        UIColor(red: CGFloat((v >> 16) & 0xff) / 255, green: CGFloat((v >> 8) & 0xff) / 255, blue: CGFloat(v & 0xff) / 255, alpha: 1)
    }
}

enum Ink {
    // Auswertung und Einzelheiten: Zielbereich hellblau.
    static func glucose(_ v: Double) -> Color { v < 70 ? Theme.low : v > 180 ? Theme.high : Theme.range }
    // Jetzt (Wert und Verlauf wie Nebel) und Widget: Zielbereich weiß bzw. schwarz, nur Tief und Hoch farbig.
    static func now(_ v: Double) -> Color { v < 70 ? Theme.low : v > 180 ? Theme.high : Theme.ink }
    static let low = Theme.low, veryLow = Color(red: 0.55, green: 0.05, blue: 0.1)
    static let high = Theme.high, veryHigh = Color(red: 0.8, green: 0.35, blue: 0)
    static let target = Theme.range
}

struct Card<Content: View>: View {
    var title: String?
    var subtitle: String?
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let title {
                VStack(alignment: .leading, spacing: 3) {
                    Text(title.uppercased()).font(Theme.mono(10)).tracking(1.6).foregroundStyle(Theme.ink3)
                    if let subtitle { Text(subtitle).font(.system(size: 16, weight: .bold)) }
                }
            }
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Theme.card, in: .rect(cornerRadius: 18))
    }
}

// Aufklappen statt Dauertext (UI-Entscheidungen von Haze).
struct More<Content: View>: View {
    let label: String
    @ViewBuilder var content: Content
    @State private var open = false

    var body: some View {
        DisclosureGroup(isExpanded: $open) {
            VStack(alignment: .leading, spacing: 8) { content }.padding(.top, 6)
        } label: {
            Text(label).font(.subheadline.weight(.medium))
        }
        .tint(Theme.ink)
    }
}

extension Double {
    var whole: String { formatted(.number.precision(.fractionLength(0))) }
    var oneDecimal: String { formatted(.number.precision(.fractionLength(1))) }
    var percent: String { "\(whole) %" }
    // Steigung in mg/dL je 10 min mit Vorzeichen
    var signed: String { (self > 0 ? "+" : self < 0 ? "−" : "±") + abs(self).oneDecimal }
    var signedWhole: String { (self > 0 ? "+" : self < 0 ? "−" : "±") + abs(self).whole }
    var units: String { formatted(.number.precision(.fractionLength(2))) }
    // Zeit in ms seit 1970 als Uhrzeit.
    var clock: String { Date(timeIntervalSince1970: self / 1000).formatted(date: .omitted, time: .shortened) }
}

// "2026-12-14" als "14.12."
func dayLabel(_ key: String) -> String {
    let p = key.split(separator: "-")
    return p.count == 3 ? "\(Int(p[2]) ?? 0).\(Int(p[1]) ?? 0)." : key
}
