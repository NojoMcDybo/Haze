import ARKit
import AVFoundation
import CoreImage
import Speech
import SwiftUI
import Vision

// Eine Aufnahme für alles (Vorschau docs/design/mahlzeit-vorschau.html, Runde 3): Halten startet sofort, das Mikro zuerst,
// das ARKit-Bild danach. Im Bild sucht Vision Barcodes und den Teller; ARKit misst dessen Durchmesser als Maßstab und zählt,
// von welchen Seiten gefilmt wurde. Loslassen = fertig. Nach links ziehen schaltet die Kamera aus (nur Ton).

// Spracherkennung auf dem Gerät, solange gehalten wird. Nicht an den Main Actor gebunden: Tap und Erkennung laufen im Audio-Thread.
@Observable
final class Listener: @unchecked Sendable {
    private(set) var text = ""
    private(set) var level = 0.0
    @ObservationIgnored private let audio = AVAudioEngine()
    @ObservationIgnored private var request: SFSpeechAudioBufferRecognitionRequest?
    @ObservationIgnored private var task: SFSpeechRecognitionTask?
    @ObservationIgnored private let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "de-DE"))

    static var allowed: Bool { SFSpeechRecognizer.authorizationStatus() == .authorized && AVAudioApplication.shared.recordPermission == .granted }

    static func ask() async -> Bool {
        let speech = await withCheckedContinuation { c in SFSpeechRecognizer.requestAuthorization { c.resume(returning: $0 == .authorized) } }
        let mic = await AVAudioApplication.requestRecordPermission()
        return speech && mic
    }

    func start() throws {
        let s = AVAudioSession.sharedInstance()
        try s.setCategory(.playAndRecord, mode: .measurement, options: [.duckOthers, .defaultToSpeaker])
        try s.setActive(true)
        let req = SFSpeechAudioBufferRecognitionRequest()
        req.shouldReportPartialResults = true
        req.addsPunctuation = true
        // Auf dem Gerät, wenn möglich: das Gesagte verlässt das iPhone dann nicht.
        if recognizer?.supportsOnDeviceRecognition == true { req.requiresOnDeviceRecognition = true }
        request = req
        let input = audio.inputNode
        input.installTap(onBus: 0, bufferSize: 1024, format: input.outputFormat(forBus: 0), block: Self.tap(req) { [weak self] v in
            DispatchQueue.main.async { self?.level = self.map { $0.level * 0.5 + v * 0.5 } ?? v }
        })
        audio.prepare()
        try audio.start()
        task = recognizer?.recognitionTask(with: req) { [weak self] r, _ in
            guard let t = r?.bestTranscription.formattedString else { return }
            DispatchQueue.main.async { self?.text = t }
        }
    }

    private static func tap(_ req: SFSpeechAudioBufferRecognitionRequest, level: @escaping @Sendable (Double) -> Void) -> AVAudioNodeTapBlock {
        { buf, _ in
            req.append(buf)
            guard let ch = buf.floatChannelData?[0], buf.frameLength > 0 else { return }
            var sum: Float = 0
            for i in 0..<Int(buf.frameLength) { sum += ch[i] * ch[i] }
            // RMS in dB, −50 … −10 dB auf 0 … 1
            let db = 10 * log10(max(sum / Float(buf.frameLength), 1e-9))
            level(Double(min(1, max(0, (db + 50) / 40))))
        }
    }

    /// Hält an und wartet kurz auf das letzte Ergebnis.
    func stop() async -> String {
        audio.stop()
        audio.inputNode.removeTap(onBus: 0)
        request?.endAudio()
        try? await Task.sleep(for: .milliseconds(600))
        task?.cancel()
        task = nil; request = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        level = 0
        return text
    }
}

