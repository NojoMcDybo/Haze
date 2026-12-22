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
// Runde 7: Audio-Sitzung und Engine starten und stoppen auf einer eigenen Warteschlange, der Pegel geht höchstens 30-mal je
// Sekunde an die Oberfläche, und beim Stoppen wartet Haze auf das letzte Ergebnis (bis 2,5 s).
// Runde 8: Das ganze Diktat bleibt erhalten. Vorher begann die Erkennung nach jeder Pause von vorn und Haze behielt nur den
// letzten Abschnitt (auch für die Zuordnung). Jetzt zuerst `SpeechTranscriber` (iOS 26, für lange Diktate, mit Zeitpunkten
// je Abschnitt); fehlt dessen Sprachmodell noch, lädt iOS es im Hintergrund und diesmal hängt die ältere Erkennung die
// Abschnitte aneinander. Die Zeitpunkte (Sekunden ab Start) legt die Auswertung über die Bilder der Aufnahme.
struct Said: Hashable {
    let text: String
    let start: Double
    let end: Double
}

@Observable
final class Listener: @unchecked Sendable {
    // Fertige Abschnitte und der, der gerade noch erkannt wird.
    private(set) var segments: [Said] = []
    private(set) var volatile = ""
    private(set) var level = 0.0
    private(set) var failed: String?
    // Wer erkennt („neu“ = SpeechTranscriber), fürs Protokoll der Auswertung.
    private(set) var engineName = ""
    var text: String { (segments.map(\.text) + [volatile]).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.joined(separator: " ") }
    // Aufrufe bei neuen Wörtern (Audio-Thread); die Aufnahme nimmt dann ein Bild dazu.
    @ObservationIgnored var onSpeech: (@Sendable () -> Void)?
    // Hostzeit des Starts; Abschnitte und Bilder zählen ab hier.
    @ObservationIgnored let origin = CACurrentMediaTime()
    @ObservationIgnored private let audio = AVAudioEngine()
    @ObservationIgnored private var request: SFSpeechAudioBufferRecognitionRequest?
    @ObservationIgnored private var task: SFSpeechRecognitionTask?
    @ObservationIgnored private var analyzer: SpeechAnalyzer?
    @ObservationIgnored private var input: AsyncStream<AnalyzerInput>.Continuation?
    @ObservationIgnored private var results: Task<Void, Never>?
    @ObservationIgnored private var volatileAt: Double?
    @ObservationIgnored private let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "de-DE"))
    @ObservationIgnored private let queue = DispatchQueue(label: "de.nojo.haze.audio", qos: .userInitiated)
    @ObservationIgnored private let lastBox = Once()
    @ObservationIgnored private let ending = Flag()
    @ObservationIgnored private var stopped = false

    static var allowed: Bool { Walk.on || SFSpeechRecognizer.authorizationStatus() == .authorized && AVAudioApplication.shared.recordPermission == .granted }

    static func ask() async -> Bool {
        let speech = await withCheckedContinuation { c in SFSpeechRecognizer.requestAuthorization { c.resume(returning: $0 == .authorized) } }
        let mic = await AVAudioApplication.requestRecordPermission()
        return speech && mic
    }

    var now: Double { CACurrentMediaTime() - origin }

    func start() {
        if Walk.on { Task { @MainActor in await self.rehearse() }; return }
        Task.detached(priority: .userInitiated) { [self] in
            let t = await Self.transcriber()
            var fmt: AVAudioFormat?
            if let t { fmt = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [t]) }
            var stream: AsyncStream<AnalyzerInput>?
            if let t, fmt != nil {
                let (s, c) = AsyncStream<AnalyzerInput>.makeStream()
                stream = s
                input = c
                analyzer = SpeechAnalyzer(modules: [t])
                results = Task { [weak self] in
                    do {
                        for try await r in t.results {
                            let s = String(r.text.characters), a = r.range.start.seconds, b = r.range.end.seconds, fin = r.isFinal
                            self?.onSpeech?()
                            await MainActor.run { self?.take(s, start: a, end: b, final: fin) }
                        }
                    } catch {}
                }
            }
            let ok = await withCheckedContinuation { (c: CheckedContinuation<Bool, Never>) in
                queue.async { [self] in
                    guard !stopped else { c.resume(returning: false); return }
                    do { try run(fmt: stream == nil ? nil : fmt); c.resume(returning: true) } catch {
                        DispatchQueue.main.async { self.failed = "Mikrofon startet nicht: \(error.localizedDescription)" }
                        c.resume(returning: false)
                    }
                }
            }
            let modern = stream != nil
            await MainActor.run { self.engineName = modern ? "Spracherkennung für lange Diktate (iOS 26)" : "Spracherkennung auf dem iPhone" }
            if ok, let stream, let analyzer { try? await analyzer.start(inputSequence: stream) }
        }
    }

    // Durchlauf im Simulator (Walk.swift): Beispielworte statt Mikro.
    @MainActor private func rehearse() async {
        for s in Walk.said {
            for w in s.split(separator: " ") {
                try? await Task.sleep(for: .milliseconds(110))
                if stopped { return }
                volatile += (volatile.isEmpty ? "" : " ") + w
                level = .random(in: 0.3...0.9)
                onSpeech?()
            }
            commit(volatile, until: now)
        }
    }

    // Neue Erkennung, wenn iOS sie hier anbietet und das deutsche Modell schon da ist; sonst lädt iOS es für das nächste Mal.
    private static func transcriber() async -> SpeechTranscriber? {
        guard SpeechTranscriber.isAvailable, let loc = await SpeechTranscriber.supportedLocale(equivalentTo: Locale(identifier: "de-DE")) else { return nil }
        let t = SpeechTranscriber(locale: loc, transcriptionOptions: [], reportingOptions: [.volatileResults], attributeOptions: [.audioTimeRange])
        let installed = await SpeechTranscriber.installedLocales
        guard installed.contains(where: { $0.identifier(.bcp47) == loc.identifier(.bcp47) }) else {
            Task.detached(priority: .background) {
                if let r = try? await AssetInventory.assetInstallationRequest(supporting: [t]) { try? await r.downloadAndInstall() }
            }
            return nil
        }
        return t
    }

    private func run(fmt: AVAudioFormat?) throws {
        let s = AVAudioSession.sharedInstance()
        try s.setCategory(.playAndRecord, mode: .measurement, options: [.duckOthers, .defaultToSpeaker])
        try s.setActive(true)
        let node = audio.inputNode, from = node.outputFormat(forBus: 0)
        let feed: (AVAudioPCMBuffer) -> Void
        if let fmt, let input, let conv = AVAudioConverter(from: from, to: fmt) {
            feed = { buf in if let out = Self.convert(buf, conv, fmt) { input.yield(AnalyzerInput(buffer: out)) } }
        } else {
            let req = SFSpeechAudioBufferRecognitionRequest()
            req.shouldReportPartialResults = true
            req.addsPunctuation = true
            // Auf dem Gerät, wenn möglich: das Gesagte verlässt das iPhone dann nicht.
            if recognizer?.supportsOnDeviceRecognition == true { req.requiresOnDeviceRecognition = true }
            request = req
            let done = lastBox, ending = ending
            task = recognizer?.recognitionTask(with: req) { [weak self] r, e in
                if let r {
                    let t = r.bestTranscription.formattedString, fin = r.isFinal
                    self?.onSpeech?()
                    DispatchQueue.main.async { self?.legacy(t, final: fin) }
                }
                if (r?.isFinal == true && ending.isSet) || e != nil { done.fire(nil) }
            }
            feed = { req.append($0) }
        }
        let meter = Meter()
        node.installTap(onBus: 0, bufferSize: 1024, format: from, block: Self.tap(feed, meter) { [weak self] v in
            DispatchQueue.main.async { self?.level = self.map { $0.level * 0.5 + v * 0.5 } ?? v }
        })
        audio.prepare()
        try audio.start()
    }

    // Abschnitt der neuen Erkennung: vorläufig ersetzt den vorläufigen, fertig kommt dazu.
    private func take(_ s: String, start: Double, end: Double, final: Bool) {
        if final {
            if !s.trimmingCharacters(in: .whitespaces).isEmpty { segments.append(Said(text: s, start: start, end: end)) }
            volatile = ""
        } else {
            volatile = s
        }
    }

    // Ältere Erkennung: Beginnt der Text nach einer Pause von vorn, ist der vorige Abschnitt fertig.
    private func legacy(_ s: String, final: Bool) {
        let t = now
        if !volatile.isEmpty, Self.restarted(volatile, s) { commit(volatile, until: t) }
        if volatile.isEmpty && !s.isEmpty { volatileAt = max(0, t - 0.6) }
        volatile = s
        if final { commit(s, until: t) }
    }

    private func commit(_ s: String, until t: Double) {
        if !s.trimmingCharacters(in: .whitespaces).isEmpty { segments.append(Said(text: s, start: volatileAt ?? max(0, t - 2), end: t)) }
        volatile = ""
        volatileAt = nil
    }

    // shortcut: neu begonnen, wenn das erste Wort ein anderes ist und der Text kürzer wurde oder schon mehrere Wörter hatte;
    // eine Korrektur ändert fast immer spätere Wörter. Reicht für Pausen, ersetzt keinen Abgleich der Zeitstempel.
    static func restarted(_ old: String, _ new: String) -> Bool {
        let a = old.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber }), b = new.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber })
        guard let fa = a.first, let fb = b.first, fa != fb else { return false }
        return b.count < a.count || a.count >= 2
    }

    private static func convert(_ buf: AVAudioPCMBuffer, _ conv: AVAudioConverter, _ fmt: AVAudioFormat) -> AVAudioPCMBuffer? {
        let cap = AVAudioFrameCount(Double(buf.frameLength) * fmt.sampleRate / buf.format.sampleRate + 64)
        guard let out = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: cap) else { return nil }
        var fed = false
        var err: NSError?
        let st = conv.convert(to: out, error: &err) { _, status in
            if fed { status.pointee = .noDataNow; return nil }
            fed = true
            status.pointee = .haveData
            return buf
        }
        return st == .error || out.frameLength == 0 ? nil : out
    }

    // Pegel je Puffer (~47 je Sekunde), weitergegeben höchstens alle 33 ms.
    private final class Meter: @unchecked Sendable { var at = 0.0 }

    private static func tap(_ feed: @escaping (AVAudioPCMBuffer) -> Void, _ meter: Meter, level: @escaping @Sendable (Double) -> Void) -> AVAudioNodeTapBlock {
        { buf, _ in
            feed(buf)
            let now = CACurrentMediaTime()
            guard now - meter.at >= 1.0 / 30, let ch = buf.floatChannelData?[0], buf.frameLength > 0 else { return }
            meter.at = now
            var sum: Float = 0
            for i in 0..<Int(buf.frameLength) { sum += ch[i] * ch[i] }
            // RMS in dB, −50 … −10 dB auf 0 … 1
            let db = 10 * log10(max(sum / Float(buf.frameLength), 1e-9))
            level(Double(min(1, max(0, (db + 50) / 40))))
        }
    }

    /// Hält an und wartet auf das letzte Ergebnis (höchstens 2,5 s). Liefert alle Abschnitte.
    func stop() async -> [Said] {
        ending.set()
        if Walk.on { stopped = true; return await MainActor.run { if !volatile.isEmpty { commit(volatile, until: now) }; return segments } }
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
            queue.async { [self] in
                stopped = true
                if audio.isRunning { audio.stop() }
                audio.inputNode.removeTap(onBus: 0)
                request?.endAudio()
                input?.finish()
                c.resume()
            }
        }
        if let analyzer {
            // Runde 8: nicht in einer Task-Gruppe warten (die wartet am Ende auf alle Teile, auch wenn die Erkennung nie fertig
            // meldet; so blieb die Auswertung stehen), sondern höchstens 2,5 s.
            let results = results, box = Once()
            Task {
                try? await analyzer.finalizeAndFinishThroughEndOfInput()
                await results?.value
                box.fire(nil)
            }
            _ = await box.wait(seconds: 2.5)
        } else if task != nil {
            _ = await lastBox.wait(seconds: 2.5)
        }
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
            queue.async { [self] in
                task?.cancel()
                task = nil; request = nil
                try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
                c.resume()
            }
        }
        results?.cancel()
        let t = now
        return await MainActor.run {
            if !volatile.trimmingCharacters(in: .whitespaces).isEmpty { commit(volatile, until: t) }
            level = 0
            return segments
        }
    }
}

