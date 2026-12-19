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
    // Erstes Kamerabild da: bis dahin „Mikro läuft · Kamera startet“.
    private(set) var cameraReady = false
    @ObservationIgnored private var sawFrame = false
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

    // video: false beim Diktat über das Mikro rechts, dann startet ARKit gar nicht.
    func start(video: Bool = true) {
        try? listener.start()
        session.delegate = self
        // Mikro läuft schon; ARKit braucht einen Moment und kommt danach.
        if video { DispatchQueue.main.async { self.runAR(reset: true) } }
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
        if !sawFrame { sawFrame = true; DispatchQueue.main.async { self.cameraReady = true } }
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

// Roter Knopf (Runde 6): startet beim Aufsetzen des Fingers (Haptik und Federn sofort). Beim Halten wartet rechts das Mikro mit Schloss;
// den Knopf dorthin ziehen (ab 80 % des Wegs) rastet ein, der Knopf springt zurück und wird „Stopp · auswerten“ (Tippen schickt ab).
// Loslassen ohne Einrasten beendet, unter 0,4 s passiert nichts.
struct RecordControl: View {
    static let reach: CGFloat = 100
    var phase: RecButton.Phase
    var level: Double
    var progress: Double
    var locked: Bool
    @Binding var pull: Double
    let begin: () -> Void
    let lock: () -> Void
    let end: (_ held: Bool) -> Void
    @State private var down: Date?
    @State private var dx: CGFloat = 0
    @State private var taps = 0

    var body: some View {
        let holding = down != nil || locked || phase == .done
        RecButton(size: holding ? 100 : 76, phase: phase, level: level, progress: progress)
            .padding(holding ? 0 : 7)
            .keyframeAnimator(initialValue: 1.0, trigger: taps) { v, k in v.scaleEffect(k) } keyframes: { _ in
                SpringKeyframe(0.82, duration: 0.07); SpringKeyframe(1.06, duration: 0.12); SpringKeyframe(1, duration: 0.1)
            }
            .overlay(alignment: .bottom) {
                if holding && phase != .done {
                    Text(locked ? "Stopp · auswerten" : "zum Mikro ziehen").font(.system(size: 12)).foregroundStyle(Color(white: 0.82))
                        .fixedSize().offset(y: 22).transition(.opacity)
                }
            }
            .offset(x: dx)
            .contentShape(.circle)
            .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .global)
                .onChanged { v in
                    if locked { return }
                    if down == nil { down = .now; taps += 1; begin() }
                    let x = min(Self.reach, max(0, v.translation.width))
                    pull = Double(x / Self.reach)
                    if pull >= 0.8 { withAnimation(.spring(duration: 0.25, bounce: 0.2)) { dx = 0 }; pull = 0; lock() } else { dx = x }
                }
                .onEnded { _ in
                    withAnimation(.spring(duration: 0.25)) { dx = 0 }
                    pull = 0
                    if locked { if down == nil { end(true) }; down = nil; return }
                    let held = down.map { Date.now.timeIntervalSince($0) >= 0.4 } ?? false
                    down = nil
                    end(held)
                })
            .animation(Theme.spring, value: holding)
            .accessibilityLabel(locked ? "Aufnahme stoppen und auswerten" : "Mahlzeit aufnehmen, halten")
    }
}

// Mikro rechts während der Aufnahme: erst Ziel zum Einrasten (Schloss, „hinziehen: einrasten“), danach Umschalter Video ↔ nur Ton.
struct LockTarget: View {
    var locked: Bool
    var pull: Double
    @Binding var mode: Capture.Mode

    var body: some View {
        let p = locked ? 0 : pull
        Button { if locked { mode = mode == .video ? .ton : .video } } label: {
            Circle().fill(MealInk.kh.opacity(locked ? 0.28 : 0.18 + 0.5 * p))
                .overlay { Circle().strokeBorder(MealInk.kh.opacity(0.55 + 0.45 * p), lineWidth: 1.5) }
                .overlay { FolioIcon(icon: locked && mode == .ton ? .cam : .mic, size: 23, color: Color(red: 0.812, green: 0.902, blue: 1)) }
                .overlay(alignment: .topTrailing) {
                    if !locked {
                        FolioIcon(icon: .lock, size: 11, color: MealInk.micTint)
                            .frame(width: 20, height: 20).background(Color(white: 0.11), in: .circle)
                            .overlay { Circle().strokeBorder(MealInk.kh.opacity(0.6), lineWidth: 1.5) }
                            .offset(x: 3, y: -3)
                    }
                }
                .frame(width: 56, height: 56)
                .scaleEffect(1 + 0.18 * p)
        }
        .buttonStyle(.plain)
        .allowsHitTesting(locked)
        .overlay(alignment: .bottom) {
            Text(locked ? (mode == .video ? "nur Ton" : "Video") : "hinziehen: einrasten").font(.system(size: 12)).foregroundStyle(Color(white: 0.82))
                .fixedSize().offset(y: 20)
        }
        .sensoryFeedback(.selection, trigger: mode)
        .accessibilityLabel(locked ? (mode == .video ? "Auf nur Ton umschalten" : "Auf Video umschalten") : "Ziel zum Einrasten")
    }
}

