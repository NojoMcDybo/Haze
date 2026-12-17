import SwiftUI

@main
struct HazeApp: App {
    @State private var model = Model()
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            TabView {
                Tab("Jetzt", systemImage: "drop") { NowView() }
                Tab("Auswertung", systemImage: "chart.xyaxis.line") { AnalysisView() }
                Tab("Einstellungen", systemImage: "gearshape") { SettingsView() }
            }
            .tabBarMinimizeBehavior(.onScrollDown)
            .environment(model)
            .task { await model.start() }
            .onChange(of: phase) { _, now in
                if now == .active, model.counts != nil { Task { await model.refresh(health: false) } }
            }
        }
    }
}

// Unbunt wie Haze am PC: Farbe tragen nur die Schwellen 70 und 180.
enum Ink {
    static func glucose(_ v: Double) -> Color { v <= 70 ? .red : v >= 180 ? .orange : .primary }
    static let low = Color.red, veryLow = Color(red: 0.55, green: 0.05, blue: 0.1)
    static let high = Color.orange, veryHigh = Color(red: 0.8, green: 0.35, blue: 0)
    static let target = Color.primary.opacity(0.32)
}

// Ein leiser Dunst hinter dem Glas, damit die Brechung etwas zu zeigen hat.
struct Backdrop: View {
    var body: some View {
        ZStack {
            Color(.systemBackground)
            Circle().fill(Color.teal.opacity(0.22)).frame(width: 420, height: 420).blur(radius: 90).offset(x: -140, y: -260)
            Circle().fill(Color.indigo.opacity(0.18)).frame(width: 380, height: 380).blur(radius: 100).offset(x: 160, y: 120)
            Circle().fill(Color.gray.opacity(0.2)).frame(width: 300, height: 300).blur(radius: 80).offset(x: -60, y: 420)
        }
        .ignoresSafeArea()
    }
}

struct Card<Content: View>: View {
    var title: String?
    var subtitle: String?
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let title {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title.uppercased()).font(.caption.weight(.semibold)).foregroundStyle(.secondary).tracking(0.8)
                    if let subtitle { Text(subtitle).font(.headline) }
                }
            }
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(18)
        .glassEffect(.regular, in: .rect(cornerRadius: 26))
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
        .tint(.primary)
    }
}

extension Double {
    var whole: String { formatted(.number.precision(.fractionLength(0))) }
    var oneDecimal: String { formatted(.number.precision(.fractionLength(1))) }
    var percent: String { "\(whole) %" }
    // Steigung in mg/dL je 10 min mit Vorzeichen
    var signed: String { (self > 0 ? "+" : self < 0 ? "−" : "±") + abs(self).oneDecimal }
}