@Observable
final class Capture: NSObject, ARSessionDelegate, @unchecked Sendable {
    enum Mode { case video, ton }
    var mode = Mode.video { didSet { if mode != oldValue { mode == .ton ? session.pause() : runAR(reset: false) } } }
    let started = Date.now
    let listener = Listener()
    @ObservationIgnored let session = ARSession()
    private(set) var plateCm: Double?
    // 32 Sektoren rund um den Teller; voll ist der Ring bei einem halben Kreis (90–180° schafft man in 5 s am Tisch).
    private(set) var covered = Set<Int>()
    var progress: Double { min(1, Double(covered.count) / 16) }
    private(set) var found: [MealItem] = []
    private(set) var keyframes: [Data] = []
    private(set) var plateEvents = 0
    @ObservationIgnored var lookup: ((String) async -> Food?)?
    @ObservationIgnored private var codes = Set<String>()
    @ObservationIgnored private var center: simd_float3?
    @ObservationIgnored private var samples: [Double] = []
    @ObservationIgnored private var visionAt = Date.distantPast
    @ObservationIgnored private var keyAt = Date.distantPast
    @ObservationIgnored private var busy = false
    @ObservationIgnored private let queue = DispatchQueue(label: "de.nojo.haze.capture", qos: .userInitiated)
    @ObservationIgnored private let ci = CIContext()
    static let maxKeyframes = 12

    func start() {
        try? listener.start()
        session.delegate = self
        // Mikro läuft schon; ARKit braucht einen Moment und kommt danach.
        DispatchQueue.main.async { self.runAR(reset: true) }
    }

    private func runAR(reset: Bool) {
        let c = ARWorldTrackingConfiguration()
        c.planeDetection = [.horizontal]
        session.run(c, options: reset ? [.resetTracking, .removeExistingAnchors] : [])
    }

    func stop() async -> String {
        session.pause()
        return await listener.stop()
    }

    func session(_ session: ARSession, didUpdate frame: ARFrame) {
        guard mode == .video else { return }
        let cam = frame.camera.transform.columns.3
        var tracking = false
        if case .normal = frame.camera.trackingState { tracking = true }
        if let c = center, tracking {
            let v = simd_float3(cam.x, cam.y, cam.z) - c
            let a = atan2(Double(v.z), Double(v.x)), s = Int(((a + .pi) / (2 * .pi) * 32).rounded(.down)) % 32
            if v.y > 0.08, !covered.contains(s) { covered.insert(s); keyframe(frame.capturedImage) }
        } else if center == nil, Date.now.timeIntervalSince(started) > 2, Date.now.timeIntervalSince(keyAt) > 0.8 {
            // Kein Teller gefunden: trotzdem ein paar Bilder fürs Modell.
            keyframe(frame.capturedImage)
        }
        guard !busy, Date.now.timeIntervalSince(visionAt) > 0.4 else { return }
        busy = true
        visionAt = .now
        let buf = frame.capturedImage
        queue.async { [weak self] in
            let r = Self.detect(buf)
            DispatchQueue.main.async { self?.busy = false; self?.handle(r) }
        }
    }

    // Barcodes und das auffälligste Ding nahe der Bildmitte (meist der Teller); Bild unverdreht (Querformat).
    private static func detect(_ buf: CVPixelBuffer) -> (codes: [String], box: CGRect?) {
        let bars = VNDetectBarcodesRequest()
        bars.symbologies = [.ean13, .ean8, .upce]
        let sal = VNGenerateObjectnessBasedSaliencyImageRequest()
        try? VNImageRequestHandler(cvPixelBuffer: buf, orientation: .up).perform([bars, sal])
        let codes = (bars.results ?? []).compactMap(\.payloadStringValue)
        let boxes: [CGRect] = (sal.results?.first?.salientObjects ?? []).map { $0.boundingBox }
        let central = boxes.filter { (b: CGRect) -> Bool in abs(b.midX - 0.5) < 0.25 && abs(b.midY - 0.5) < 0.25 }
        let box = central.max { (a: CGRect, b: CGRect) -> Bool in a.width * a.height < b.width * b.height }
        return (codes, box)
    }