// Schrittleiste Aufnahme · Ergebnis · Verlauf (aktiv blau, erledigt grau).
struct StepBar: View {
    let step: Int
    var body: some View {
        HStack(spacing: 6) {
            ForEach(Array(["Aufnahme", "Ergebnis", "Verlauf"].enumerated()), id: \.offset) { i, t in
                if i > 0 { Capsule().fill(Color(white: 0.28)).frame(width: 14, height: 1.5) }
                HStack(spacing: 5) {
                    Circle().fill(i < step ? Theme.ink2 : i == step ? MealInk.kh : .clear)
                        .overlay { if i > step { Circle().strokeBorder(Theme.ink3, lineWidth: 1.5) } }
                        .background { if i == step { Circle().fill(MealInk.kh.opacity(0.25)).padding(-3) } }
                        .frame(width: 7, height: 7)
                    Text(t.uppercased()).foregroundStyle(i == step ? Theme.ink : i < step ? Theme.ink2 : Theme.ink3)
                }
            }
        }
        .font(Theme.mono(10, .semibold)).tracking(0.5)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Schritt \(step + 1) von 3")
    }
}

// Navigationszeile in Ergebnis und Verlauf: Zurück-Pfeil links, Schrittleiste mittig.
struct StepNav: View {
    let step: Int
    let back: () -> Void
    var body: some View {
        ZStack {
            StepBar(step: step)
            HStack {
                Button(action: back) { FolioIcon(icon: .back, size: 20, color: MealInk.kh).frame(width: 34, height: 34).contentShape(.rect) }
                    .buttonStyle(Press()).accessibilityLabel("Zurück")
                Spacer()
            }
        }
        .frame(height: 34)
    }
}

// Ganze Fläche über allem: Kamera (oder nur Ton) öffnet sich als Kreis aus dem Knopf. Knopf und Steuerung liegen darüber (RootView).
struct CaptureLayer: View {
    @Environment(Model.self) private var model
    let capture: Capture
    let from: CGPoint
    var locked = false
    @State private var open = false

    var body: some View {
        ZStack {
            Color.black
            CameraView(session: capture.session).opacity(video && capture.cameraReady ? 1 : 0)
            if video && !capture.cameraReady {
                // Das Mikro läuft schon, ARKit braucht einen Moment (shortcut: kein Vorwärmen beim Öffnen von „Jetzt“, das würde die Kamera dauernd einschalten).
                ZStack {
                    RadialGradient(colors: [Color(red: 0.114, green: 0.153, blue: 0.2), .black], center: UnitPoint(x: 0.5, y: 0.45), startRadius: 0, endRadius: 420)
                    HStack(spacing: 5) { FolioIcon(icon: .mic, size: 12, color: MealInk.micTint); Text("Mikro läuft · Kamera startet") }
                        .font(.system(size: 13)).foregroundStyle(Color(white: 0.82))
                }
                .transition(.opacity)
            }
            if !video { ton }
            VStack(spacing: 0) {
                VStack(spacing: 8) {
                    top
                    StepBar(step: 0).padding(.horizontal, 12).padding(.vertical, 6).background(.ultraThinMaterial, in: .rect(cornerRadius: 14))
                }
                .padding(.top, 58)
                if video { chips.padding(.top, 14) }
                Spacer()
                if video { said.padding(.horizontal, 14).padding(.bottom, 170) }
            }
        }
        .animation(.easeInOut(duration: 0.25), value: video)
        .animation(.easeInOut(duration: 0.3), value: capture.cameraReady)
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
                Circle().fill(Color(red: 1, green: 0.271, blue: 0.227)).frame(width: 8, height: 8)
                Text(String(format: "%d:%02d", s / 60, s % 60)).monospacedDigit()
                Text("·").opacity(0.5)
                if video { FolioIcon(icon: .code, size: 13, color: .white); FolioIcon(icon: .cam, size: 13, color: .white) }
                FolioIcon(icon: .mic, size: 13, color: .white)
                if locked { FolioIcon(icon: .lock, size: 13, color: MealInk.micTint) }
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

    // Nur Ton (Runde 4): aufgebaut wie die Videoaufnahme, statt Kamerabild ein Klangfeld im Nebel mit 56 Balken,
    // der Satz groß oben, erkannte Lebensmittel als Marken; Marke oben und Knopf unten bleiben gleich.
    private var ton: some View {
        ZStack(alignment: .top) {
            RadialGradient(colors: [Color(red: 0.122, green: 0.259, blue: 0.4), Color(red: 0.067, green: 0.086, blue: 0.11), Color(red: 0.043, green: 0.043, blue: 0.047)],
                           center: UnitPoint(x: 0.5, y: 1.05), startRadius: 0, endRadius: 700)
            Fog().padding(.top, 330)
            SoundBand(count: 56, height: 120, minHeight: 14, level: capture.listener.level).padding(.horizontal, 14).padding(.top, 330)
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 5) { FolioIcon(icon: .mic, size: 12, color: Color(white: 0.63)); Text("DU SAGST · KAMERA AUS").font(Theme.mono(10.5)).tracking(0.8) }
                    .foregroundStyle(Color(white: 0.63))
                SaidText(text: capture.listener.text, heard: model.meals.heard, size: 27)
                    .lineSpacing(4)
                    .frame(maxWidth: .infinity, minHeight: 140, alignment: .topLeading)
                    .padding(.top, 12)
                Spacer(minLength: 0).frame(height: 200)
                HeardChips(heard: model.meals.heard, empty: Assistant.onDevice ? "Lebensmittel erscheinen beim Sprechen" : "Lebensmittel erscheinen nach dem Loslassen")
            }
            .padding(.horizontal, 22).padding(.top, 112)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
