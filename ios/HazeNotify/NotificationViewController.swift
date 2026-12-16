import SwiftUI
import UIKit
import UserNotifications
import UserNotificationsUI

// Aufgezogene Morgenmeldung (Vorlage, Reiter Morgenmeldung › aufgezogen): vier Kacheln mit Wert, Pfeil und Abweichung,
// darunter die letzten sieben Morgen als Punkte, heute groß. Rosa = deutliche Abweichung. Daten aus userInfo["rows"].
final class NotificationViewController: UIViewController, UNNotificationContentExtension {
    private var host: UIHostingController<MorningTiles>?

    func didReceive(_ notification: UNNotification) {
        let json = notification.request.content.userInfo["rows"] as? String
        let rows = json.flatMap { try? JSONDecoder().decode([MorningRow].self, from: Data($0.utf8)) } ?? []
        host?.view.removeFromSuperview()
        host?.removeFromParent()
        let h = UIHostingController(rootView: MorningTiles(rows: rows))
        h.view.backgroundColor = .clear
        addChild(h)
        view.addSubview(h.view)
        h.view.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            h.view.leadingAnchor.constraint(equalTo: view.leadingAnchor), h.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            h.view.topAnchor.constraint(equalTo: view.topAnchor), h.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        h.didMove(toParent: self)
        host = h
        preferredContentSize = CGSize(width: view.bounds.width, height: rows.count > 2 ? 268 : 140)
    }
}

struct MorningRow: Decodable, Identifiable {
    let key: String, text: String, unit: String, dir: String, devText: String, off: Bool, week: [Double]
    var id: String { key }
}

struct MorningTiles: View {
    let rows: [MorningRow]
    private static let pink = Color(red: 0.898, green: 0.541, blue: 0.816)
    private static let ink2 = Color(red: 0.631, green: 0.631, blue: 0.651)

    var body: some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible())], spacing: 8) {
            ForEach(rows) { tile($0) }
        }
        .padding(12)
        .environment(\.colorScheme, .dark)
    }

    private func label(_ key: String) -> (Folio, String) {
        switch key {
        case "hrv": (.hrv, "HRV")
        case "rhr": (.heart, "Ruhepuls")
        case "sleep": (.sleep, "Schlaf")
        default: (.basal, "Insulin")
        }
    }

    private func tile(_ r: MorningRow) -> some View {
        let c = r.off ? Self.pink : Self.ink2, (icon, name) = label(r.key)
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 5) {
                FolioIcon(icon: icon, size: 13, color: c)
                Text(name.uppercased()).font(.system(size: 10, weight: .semibold, design: .monospaced)).kerning(1)
            }
            .foregroundStyle(c)
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Text(r.text).font(.system(size: 30, weight: .heavy)).kerning(-1).monospacedDigit().foregroundStyle(.white)
                Text(r.unit).font(.system(size: 11, design: .monospaced)).foregroundStyle(Self.ink2)
                Spacer(minLength: 0)
                Text(r.dir).font(.system(size: 20, weight: .bold)).foregroundStyle(r.off ? Self.pink : .white)
            }
            .padding(.top, 6)
            Text(r.devText).font(.system(size: 12, design: .monospaced)).foregroundStyle(c).padding(.top, 3)
            Canvas { ctx, size in
                let n = r.week.count
                guard n > 0 else { return }
                for (i, v) in r.week.enumerated() {
                    let today = i == n - 1, rad: CGFloat = today ? 4.2 : 2.6
                    let x = 8 + CGFloat(i) * (size.width - 16) / CGFloat(max(n - 1, 1)), y = size.height - 4 - CGFloat(v) * (size.height - 8)
                    ctx.fill(Path(ellipseIn: CGRect(x: x - rad, y: y - rad, width: 2 * rad, height: 2 * rad)),
                             with: .color(today ? (r.off ? Self.pink : .white) : .white.opacity(0.35)))
                }
            }
            .frame(height: 26).padding(.top, 8)
        }
        .padding(.horizontal, 12).padding(.vertical, 11)
        .background(.white.opacity(0.07), in: .rect(cornerRadius: 16))
        .overlay { if r.off { RoundedRectangle(cornerRadius: 16).strokeBorder(Self.pink.opacity(0.45), lineWidth: 1) } }
    }
}