final class Flag: @unchecked Sendable {
    private let lock = NSLock()
    private var on = false
    func set() { lock.lock(); on = true; lock.unlock() }
    var isSet: Bool { lock.lock(); defer { lock.unlock() }; return on }
    /// Setzt und sagt, ob man der Erste war.
    func claim() -> Bool { lock.lock(); defer { lock.unlock() }; if on { return false }; on = true; return true }
}

// Einmal erfüllbares Ergebnis mit Wartezeit; sicher aus beliebigen Threads.
final class Once: @unchecked Sendable {
    private let lock = NSLock()
    private var value: String??
    private var waiters: [CheckedContinuation<String?, Never>] = []

    func fire(_ v: String?) {
        lock.lock()
        guard value == nil else { lock.unlock(); return }
        value = .some(v)
        let w = waiters; waiters = []
        lock.unlock()
        for c in w { c.resume(returning: v) }
    }

    func wait(seconds: Double) async -> String? {
        Task { [weak self] in try? await Task.sleep(for: .seconds(seconds)); self?.fire(nil) }
        return await withCheckedContinuation { c in
            lock.lock()
            if let v = value { lock.unlock(); c.resume(returning: v); return }
            waiters.append(c)
            lock.unlock()
        }
    }
}

// Runde 7: ARKit liefert die Bilder auf eine eigene Warteschlange (vorher auf den Haupt-Thread, der dann mit SwiftUI um
// jedes Bild rang). Vision und JPEG laufen auf einer zweiten; höchstens zwei Aufträge gleichzeitig, damit ARKit seine
// Bildpuffer zurückbekommt (sonst stockt die Kamera). An die Oberfläche geht nur, was sich wirklich ändert.
@Observable
final class Capture: NSObject, ARSessionDelegate, @unchecked Sendable {
    enum Mode { case video, ton }
    var mode = Mode.video {
        didSet {
            guard mode != oldValue else { return }
            filming = mode == .video
            mode == .ton ? session.pause() : runAR(reset: false)
        }
    }
    static var allowed: Bool { Listener.allowed && (Walk.on || AVCaptureDevice.authorizationStatus(for: .video) == .authorized) }
    let started = Date.now
    let listener = Listener()
    @ObservationIgnored let session = ARSession()
    private(set) var plateCm: Double?
    // 32 Sektoren rund um den Teller; voll ist der Ring bei einem halben Kreis (90–180° schafft man in 5 s am Tisch).
    private(set) var progress = 0.0
    private(set) var found: [MealItem] = []
    // Barcodes, zu denen Open Food Facts nichts liefert (fürs Protokoll).
    private(set) var missed: [String] = []
    // Runde 10: gelesenes Nährwert-Etikett (NutritionLabel.swift) und der Barcode, der dazu im Bild war.
    private(set) var label: NutritionLabel?
    private(set) var labelCode: String?
    // Bilder mit Zeitpunkt (Sekunden ab Start, wie die Abschnitte des Diktats); `spoken` = beim Sprechen aufgenommen.
    struct Shot { let jpg: Data, t: Double, spoken: Bool }
    private(set) var shots: [Shot] = []
    private(set) var plateEvents = 0
    // Runde 10, Ring wie bei der Face-ID-Einrichtung: 32 Punkte des Tellerrands im Bild (leer, solange kein Teller oder er nicht
    // im Bild ist) und die schon gefilmten Seiten (Sektor i = Punkt i, die Seite, die der Kamera damals zugewandt war).
    private(set) var ring: [CGPoint] = []
    private(set) var sectors = Set<Int>()
    // Kleines Bild vom Moment des Sprechens: Vorschaubild der Marke für Gesagtes.
    private(set) var thumb: CGImage?
    // Erstes Kamerabild da: bis dahin „Mikro läuft · Kamera startet“.
    private(set) var cameraReady = false
    @ObservationIgnored var lookup: ((String) async -> Food?)?
    // Ab hier nur auf `arQueue` (Zustand der Bildauswertung).
    @ObservationIgnored private var filming = true
    @ObservationIgnored private var sawFrame = false
    @ObservationIgnored private var covered = Set<Int>()
    @ObservationIgnored private var codes = Set<String>()
    @ObservationIgnored private var center: simd_float3?
    @ObservationIgnored private var samples: [Double] = []
    @ObservationIgnored private var visionAt = Date.distantPast
    @ObservationIgnored private var keyAt = Date.distantPast
    @ObservationIgnored private var busy = false
    @ObservationIgnored private var jobs = 0
    @ObservationIgnored private var kept = 0
    @ObservationIgnored private var measured = false
    @ObservationIgnored private var speechAt = 0.0
    @ObservationIgnored private var textAt = Date.distantPast
    @ObservationIgnored private var reading = false
    @ObservationIgnored private var readings: [NutritionLabel] = []
    @ObservationIgnored private var labelDone = false
    @ObservationIgnored private var lastCode: String?
    @ObservationIgnored private let textQueue = DispatchQueue(label: "de.nojo.haze.label", qos: .utility)
    @ObservationIgnored private var spokenAt = -10.0
    @ObservationIgnored private var viewport = CGSize.zero
    @ObservationIgnored private var radius: Float = 0.12
    @ObservationIgnored private var ringAt = 0.0
    @ObservationIgnored private var thumbAt = 0.0
    @ObservationIgnored private let arQueue = DispatchQueue(label: "de.nojo.haze.ar", qos: .userInteractive)
    @ObservationIgnored private let work = DispatchQueue(label: "de.nojo.haze.capture", qos: .userInitiated)
    @ObservationIgnored private let ci = CIContext()
    // Runde 8: mehr Bilder, damit auch spät Gezeigtes dabei ist; die Auswertung wählt daraus die passenden (Assistant.pick).
    static let maxKeyframes = 24

