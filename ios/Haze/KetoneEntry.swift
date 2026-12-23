import SwiftUI

// Keton eintragen (Vorlage, Reiter Ketone › eintragen): Blut, Urin oder Atem, große Zifferntasten, Zeit steht auf jetzt.
// Bleibt nur auf diesem iPhone (KetoneLog); „auch in Nightscout“ ist bewusst nicht gebaut (bräuchte Schreibrechte).
struct KetoneEntry: View {
    @Environment(Model.self) private var model
    @Environment(UI.self) private var ui
    @State private var kind = "blood"
    @State private var digits = ""
    @State private var urine = 0
    @State private var time = Date.now
    @State private var latest = Date.now
    @State private var typed = 0
    private static let levels = ["negativ", "Spuren", "+", "++", "+++"]

    var body: some View {
        let last = KetoneLog.all().last { $0.kind == kind }
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                HStack(spacing: 8) {
                    FolioIcon(icon: .ketone, size: 22, color: Tone.ket)
                    Text("Keton").font(.system(size: 20, weight: .heavy)).kerning(-0.4)
                }
                Spacer()
                DatePicker("Zeit", selection: $time, in: ...latest, displayedComponents: [.hourAndMinute]).labelsHidden()
                    .fixedSize(horizontal: true, vertical: false).frame(height: 36)
            }
            Seg(options: [("Blut", "blood"), ("Urin", "urine"), ("Atem", "breath")], value: $kind)
                .padding(.top, 14)
            Group {
                if kind == "urine" {
                    Text(Self.levels[urine]).font(.system(size: 56, weight: .heavy)).kerning(-2).foregroundStyle(Tone.ket)
                } else {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(digits.isEmpty ? "0" : digits).font(.system(size: 76, weight: .heavy)).kerning(-3).monospacedDigit()
                            .foregroundStyle(digits.isEmpty ? Tone.ket.opacity(0.35) : Tone.ket)
                            .contentTransition(.numericText())
                        Text(kind == "blood" ? "mmol/l" : "ppm").font(Theme.mono(14)).foregroundStyle(Theme.ink2)
                    }
                }
            }
            .frame(maxWidth: .infinity).padding(.top, 20)
            Text(last.map { "zuletzt \(text($0)) · \($0.time.formatted(.relative(presentation: .named)))" } ?? "noch kein Wert")
                .font(.caption).foregroundStyle(Theme.ink3).frame(maxWidth: .infinity).padding(.top, 4)
            if kind == "urine" {
                VStack(spacing: 8) {
                    ForEach(Array(Self.levels.enumerated()), id: \.offset) { i, l in
                        Button { urine = i } label: {
                            Text(l).font(.system(size: 18, weight: .semibold)).frame(maxWidth: .infinity, minHeight: 46)
                                .foregroundStyle(urine == i ? Color(white: 0.06) : Theme.ink)
                                .background(urine == i ? Tone.ket : Theme.sink, in: .rect(cornerRadius: 14))
                        }
                        .buttonStyle(Press(feel: .none))
                    }
                }
                .sensoryFeedback(.selection, trigger: urine)
                .padding(.top, 18)
            } else {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
                    ForEach(["1", "2", "3", "4", "5", "6", "7", "8", "9", ",", "0", "⌫"], id: \.self) { k in
                        Button { press(k) } label: {
                            Text(k).font(.system(size: 24, weight: .semibold)).frame(maxWidth: .infinity, minHeight: 52)
                                .background(Theme.sink, in: .rect(cornerRadius: 14))
                        }
                        .buttonStyle(Press(feel: .none))
                        .foregroundStyle(Theme.ink)
                        .accessibilityLabel(k == "⌫" ? "Löschen" : k)
                    }
                }
                .sensoryFeedback(.impact(flexibility: .soft, intensity: 0.5), trigger: typed)
                .padding(.top, 18)
            }
            Button(action: save) {
                Text("Eintragen").font(.system(size: 17, weight: .heavy)).foregroundStyle(Color(red: 0.1, green: 0.06, blue: 0.19))
                    .frame(maxWidth: .infinity, minHeight: 52).background(Tone.ket, in: .rect(cornerRadius: 16))
            }
            .buttonStyle(Press(feel: .primary))
            .disabled(kind != "urine" && value == nil)
            .opacity(kind != "urine" && value == nil ? 0.5 : 1)
            .padding(.top, 14)
            Text("Bleibt nur auf diesem iPhone.").font(.caption).foregroundStyle(Theme.ink3).frame(maxWidth: .infinity).padding(.top, 8)
        }
        .padding(.horizontal, 20)
        .onChange(of: kind) { digits = "" }
    }

    private var value: Double? { Double(digits.replacingOccurrences(of: ",", with: ".")).flatMap { $0 > 0 ? $0 : nil } }

    private func text(_ e: KetoneLog.Entry) -> String {
        switch e.kind {
        case "urine": Self.levels[min(max(Int(e.value), 0), 4)]
        case "breath": "\(Int(e.value)) ppm"
        default: e.value.formatted(.number.precision(.fractionLength(1)).locale(Locale(identifier: "de_DE"))) + " mmol/l"
        }
    }

    private func press(_ k: String) {
        typed += 1
        withAnimation(.snappy) {
            if k == "⌫" { if !digits.isEmpty { digits.removeLast() }; return }
            if k == ",", digits.contains(",") || kind != "blood" { return }
            guard digits.count < 4 else { return }
            digits += (k == "," && digits.isEmpty) ? "0," : k
        }
    }

    private func save() {
        let v = kind == "urine" ? Double(urine) : value
        guard let v else { return }
        KetoneLog.save((KetoneLog.all() + [KetoneLog.Entry(time: time, value: v, kind: kind)]).sorted { $0.time < $1.time })
        ui.close()
        ui.say("Keton eingetragen")
        Task { await model.live.refresh() }
    }
}