    private func handle(_ r: (codes: [String], box: CGRect?)) {
        for code in r.codes where !codes.contains(code) {
            codes.insert(code)
            Task { @MainActor in
                guard let food = await lookup?(code) else { return }
                found.append(MealItem(name: food.name, suche: food.name, menge: food.pack ?? 100, einheit: food.unit == "ml" ? "ml" : "g", src: "barcode", food: food))
            }
        }
        guard let b = r.box, let frame = session.currentFrame else { return }
        // Vision zählt von unten links, ARKit von oben links. Zwei Durchmesser messen, der längere ist der echte (der andere ist verkürzt).
        let p = { (x: CGFloat, y: CGFloat) -> simd_float3? in
            let q = frame.raycastQuery(from: CGPoint(x: x, y: 1 - y), allowing: .estimatedPlane, alignment: .horizontal)
            guard let hit = self.session.raycast(q).first?.worldTransform.columns.3 else { return nil }
            return simd_float3(hit.x, hit.y, hit.z)
        }
        guard let l = p(b.minX, b.midY), let rr = p(b.maxX, b.midY), let t = p(b.midX, b.maxY), let bo = p(b.midX, b.minY) else { return }
        let d = Double(max(simd_distance(l, rr), simd_distance(t, bo)))
        guard d > 0.12, d < 0.4 else { return }
        samples.append(d)
        guard samples.count >= 3 else { return }
        let m = samples.sorted()[samples.count / 2]
        if plateCm == nil { plateEvents += 1; center = p(b.midX, b.midY); keyframe(frame.capturedImage) }
        plateCm = (m * 100).rounded()
    }

    // Scharfes Hochformat-Bild, lange Seite 1000 px, als JPEG ohne Metadaten (CIImage aus dem Kamerapuffer hat kein EXIF/GPS).
    private func keyframe(_ buf: CVPixelBuffer) {
        guard keyframes.count < Self.maxKeyframes else { return }
        keyAt = .now
        let img = CIImage(cvPixelBuffer: buf).oriented(.right)
        queue.async { [weak self] in
            guard let self else { return }
            let s = 1000 / max(img.extent.width, img.extent.height)
            let small = img.transformed(by: CGAffineTransform(scaleX: s, y: s))
            guard let cs = CGColorSpace(name: CGColorSpace.sRGB),
                  let jpg = self.ci.jpegRepresentation(of: small, colorSpace: cs, options: [kCGImageDestinationLossyCompressionQuality as CIImageRepresentationOption: 0.7]) else { return }
            DispatchQueue.main.async { if self.keyframes.count < Self.maxKeyframes { self.keyframes.append(jpg) } }
        }
    }
}

struct CameraView: UIViewRepresentable {
    let session: ARSession
    func makeUIView(context: Context) -> ARSCNView {
        let v = ARSCNView()
        v.session = session
        v.automaticallyUpdatesLighting = false
        return v
    }
    func updateUIView(_ v: ARSCNView, context: Context) {}
}

// Auslöser (Runde 3): Form wie Apples Video-Knopf – roter Kern, beim Aufnehmen abgerundetes Quadrat –, außen 40 Ton-Balken,
// die mit dem Mikro ausschlagen und blau werden, je mehr vom Teller gefilmt ist. Fertig: grüner Kern mit Haken. Wie recBtn() der Vorschau.
struct RecButton: View {
    enum Phase { case idle, live, done }
    var size: CGFloat = 76
    var phase = Phase.idle
    var level = 0.0
    var progress = 0.0

    var body: some View {
        let live = phase == .live, core = live ? size * 0.34 : size * 0.6
        TimelineView(.animation(minimumInterval: 1 / 30, paused: !live)) { tl in
            let seed = tl.date.timeIntervalSinceReferenceDate * 7
            Canvas { ctx, sz in
                let c = CGPoint(x: sz.width / 2, y: sz.height / 2), r0 = size * 0.4, rm = size * 0.5 - 2
                for i in 0..<40 {
                    let a = Double(i) / 40 * 2 * .pi - .pi / 2
                    let wobble = abs(sin(Double(i) * 1.7 + seed) * cos(Double(i) * 0.45 + seed * 1.3))
                    let amp = live ? 0.12 + 0.88 * min(1, level * 1.4) * (0.35 + 0.65 * wobble) : 0.14
                    let l = r0 + (rm - r0) * amp
                    var p = Path()
                    p.move(to: CGPoint(x: c.x + r0 * cos(a), y: c.y + r0 * sin(a)))
                    p.addLine(to: CGPoint(x: c.x + l * cos(a), y: c.y + l * sin(a)))
                    ctx.stroke(p, with: .color(Double(i) / 40 < progress ? Tone.range : .white.opacity(0.7)), style: StrokeStyle(lineWidth: size * 0.032, lineCap: .round))
                }
            }
        }
        .overlay {
            RoundedRectangle(cornerRadius: live ? size * 0.09 : core / 2, style: .continuous)
                .fill(phase == .done ? Color(red: 0.204, green: 0.78, blue: 0.349) : Color(red: 1, green: 0.271, blue: 0.227))
                .frame(width: core, height: core)
                .overlay { if phase == .done { FolioIcon(icon: .check, size: size * 0.32, color: .white) } }
        }
        .frame(width: size, height: size)
        .animation(.spring(duration: 0.28, bounce: 0), value: phase)
    }
}

