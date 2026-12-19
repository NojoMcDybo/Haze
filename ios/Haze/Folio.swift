import SwiftUI

// Nojo-Folio-Symbol aus FolioIcons.swift: zeichnet die 24er-Pfade in die gegebene Größe, Linien 1,6 (im 24er Raster).
// shortcut: als SwiftUI-Form statt eigener SF Symbols, weil SF-Symbol-Vorlagen in Flächen umgewandelte Striche brauchen;
// für Symbole in Menüs oder Text (Image(systemName:)) später eine .symbolset-Vorlage je Symbol anlegen.
struct FolioShape: Shape {
    let icon: Folio

    func path(in r: CGRect) -> Path {
        let s = min(r.width, r.height) / 24, ox = r.midX - 12 * s, oy = r.midY - 12 * s
        let d = Folio.data[icon]?.1 ?? []
        func pt(_ k: Int) -> CGPoint { CGPoint(x: ox + d[k] * s, y: oy + d[k + 1] * s) }
        var p = Path()
        var i = 0
        while i < d.count {
            switch Int(d[i]) {
            case 0: p.move(to: pt(i + 1)); i += 3
            case 1: p.addLine(to: pt(i + 1)); i += 3
            case 2: p.addCurve(to: pt(i + 5), control1: pt(i + 1), control2: pt(i + 3)); i += 7
            default: p.closeSubpath(); i += 1
            }
        }
        return p
    }
}

struct FolioIcon: View {
    let icon: Folio
    var size: CGFloat = 16
    var color: Color = .primary

    var body: some View {
        Group {
            if Folio.data[icon]?.0 == true {
                FolioShape(icon: icon).fill(color)
            } else {
                FolioShape(icon: icon).stroke(color, style: StrokeStyle(lineWidth: 1.6 * size / 24, lineCap: .round, lineJoin: .round))
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

// Schlafphasen wie Apple Health (Widget Schlaf + Glukose und Verlauf auf „Jetzt“). Runde 7: Wach orange statt rot, wie in Health.
enum SleepTone {
    static func of(_ stage: String) -> Color {
        switch stage {
        case "awake": Color(red: 1, green: 0.604, blue: 0.235)     // #ff9a3c
        case "rem": Color(red: 0.369, green: 0.831, blue: 1)       // #5ed4ff
        case "deep": Color(red: 0.431, green: 0.361, blue: 0.941)  // #6e5cf0
        default: Color(red: 0.102, green: 0.549, blue: 1)          // #1a8cff Kern
        }
    }
    static func row(_ stage: String) -> Int { ["awake": 0, "rem": 1, "light": 2, "deep": 3][stage] ?? 2 }
}