    // video: false beim Diktat über das Mikro rechts, dann startet ARKit gar nicht.
    func start(video: Bool = true) {
        // Neue Wörter: beim nächsten Kamerabild eines dazunehmen (zeigt meist, wovon gerade die Rede ist).
        let q = arQueue
        listener.onSpeech = { [weak self] in q.async { self?.speechAt = CACurrentMediaTime() } }
        listener.start()
        filming = mode == .video
        session.delegateQueue = arQueue
        session.delegate = self
        // Mikro läuft schon; ARKit braucht einen Moment und kommt danach.
        if video { DispatchQueue.main.async { self.runAR(reset: true) } }
    }

    func setViewport(_ s: CGSize) { arQueue.async { self.viewport = s } }

    private func runAR(reset: Bool) {
        if Walk.on { rehearse(); return }
        let c = ARWorldTrackingConfiguration()
        c.planeDetection = [.horizontal]
        session.run(c, options: reset ? [.resetTracking, .removeExistingAnchors] : [])
    }

    // Durchlauf im Simulator: Teller, Ring und Barcode, als hätte die Kamera sie gefunden.
    private func rehearse() {
        guard !cameraReady else { return }
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(500))
            cameraReady = true
            plateCm = 26
            plateEvents = 1
            ring = (0..<32).map { let a = Double($0) / 16 * .pi; return CGPoint(x: 195 + 120 * cos(a), y: 420 + 70 * sin(a)) }
            found = [Walk.scanned]
            for s in 0..<16 { try? await Task.sleep(for: .milliseconds(150)); sectors.insert(s); progress = Double(s + 1) / 16 }
        }
    }

    func stop() async -> [Said] {
        session.pause()
        return await listener.stop()
    }

    func session(_ session: ARSession, didUpdate frame: ARFrame) {
        if !sawFrame { sawFrame = true; DispatchQueue.main.async { self.cameraReady = true } }
        guard filming else { return }
        let host = CACurrentMediaTime()
        if speechAt > spokenAt + 0.9, host - speechAt < 0.5, kept < Self.maxKeyframes - 6 {
            spokenAt = host
            keyframe(frame.capturedImage, spoken: true)
        }
        if host - speechAt < 0.5, host - thumbAt > 0.7, jobs < 2 {
            thumbAt = host
            jobs += 1
            let buf = frame.capturedImage
            work.async { [weak self] in
                guard let self else { return }
                let img = CIImage(cvPixelBuffer: buf).oriented(.right)
                let s = 120 / max(img.extent.width, img.extent.height)
                let cg = self.ci.createCGImage(img.transformed(by: CGAffineTransform(scaleX: s, y: s)), from: img.extent.applying(CGAffineTransform(scaleX: s, y: s)))
                self.arQueue.async { self.jobs -= 1 }
                DispatchQueue.main.async { if let cg { self.thumb = cg } }
            }
        }
        let cam = frame.camera.transform.columns.3
        var tracking = false
        if case .normal = frame.camera.trackingState { tracking = true }
        if let c = center, tracking {
            let v = simd_float3(cam.x, cam.y, cam.z) - c
            let a = atan2(Double(v.z), Double(v.x)), s = Int(((a + .pi) / (2 * .pi) * 32).rounded(.down)) % 32
            if v.y > 0.08, !covered.contains(s) {
                covered.insert(s)
                let p = min(1, Double(covered.count) / 16), cov = covered
                DispatchQueue.main.async { self.progress = p; self.sectors = cov }
                keyframe(frame.capturedImage)
            }
            // Tellerrand ins Bild projizieren (20-mal je Sekunde); liegt ein Punkt hinter der Kamera, verschwindet der Ring.
            if host - ringAt > 0.05, viewport.width > 0 {
                ringAt = host
                let inv = frame.camera.transform.inverse
                var pts: [CGPoint] = []
                for i in 0..<32 {
                    let a = (Double(i) + 0.5) / 32 * 2 * .pi - .pi
                    let w = c + simd_float3(Float(cos(a)) * radius, 0, Float(sin(a)) * radius)
                    guard (inv * simd_float4(w, 1)).z < -0.05 else { pts = []; break }
                    pts.append(frame.camera.projectPoint(w, orientation: .portrait, viewportSize: viewport))
                }
                DispatchQueue.main.async { self.ring = pts }
            }
        } else if center == nil, Date.now.timeIntervalSince(started) > 2, Date.now.timeIntervalSince(keyAt) > 0.8 {
            // Kein Teller gefunden: trotzdem ein paar Bilder fürs Modell.
            keyframe(frame.capturedImage)
        }
        // Etikett: höchstens einmal je Sekunde Texterkennung auf eigener Warteschlange, bis eines sicher gelesen ist.
        if !labelDone, !reading, Date.now.timeIntervalSince(textAt) > 1.0 {
            reading = true
            textAt = .now
            let buf = frame.capturedImage
            textQueue.async { [weak self] in
                let l = NutritionLabel.read(buf)
                self?.arQueue.async { self?.reading = false; if let l { self?.take(l) } }
            }
        }
        guard !busy, jobs < 2, Date.now.timeIntervalSince(visionAt) > 0.4 else { return }
        busy = true
        jobs += 1
        visionAt = .now
        let buf = frame.capturedImage
        work.async { [weak self] in
            let r = Self.detect(buf)
            self?.arQueue.async { self?.busy = false; self?.jobs -= 1; self?.handle(r) }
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
        if let c = r.codes.last { lastCode = c }
        for code in r.codes where !codes.contains(code) {
            codes.insert(code)
            Task { @MainActor in
                guard let food = await lookup?(code) else { missed.append(code); return }
                found.append(MealItem(name: food.name, suche: food.name, menge: food.pack ?? 100, einheit: food.unit == "ml" ? "ml" : "g", src: "barcode", food: food, ean: code))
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
        let m = samples.sorted()[samples.count / 2], cm = (m * 100).rounded()
        radius = Float(m / 2)
        if !measured { measured = true; center = p(b.midX, b.midY); keyframe(frame.capturedImage); DispatchQueue.main.async { self.plateEvents += 1 } }
        DispatchQueue.main.async { if self.plateCm != cm { self.plateCm = cm } }
    }

    // Kontrollrechnung bestanden, oder zweimal dasselbe gelesen (wenn der Brennwert nicht lesbar war).
    private func take(_ l: NutritionLabel) {
        guard !labelDone else { return }
        let ok = l.checked || readings.contains { abs($0.kh - l.kh) < 0.6 && abs($0.f - l.f) < 0.6 && abs($0.ew - l.ew) < 0.6 }
        readings.append(l)
        guard ok else { return }
        labelDone = true
        let code = codes.count == 1 ? codes.first : lastCode
        DispatchQueue.main.async { self.label = l; self.labelCode = code }
    }

    // Scharfes Hochformat-Bild, lange Seite 1000 px, als JPEG ohne Metadaten (CIImage aus dem Kamerapuffer hat kein EXIF/GPS).
    // Läuft gerade schon ein Auftrag mehr, fällt das Bild weg (der nächste Sektor bringt ein neues).
    private func keyframe(_ buf: CVPixelBuffer, spoken: Bool = false) {
        guard kept < Self.maxKeyframes, jobs < 2 else { return }
        let t = listener.now
        keyAt = .now
        kept += 1
        jobs += 1
        let img = CIImage(cvPixelBuffer: buf).oriented(.right)
        work.async { [weak self] in
            guard let self else { return }
            let s = 1000 / max(img.extent.width, img.extent.height)
            let small = img.transformed(by: CGAffineTransform(scaleX: s, y: s))
            let jpg = CGColorSpace(name: CGColorSpace.sRGB).flatMap {
                self.ci.jpegRepresentation(of: small, colorSpace: $0, options: [kCGImageDestinationLossyCompressionQuality as CIImageRepresentationOption: 0.7])
            }
            self.arQueue.async {
                self.jobs -= 1
                guard let jpg else { self.kept -= 1; return }
                DispatchQueue.main.async { if self.shots.count < Self.maxKeyframes { self.shots.append(Shot(jpg: jpg, t: t, spoken: spoken)) } }
            }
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
    // Pegel direkt vom Listener, gelesen nur im Zeitstrahl: so zeichnet nur der Knopf neu, nicht die ganze Leiste.
    var listener: Listener?
    var progress = 0.0

    var body: some View {
        let live = phase == .live, core = live ? size * 0.34 : size * 0.6
        TimelineView(.animation(minimumInterval: 1 / 30, paused: !live)) { tl in
            let seed = tl.date.timeIntervalSinceReferenceDate * 7, level = live ? listener?.level ?? 0 : 0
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
                    // Ruhend ohne dunkle Kapsel (Runde 7): Balken in der Textfarbe, damit sie auch im hellen Modus zu sehen sind.
                    ctx.stroke(p, with: .color(Double(i) / 40 < progress ? Tone.range : phase == .idle ? Theme.ink2 : .white.opacity(0.7)), style: StrokeStyle(lineWidth: size * 0.032, lineCap: .round))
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
    var listener: Listener?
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
        RecButton(size: holding ? 100 : 76, phase: phase, listener: listener, progress: progress)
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
    @State private var thumbs: [String: CGImage] = [:]
    @State private var plateAt: Date?
    @AppStorage("captureIntroSeen") private var introSeen = false

    var body: some View {
        ZStack {
            Color.black
            CameraView(session: capture.session).opacity(video && capture.cameraReady ? 1 : 0)
            if video { PlateRing(points: capture.ring, covered: capture.sectors, full: capture.progress >= 1).allowsHitTesting(false) }
            if video && !capture.cameraReady {
                // Das Mikro läuft schon, ARKit braucht einen Moment (shortcut: kein Vorwärmen beim Öffnen von „Jetzt“, das würde die Kamera dauernd einschalten).
                ZStack {
                    RadialGradient(colors: [Color(red: 0.114, green: 0.153, blue: 0.2), .black], center: UnitPoint(x: 0.5, y: 0.45), startRadius: 0, endRadius: 420)
                    HStack(spacing: 5) { FolioIcon(icon: .mic, size: 12, color: MealInk.micTint); Text("Mikro läuft · Kamera startet") }
                        .font(.system(size: 13)).foregroundStyle(Color(white: 0.82))
                }
                .transition(.opacity)
            }
            if video && capture.cameraReady {
                LinearGradient(colors: [.black.opacity(0), .black.opacity(0.6)], startPoint: .top, endPoint: .bottom)
                    .frame(height: 280).frame(maxHeight: .infinity, alignment: .bottom).allowsHitTesting(false)
            }
            if !video { ton }
            VStack(spacing: 0) {
                VStack(spacing: 8) {
                    top
                    StepBar(step: 0).padding(.horizontal, 12).padding(.vertical, 6).background(CaptureLayer.glass, in: .rect(cornerRadius: 14))
                }
                .padding(.top, 58)
                if video { chips.padding(.top, 14) }
                Spacer()
                // Feste Knopfzone unten (Runde 7): gehaltener Knopf 100 pt plus Hinweis reichen bis ~190 pt über den Rand,
                // die Zeile endet 16 pt über der Zone (vorher 170 pt, beide überschnitten sich).
                if video { hint.padding(.bottom, 10) }
                if video { said.padding(.horizontal, 14).padding(.bottom, CaptureLayer.zone + 16) }
            }
        }
        .animation(.easeInOut(duration: 0.25), value: video)
        .animation(.easeInOut(duration: 0.3), value: capture.cameraReady)
        .environment(\.colorScheme, .dark)
        .ignoresSafeArea()
        // from in globalen Punkten; die Fläche deckt den ganzen Bildschirm, also gleiche Koordinaten.
        .mask {
            Circle().frame(width: open ? 2400 : 1, height: open ? 2400 : 1).position(from).ignoresSafeArea()
        }
        .onAppear { withAnimation(.spring(duration: 0.45, bounce: 0)) { open = true } }
        .onGeometryChange(for: CGSize.self) { $0.size } action: { capture.setViewport($0) }
        // Teller gefunden: mittlerer Stoß; jede neue Seite ein leichter Tick; Ring voll: Erfolg (Runde 10).
        .sensoryFeedback(.impact(weight: .medium), trigger: capture.plateEvents)
        .sensoryFeedback(.impact(weight: .light, intensity: 0.7), trigger: capture.sectors.count)
        .sensoryFeedback(.success, trigger: capture.progress >= 1)
        .onChange(of: capture.plateEvents) { _, _ in plateAt = .now }
        // Runde 10: auch beim Filmen live zuordnen, für die Marken des Gesagten (mit Bild vom Moment des Sprechens).
        .onChange(of: capture.listener.text) { _, t in model.meals.hear(t) }
        .onChange(of: model.meals.heard) { _, h in
            for x in h where thumbs[x.name] == nil { if let t = capture.thumb { thumbs[x.name] = t } }
        }
        .onDisappear { if Date.now.timeIntervalSince(capture.started) > 3 { introSeen = true } }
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
            .background(CaptureLayer.glass, in: .rect(cornerRadius: 12))
        }
    }

    private var video: Bool { capture.mode == .video }
    static let zone: CGFloat = 200
    // Dunkel genug für weiße Schrift, auch wenn die Kamera auf einen hellen Tisch zeigt.
    static let glass = Color(white: 0.08).opacity(0.74)

    private var chips: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(capture.found) { i in
                chip(.code, i.name, "\(Int(i.menge)) \(i.einheit) · Open Food Facts")
            }
            if let d = capture.plateCm { chip(.plate, "Teller", "Ø \(Int(d)) cm · gemessen") }
            if let l = capture.label { chip(.check, "Etikett erkannt", "\(l.kh.whole) g KH / 100 \(l.ml ? "ml" : "g")") }
            ForEach(model.meals.heard.suffix(5), id: \.name) { h in heardChip(h) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 18)
        .animation(Theme.spring, value: capture.found.count)
        .animation(Theme.spring, value: capture.plateCm != nil)
        .animation(Theme.spring, value: capture.label != nil)
        .animation(Theme.spring, value: model.meals.heard)
    }

    // Gesagtes als Marke: Bild vom Moment des Sprechens, Name, Menge (orange „Menge?“, wenn keine genannt wurde).
    private func heardChip(_ h: Heard) -> some View {
        HStack(spacing: 7) {
            if let t = thumbs[h.name] {
                Image(decorative: t, scale: 1).resizable().scaledToFill().frame(width: 22, height: 22).clipShape(.rect(cornerRadius: 6))
            } else {
                FolioIcon(icon: .mic, size: 14, color: .white)
            }
            Text(h.name).font(.system(size: 12.5, weight: .semibold)).lineLimit(1)
            Text(h.label).font(Theme.mono(11.5)).foregroundStyle(h.stated ? Color(white: 0.63) : Self.ask).lineLimit(1)
        }
        .foregroundStyle(.white)
        .padding(.leading, thumbs[h.name] == nil ? 10 : 5).padding(.trailing, 10).padding(.vertical, 5)
        .background(CaptureLayer.glass, in: .rect(cornerRadius: 12))
        .transition(.scale(scale: 0.9).combined(with: .opacity))
    }

    static let ask = Color(red: 1, green: 0.62, blue: 0.04)

    // Höchstens ein Hinweis, nur wenn etwas fehlt: beim allerersten Mal das Prinzip, sonst „Wie viel?“ oder „herumschwenken“.
    private var hint: some View {
        TimelineView(.periodic(from: capture.started, by: 0.5)) { tl in
            let t = tl.date.timeIntervalSince(capture.started)
            let text: (String, String?)? =
                !introSeen && t < 6 ? ("Zeig, was du isst, und sag, wie viel", "Teller: langsam herumschwenken · Packung: Code ins Bild")
                : model.meals.heard.contains(where: { !$0.stated }) ? ("Wie viel? Einfach dazusagen", nil)
                : plateAt.map { tl.date.timeIntervalSince($0) > 2.5 } == true && capture.progress < 0.15 ? ("Langsam um den Teller schwenken", nil)
                : nil
            VStack(spacing: 3) {
                if let text {
                    Text(text.0).font(.system(size: 13.5, weight: .semibold))
                    if let sub = text.1 { Text(sub).font(.system(size: 11.5)).foregroundStyle(Color(white: 0.7)) }
                }
            }
            .multilineTextAlignment(.center)
            .foregroundStyle(.white)
            .padding(.horizontal, text == nil ? 0 : 12).padding(.vertical, text == nil ? 0 : 7)
            .background(CaptureLayer.glass.opacity(text == nil ? 0 : 1), in: .rect(cornerRadius: 12))
            .animation(Theme.spring, value: text?.0)
        }
    }

    private func chip(_ icon: Folio, _ title: String, _ sub: String) -> some View {
        HStack(spacing: 6) {
            FolioIcon(icon: icon, size: 14, color: .white)
            Text(title).font(.system(size: 12.5, weight: .semibold)).lineLimit(1)
            Text(sub).font(Theme.mono(11.5)).foregroundStyle(Color(white: 0.63)).lineLimit(1)
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 10).padding(.vertical, 6)
        .background(CaptureLayer.glass, in: .rect(cornerRadius: 12))
        .transition(.scale(scale: 0.9).combined(with: .opacity))
    }

    private var said: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 5) { FolioIcon(icon: .mic, size: 12, color: Color(white: 0.63)); Text("DU SAGST").font(Theme.mono(10.5)).tracking(0.8) }
                .foregroundStyle(Color(white: 0.63))
            // Höchstens drei Zeilen; wird es mehr, wird die Schrift kleiner (Runde 8: das ganze Diktat bleibt lesbar), erst danach fallen ältere Wörter oben weg.
            Text(capture.listener.failed ?? (capture.listener.text.isEmpty ? "…" : capture.listener.text))
                .font(.system(size: 17, weight: .medium)).foregroundStyle(capture.listener.failed != nil ? Theme.high : capture.listener.text.isEmpty ? Color(white: 0.49) : .white)
                .lineLimit(3).minimumScaleFactor(0.62).truncationMode(.head).frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 16).padding(.vertical, 13)
        .background(CaptureLayer.glass, in: .rect(cornerRadius: 24))
    }

    // Nur Ton (Runde 4): aufgebaut wie die Videoaufnahme, statt Kamerabild ein Klangfeld im Nebel mit 56 Balken,
    // der Satz groß oben, erkannte Lebensmittel als Marken; Marke oben und Knopf unten bleiben gleich.
    private var ton: some View {
        ZStack(alignment: .top) {
            RadialGradient(colors: [Color(red: 0.122, green: 0.259, blue: 0.4), Color(red: 0.067, green: 0.086, blue: 0.11), Color(red: 0.043, green: 0.043, blue: 0.047)],
                           center: UnitPoint(x: 0.5, y: 1.05), startRadius: 0, endRadius: 700)
            Fog().padding(.top, 330)
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 5) { FolioIcon(icon: .mic, size: 12, color: Color(white: 0.63)); Text("DU SAGST · KAMERA AUS").font(Theme.mono(10.5)).tracking(0.8) }
                    .foregroundStyle(Color(white: 0.63))
                SaidText(text: capture.listener.text, heard: model.meals.heard, size: 27)
                    .lineSpacing(4)
                    .lineLimit(7).minimumScaleFactor(0.5).truncationMode(.head)
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                    .padding(.top, 12)
                // Untereinander statt übereinander: Satz, Klangband, Marken; alles endet über der Knopfzone.
                SoundBand(count: 56, height: 84, minHeight: 14, listener: capture.listener).padding(.horizontal, -8).padding(.top, 14)
                Spacer(minLength: 10)
                HeardChips(heard: model.meals.heard, empty: Assistant.onDevice ? "Lebensmittel erscheinen beim Sprechen" : "Lebensmittel erscheinen nach dem Loslassen",
                           searching: model.meals.listening)
            }
            .padding(.horizontal, 22).padding(.top, 134).padding(.bottom, CaptureLayer.zone)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// Ring um den Teller (Runde 10, nach der Face-ID-Einrichtung): 64 Striche quer zum Tellerrand. Wo schon gefilmt ist, werden sie
// länger und blau; ist der Ring voll (ein halber Kreis genügt, wie progress), werden alle grün.
struct PlateRing: View {
    let points: [CGPoint]
    let covered: Set<Int>
    let full: Bool

    var body: some View {
        Canvas { ctx, _ in
            guard points.count == 32 else { return }
            let c = CGPoint(x: points.map(\.x).reduce(0, +) / 32, y: points.map(\.y).reduce(0, +) / 32)
            for k in 0..<64 {
                let i = k / 2, a = points[i], b = points[(i + 1) % 32]
                let p = k % 2 == 0 ? a : CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2)
                let dx = p.x - c.x, dy = p.y - c.y, len = max(1, (dx * dx + dy * dy).squareRoot())
                let on = covered.contains(i) || (k % 2 == 1 && covered.contains((i + 1) % 32))
                let inner: CGFloat = 8, outer: CGFloat = full ? 20 : on ? 22 : 12
                var path = Path()
                path.move(to: CGPoint(x: p.x + dx / len * inner, y: p.y + dy / len * inner))
                path.addLine(to: CGPoint(x: p.x + dx / len * outer, y: p.y + dy / len * outer))
                let color: Color = full ? Color(red: 0.2, green: 0.84, blue: 0.4) : on ? Tone.range : .white.opacity(0.55)
                ctx.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
            }
        }
        .ignoresSafeArea()
        .opacity(points.isEmpty ? 0 : 1)
        .animation(.easeOut(duration: 0.2), value: points.isEmpty)
    }
}