// Einstieg „Ein Knopf + Ziehen“: halten nimmt sofort auf, beim Halten erscheint links „nur Ton“; dorthin ziehen schaltet die Kamera aus,
// zurückziehen wieder an. Kurz antippen (< 0,4 s) startet nichts. Gekapselt, damit die Variante „Zwei Knöpfe“ nur diese View ersetzt.
struct RecordControl: View {
    var phase: RecButton.Phase
    var level: Double
    var progress: Double
    @Binding var mode: Capture.Mode
    let begin: () -> Void
    let end: (_ held: Bool) -> Void
    @State private var down: Date?

    var body: some View {
        let holding = down != nil || phase == .done
        RecButton(size: holding ? 100 : 76, phase: phase, level: level, progress: mode == .video ? progress : 0)
            .padding(holding ? 0 : 7)
            // Dunkles Glas auch im hellen Modus: die weißen Ton-Balken brauchen Grund.
            .background { if !holding { Circle().fill(Color(white: 0.09).opacity(0.86)).background(.ultraThinMaterial, in: .circle) } }
            .overlay(alignment: .leading) {
                if holding && phase != .done {
                    VStack(spacing: 2) {
                        FolioIcon(icon: .mic, size: 20, color: .white)
                        Text("nur Ton").font(.system(size: 9)).foregroundStyle(Color(white: 0.82))
                    }
                    .frame(width: 56, height: 56)
                    .background(mode == .ton ? Tone.range : Color(white: 0.17).opacity(0.9), in: .circle)
                    .scaleEffect(mode == .ton ? 1.12 : 1)
                    .offset(x: -104)
                    .transition(.scale(scale: 0.6).combined(with: .opacity))
                    .allowsHitTesting(false)
                }
            }
            .contentShape(.circle)
            .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .global)
                .onChanged { v in
                    if down == nil { down = .now; begin() }
                    let dx = v.translation.width
                    if dx < -60 { mode = .ton } else if dx > -35 { mode = .video }
                }
                .onEnded { _ in
                    let held = down.map { Date.now.timeIntervalSince($0) >= 0.4 } ?? false
                    down = nil
                    end(held)
                })
            .animation(Theme.spring, value: holding)
            .animation(Theme.spring, value: mode)
            .sensoryFeedback(.selection, trigger: mode)
            .accessibilityLabel("Mahlzeit aufnehmen, halten")
    }
}

// Ganze Fläche über allem: Kamera (oder nur Ton) öffnet sich als Kreis aus dem Knopf. Knopf und Steuerung liegen darüber (RootView).
struct CaptureLayer: View {
    @Environment(Model.self) private var model
    let capture: Capture
    let from: CGPoint
    @State private var open = false

    var body: some View {
        ZStack {
            Color.black
            CameraView(session: capture.session).opacity(video ? 1 : 0)
            if !video { ton }
            VStack(spacing: 0) {
                top.padding(.top, 58)
                if video { chips.padding(.top, 14) }
                Spacer()
                if video { said.padding(.horizontal, 14).padding(.bottom, 170) }
            }
        }
        .animation(.easeInOut(duration: 0.25), value: video)
        .ignoresSafeArea()
        // from in globalen Punkten; die Fläche deckt den ganzen Bildschirm, also gleiche Koordinaten.
        .mask {
            Circle().frame(width: open ? 2400 : 1, height: open ? 2400 : 1).position(from).ignoresSafeArea()
        }
        .onAppear { withAnimation(.spring(duration: 0.45, bounce: 0)) { open = true } }
        .sensoryFeedback(.success, trigger: capture.plateEvents)
        .onChange(of: capture.listener.text) { _, t in if !video { model.meals.hear(t) } }
    }

