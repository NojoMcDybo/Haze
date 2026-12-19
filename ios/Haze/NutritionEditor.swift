import SwiftUI

// Nährwerte von Hand (Runde 10): versteckt hinter langem Drücken auf eine Zeile (Ergebnis und Bestandteile),
// sichtbar nur als kleiner Link, wenn zu einer Zeile nichts gefunden wurde. Werte je 100 g (bzw. 100 ml) wie auf der Packung.
// „Merken“ legt das Produkt in den eigenen Produkten ab; der nächste Scan oder dasselbe Wort findet es zuerst.
struct NutritionEditor: View {
    let item: MealItem
    let done: (MealItem, Bool) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var menge = ""
    @State private var kh = ""
    @State private var f = ""
    @State private var ew = ""
    @State private var keep = true

    private static func num(_ s: String) -> Double? { Double(s.replacingOccurrences(of: ",", with: ".").trimmingCharacters(in: .whitespaces)) }
    private static func text(_ v: Double?) -> String {
        guard let v else { return "" }
        return v == v.rounded() ? String(Int(v)) : String(format: "%.1f", v).replacingOccurrences(of: ".", with: ",")
    }

    private var valid: Bool {
        guard let k = Self.num(kh), let m = Self.num(menge), m > 0, (0...100).contains(k) else { return false }
        return [f, ew].allSatisfy { $0.isEmpty || Self.num($0).map { (0...100).contains($0) } == true } && !name.trimmingCharacters(in: .whitespaces).isEmpty
    }

    var body: some View {
        let unit = item.einheit == "ml" ? "ml" : "g"
        VStack(alignment: .leading, spacing: 14) {
            Text("Nährwerte").font(.system(size: 20, weight: .heavy)).kerning(-0.4)
            VStack(spacing: 0) {
                field("Name", $name, keyboard: .default)
                Divider().opacity(0.5)
                field("Menge", $menge, suffix: unit)
            }
            .background(Theme.card, in: .rect(cornerRadius: 14))
            Text("JE 100 \(unit.uppercased()), WIE AUF DER PACKUNG").font(Theme.mono(10)).tracking(1.2).foregroundStyle(Theme.ink3)
            VStack(spacing: 0) {
                field("Kohlenhydrate", $kh, suffix: "g")
                Divider().opacity(0.5)
                field("Fett", $f, suffix: "g")
                Divider().opacity(0.5)
                field("Eiweiß", $ew, suffix: "g")
            }
            .background(Theme.card, in: .rect(cornerRadius: 14))
            Toggle("Für nächstes Mal merken", isOn: $keep).font(.system(size: 14)).tint(Theme.range).padding(.horizontal, 4)
            Spacer(minLength: 0)
            Button {
                let k = Self.num(kh) ?? 0, fat = Self.num(f) ?? 0, pro = Self.num(ew) ?? 0
                let n = name.trimmingCharacters(in: .whitespaces)
                let code = item.ean.map { "eigen:\($0)" } ?? "eigen:\(UUID().uuidString)"
                var out = item
                out.name = n
                out.suche = n
                out.menge = Self.num(menge) ?? item.menge
                out.food = Food(code: code, name: n, kcal: (4 * k + 4 * pro + 9 * fat).rounded(), ew: pro, f: fat, kh: k, bst: nil, zu: nil, salz: nil, alk: nil,
                                unit: unit, pack: nil, loose: nil)
                done(out, keep)
                dismiss()
            } label: {
                Text("Übernehmen").font(.system(size: 16, weight: .semibold)).frame(maxWidth: .infinity, minHeight: 50)
            }
            .buttonStyle(.borderedProminent).tint(Theme.ink).disabled(!valid)
        }
        .padding(20)
        .presentationDetents([.large])
        .presentationBackground(Theme.paper)
        .onAppear {
            name = item.name
            menge = Self.text(item.menge)
            kh = Self.text(item.food?.kh)
            f = Self.text(item.food?.f)
            ew = Self.text(item.food?.ew)
        }
    }

    private func field(_ label: String, _ value: Binding<String>, suffix: String? = nil, keyboard: UIKeyboardType = .decimalPad) -> some View {
        HStack {
            Text(label).font(.system(size: 14)).foregroundStyle(Theme.ink2)
            Spacer(minLength: 12)
            TextField("", text: value, prompt: Text(suffix == nil ? "" : "–"))
                .keyboardType(keyboard).multilineTextAlignment(.trailing).font(.system(size: 15, weight: .semibold)).monospacedDigit()
            if let suffix { Text(suffix).font(.system(size: 13)).foregroundStyle(Theme.ink3).frame(width: 22, alignment: .leading) }
        }
        .padding(.horizontal, 14).frame(minHeight: 46)
    }
}
