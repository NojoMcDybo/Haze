import CoreGraphics
import CoreVideo
import Foundation
import Vision

// Nährwert-Etikett aus dem Kamerabild (Runde 10): Texterkennung auf dem iPhone, dann die Zeilen der EU-Nährwerttabelle
// (Brennwert, Fett, Kohlenhydrate, davon Zucker, Eiweiß, Salz) mit dem ersten Wert rechts daneben – das ist fast immer „je 100 g“.
// Übernommen wird nur, was die Kontrollrechnung besteht: 4 × KH + 4 × Eiweiß + 9 × Fett liegt höchstens 15 % (mind. 20 kcal) neben
// dem gedruckten Brennwert. Ohne lesbaren Brennwert braucht es zwei gleiche Lesungen.
struct NutritionLabel: Equatable {
    var kh: Double
    var f: Double
    var ew: Double
    var kcal: Double?
    var zu: Double?
    var salz: Double?
    var ml: Bool

    var checked: Bool {
        guard let kcal else { return false }
        return abs(4 * kh + 4 * ew + 9 * f - kcal) <= max(20, kcal * 0.15)
    }

    var summary: String {
        let u = ml ? "100 ml" : "100 g"
        return "\(kh.whole) g KH · \(f.whole) g Fett · \(ew.whole) g Eiweiß" + (kcal.map { " · \(Int($0)) kcal" } ?? "") + " je \(u)"
    }

    func food(code: String, name: String) -> Food {
        Food(code: code, name: name, kcal: kcal ?? (4 * kh + 4 * ew + 9 * f).rounded(), ew: ew, f: f, kh: kh, bst: nil, zu: zu, salz: salz, alk: nil,
             unit: ml ? "ml" : "g", pack: nil, loose: nil)
    }

    /// Liest ein Kamerabild (Hochformat). Langsam (einige 100 ms): nur auf einer Hintergrund-Warteschlange aufrufen.
    static func read(_ buf: CVPixelBuffer) -> NutritionLabel? {
        let req = VNRecognizeTextRequest()
        req.recognitionLevel = .accurate
        req.recognitionLanguages = ["de-DE", "en-US"]
        req.usesLanguageCorrection = false
        try? VNImageRequestHandler(cvPixelBuffer: buf, orientation: .right).perform([req])
        let lines: [(String, CGRect)] = (req.results ?? []).compactMap { o in o.topCandidates(1).first.map { ($0.string, o.boundingBox) } }
        return parse(lines)
    }

    /// Zeilen (Text, Rahmen in Vision-Koordinaten) → Etikett, wenn KH, Fett und Eiweiß lesbar und möglich sind.
    static func parse(_ lines: [(String, CGRect)]) -> NutritionLabel? {
        let low = lines.map { ($0.0.lowercased(), $0.1) }
        func value(_ match: (String) -> Bool) -> Double? {
            guard let (t, box) = low.first(where: { match($0.0) }) else { return nil }
            if let v = numbers(t).first { return v }
            // Wert in einem eigenen Kasten rechts daneben, auf derselben Höhe; der nächste links ist „je 100 g“.
            let row = low.filter { $0.1.minX > box.midX && abs($0.1.midY - box.midY) < max(box.height, 0.01) * 0.7 }.sorted { $0.1.minX < $1.1.minX }
            return row.lazy.compactMap { numbers($0.0).first }.first
        }
        let kh = value { $0.contains("kohlenhydrat") && !$0.contains("davon") }
        let f = value { ($0.hasPrefix("fett") || $0.contains(" fett") || $0.hasPrefix("fat")) && !$0.contains("säur") && !$0.contains("saur") && !$0.contains("davon") && !$0.contains("gesätt") }
        let ew = value { $0.contains("eiweiß") || $0.contains("eiweiss") || $0.hasPrefix("protein") }
        guard let kh, let f, let ew, [kh, f, ew].allSatisfy({ (0...100).contains($0) }), kh + f + ew <= 101 else { return nil }
        let zu = value { $0.contains("zucker") }
        let salz = value { $0.hasPrefix("salz") || $0.contains(" salz") }
        let ml = low.contains { $0.0.contains("100 ml") || $0.0.contains("100ml") }
        return NutritionLabel(kh: kh, f: f, ew: ew, kcal: kcal(low), zu: zu.flatMap { $0 <= kh + 0.5 ? $0 : nil }, salz: salz, ml: ml)
    }

    // „370 kcal“ irgendwo, sonst in der Brennwert-Zeile das Paar kJ/kcal (Verhältnis ≈ 4,18).
    private static func kcal(_ low: [(String, CGRect)]) -> Double? {
        for (t, _) in low {
            if let r = t.range(of: #"(\d+(?:[.,]\d+)?)\s*kcal"#, options: .regularExpression),
               let v = numbers(String(t[r])).first, v > 0, v < 950 { return v }
        }
        guard let (t, box) = low.first(where: { $0.0.contains("brennwert") || $0.0.contains("energie") }) else { return nil }
        let row = [t] + low.filter { $0.1.minX > box.midX && abs($0.1.midY - box.midY) < max(box.height, 0.01) * 0.7 }.map(\.0)
        let n = row.flatMap(numbers)
        for (i, a) in n.enumerated() { for b in n[(i + 1)...] where b > 0 && (4.0...4.4).contains(a / b) { return b } }
        return nil
    }

    // Zahlen im Text, Komma oder Punkt als Dezimalzeichen; „< 0,5“ zählt als 0,5.
    static func numbers(_ s: String) -> [Double] {
        var out: [Double] = []
        var cur = ""
        for ch in s + " " {
            if ch.isNumber || ((ch == "," || ch == ".") && !cur.isEmpty) { cur.append(ch == "," ? "." : ch) } else {
                if !cur.isEmpty, let v = Double(cur.hasSuffix(".") ? String(cur.dropLast()) : cur) { out.append(v) }
                cur = ""
            }
        }
        return out
    }
}