    private var top: some View {
        TimelineView(.periodic(from: capture.started, by: 1)) { tl in
            let s = Int(tl.date.timeIntervalSince(capture.started))
            HStack(spacing: 8) {
                Text(String(format: "%d:%02d", s / 60, s % 60)).monospacedDigit()
                Text("·").opacity(0.5)
                if video { FolioIcon(icon: .code, size: 13, color: .white); FolioIcon(icon: .cam, size: 13, color: .white) }
                FolioIcon(icon: .mic, size: 13, color: .white)
            }
            .font(.system(size: 12.5, weight: .semibold)).foregroundStyle(.white)
            .padding(.horizontal, 10).padding(.vertical, 6)
            .background(.ultraThinMaterial, in: .rect(cornerRadius: 12))
        }
    }

    private var video: Bool { capture.mode == .video }

    private var chips: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(capture.found) { i in
                chip(.code, i.name, "\(Int(i.menge)) \(i.einheit) · Open Food Facts")
            }
            if let d = capture.plateCm { chip(.plate, "Teller", "Ø \(Int(d)) cm · gemessen") }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 18)
        .animation(Theme.spring, value: capture.found.count)
        .animation(Theme.spring, value: capture.plateCm != nil)
    }

    private func chip(_ icon: Folio, _ title: String, _ sub: String) -> some View {
        HStack(spacing: 6) {
            FolioIcon(icon: icon, size: 14, color: .white)
            Text(title).font(.system(size: 12.5, weight: .semibold)).lineLimit(1)
            Text(sub).font(Theme.mono(11.5)).foregroundStyle(Color(white: 0.63)).lineLimit(1)
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 10).padding(.vertical, 6)
        .background(.ultraThinMaterial, in: .rect(cornerRadius: 12))
        .transition(.scale(scale: 0.9).combined(with: .opacity))
    }

    private var said: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 5) { FolioIcon(icon: .mic, size: 12, color: Color(white: 0.63)); Text("DU SAGST").font(Theme.mono(10.5)).tracking(0.8) }
                .foregroundStyle(Color(white: 0.63))
            Text(capture.listener.text.isEmpty ? "…" : capture.listener.text)
                .font(.system(size: 17, weight: .medium)).foregroundStyle(capture.listener.text.isEmpty ? Color(white: 0.49) : .white)
                .lineLimit(3).frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 16).padding(.vertical, 13)
        .background(.ultraThinMaterial, in: .rect(cornerRadius: 24))
    }

    private var ton: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 5) { FolioIcon(icon: .mic, size: 12, color: Theme.ink2); Text("NUR TON · KAMERA AUS").font(Theme.mono(10.5)).tracking(0.8) }
                .foregroundStyle(Color(white: 0.63))
            Text(capture.listener.text.isEmpty ? "Sprich einfach los …" : capture.listener.text)
                .font(.system(size: 24, weight: .semibold)).foregroundStyle(capture.listener.text.isEmpty ? Color(white: 0.49) : .white)
                .frame(maxWidth: .infinity, minHeight: 64, alignment: .topLeading)
                .padding(.top, 14).padding(.bottom, 22)
            VStack(spacing: 0) {
                if model.meals.heard.isEmpty {
                    Text(Assistant.onDevice ? "Lebensmittel erscheinen beim Sprechen" : "Lebensmittel erscheinen nach dem Loslassen")
                        .font(.system(size: 13)).foregroundStyle(Color(white: 0.63)).frame(maxWidth: .infinity, minHeight: 56, alignment: .leading).padding(.horizontal, 14)
                }
                ForEach(Array(model.meals.heard.enumerated()), id: \.offset) { _, h in
                    HStack(spacing: 11) {
                        Text(h.name).font(.system(size: 15, weight: .semibold))
                        Spacer()
                        Text("GESAGT").font(Theme.mono(9.5)).foregroundStyle(Color(white: 0.63)).padding(.horizontal, 6).padding(.vertical, 2).background(Color(white: 0.17), in: .rect(cornerRadius: 6))
                        Text("\(Int(h.menge)) \(h.einheit)").monospacedDigit().frame(width: 70, alignment: .trailing)
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14).frame(minHeight: 56)
                }
            }
            .background(Color(white: 0.14), in: .rect(cornerRadius: 16))
            .animation(Theme.spring, value: model.meals.heard)
            Spacer()
        }
        .padding(.horizontal, 22).padding(.top, 110)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Color(red: 0.11, green: 0.11, blue: 0.118))
    }
}
