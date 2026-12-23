import XCTest

// Spielt die Wege der App im Simulator durch (simulierte Daten, keine Konten) und legt zu jedem Schritt ein Bild ab. Die Bilder und
// ein Video lädt der CI-Job „Durchlauf“ als Artefakt hoch. Dazu prüft Apples Bedienungshilfen-Prüfung auf abgeschnittenen Text.
// Aufnahme und Diktat laufen mit Beispielworten (Haze/Walk.swift); Kamera, Mikro und Haptik bleiben eine Sache fürs iPhone.
final class Durchlauf: XCTestCase {
    private var app = XCUIApplication()
    private var n = 0

    override func setUp() {
        continueAfterFailure = true
        app = XCUIApplication()
    }

    private func launch(_ extra: [String] = []) {
        let theme = ProcessInfo.processInfo.environment["HAZE_THEME"] ?? "dark"
        app.launchArguments = ["-simulate", "YES", "-walk", "YES", "-theme", theme, "-AppleLanguages", "(de)", "-AppleLocale", "de_DE"] + extra
        app.launch()
        XCTAssertTrue(app.staticTexts["DAZU"].waitForExistence(timeout: 60), "Jetzt-Seite lädt nicht")
        wait(3)
    }

    private func wait(_ s: Double) { Thread.sleep(forTimeInterval: s) }

    private func shot(_ name: String) {
        n += 1
        let a = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        a.name = String(format: "%@-%02d-%@", self.name.components(separatedBy: " ").last!.dropLast().description, n, name)
        a.lifetime = .keepAlways
        add(a)
    }

    // Abgeschnittener Text, zu kleine Trefferflächen: als Text ans Ergebnis, bricht nichts ab.
    private func audit(_ name: String) {
        var out: [String] = []
        try? app.performAccessibilityAudit(for: [.textClipped, .hitRegion, .elementDetection]) { i in
            out.append("\(i.auditType.rawValue) | \(i.compactDescription) | \(i.element?.label ?? "?") | \(i.element?.frame.debugDescription ?? "")")
            return true
        }
        let a = XCTAttachment(string: out.joined(separator: "\n"))
        a.name = "\(name)-pruefung.txt"
        a.lifetime = .keepAlways
        add(a)
    }

    private func at(_ x: CGFloat, _ y: CGFloat) -> XCUICoordinate { app.coordinate(withNormalizedOffset: CGVector(dx: x, dy: y)) }
    // Auf die Abdunklung über dem Blatt, unterhalb der Statusleiste (die schluckt Tipps). Volle Blätter schließt der Griff.
    private func closeSheet() {
        at(0.4, small ? 0.06 : 0.11).tap(); wait(0.8)
        let grip = app.buttons["Schließen"].firstMatch
        if grip.exists { grip.tap(); wait(0.8) }
        XCTAssertFalse(grip.exists, "Blatt schließt nicht")
    }
    // Zu hohe Blätter schieben ihren Griff aus dem Bild.
    private func fits() { XCTAssertGreaterThan(app.buttons["Schließen"].firstMatch.frame.minY, 10, "Blatt höher als der Bildschirm") }
    private func button(_ start: String) -> XCUIElement { app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", start)).firstMatch }
    private func any(_ start: String) -> XCUIElement { app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", start)).firstMatch }

    // Mitte von Aufnahmeknopf und Mikro (MealRecorder): die beiden sind Gesten, keine Knöpfe.
    private var record: XCUICoordinate { at(0.5, 1).withOffset(CGVector(dx: -32, dy: small ? -115 : -135)) }
    private var mic: XCUICoordinate { at(0.5, 1).withOffset(CGVector(dx: 51, dy: small ? -115 : -135)) }
    private var small: Bool { app.frame.height < 700 }

    private func scrollTo(_ e: XCUIElement) {
        for _ in 0..<8 where !(e.exists && e.frame.midY < app.frame.height * 0.72 && e.frame.midY > 80) {
            at(0.9, 0.62).press(forDuration: 0.05, thenDragTo: at(0.9, 0.35))
        }
    }

    func testJetzt() {
        launch()
        shot("jetzt"); audit("jetzt")
        for h in ["6", "12", "24", "3"] { button(h).tap(); wait(0.9); shot("std-\(h)") }
        let chart = any("Verlauf der letzten")
        if chart.exists {
            chart.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.4)).tap(); wait(0.5); shot("wert-angetippt")
            chart.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.4)).tap()
            chart.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.5)).press(forDuration: 0.02, thenDragTo: chart.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.5)))
            wait(1); shot("zurueckgewischt")
        }
        at(0.9, 0.7).press(forDuration: 0.05, thenDragTo: at(0.9, 0.2)); wait(0.8); shot("gescrollt")
        app.swipeUp(); wait(0.8); shot("ganz-unten"); audit("ganz-unten")
        for (i, f) in ["Pumpe", "Insulin aktiv", "Control-IQ", "Belastung", "Erholung"].enumerated() { row(i, f) }
    }

    func testPumpenVerbindung() {
        launch()
        row(0, "Verbindung zur Pumpe, 1 Ausfall")
        app.terminate()
        launch(["-pumpLost", "YES"])
        XCTAssertTrue(any("Pumpe nicht verbunden seit").exists, "Warnung auf „Jetzt“ fehlt")
        shot("getrennt")
        row(1, "Verbindung zur Pumpe, seit")
    }

    // Ohne Prüfung außer auf dem SE: auf 16 und 16e verlor sie hier viermal die Verbindung zu Apples Testdienst („testmanagerd“).
    func testBasalbedarf() {
        launch()
        row(5, "Basalbedarf heute", check: small)
    }

    // Größte Systemschrift ohne Bedienungshilfen-Größen: Seiten und Blätter müssen lesbar bleiben, auf- und zugehen.
    func testGrosseSchrift() {
        launch(["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryXXXL"])
        shot("jetzt")
        for (i, f) in ["Pumpe", "Control-IQ", "Belastung", "Erholung", "Basalbedarf heute"].enumerated() { row(i, f, check: false) }
        for _ in 0..<4 where !app.buttons["Einstellungen"].exists { app.swipeDown(); wait(0.6) }
        app.buttons["Einstellungen"].tap(); wait(1.2); shot("einstellungen"); closeSheet()
        app.buttons["Auswertung"].tap(); wait(6); shot("auswertung")
        app.buttons["Körper"].tap(); wait(5); shot("koerper")
    }

    private func row(_ i: Int, _ f: String, check: Bool = true) {
        let b = button(f)
        scrollTo(b)
        guard b.exists else { return XCTFail("Zeile fehlt: \(f)") }
        b.tap(); wait(1.2); shot("blatt-\(i)-\(f)")
        if check { audit("blatt-\(f)") }
        closeSheet()
    }

    // Situationen im Verlauf: halten („Was war hier?“) und Zeichen antippen, Karte, Thema und zurück.
    func testMomente() {
        launch()
        button("24").tap(); wait(1.2)
        let chart = any("Verlauf der letzten"), ask = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Was war hier?'")).firstMatch
        guard chart.waitForExistence(timeout: 5) else { return XCTFail("Verlauf fehlt") }
        var found = 0
        for x in stride(from: 0.06, through: 0.86, by: 0.05) where found < 3 {
            chart.coordinate(withNormalizedOffset: CGVector(dx: x, dy: 0.35)).press(forDuration: 0.5); wait(0.4)
            guard ask.exists else { continue }
            found += 1
            shot("gehalten-\(found)"); ask.tap(); wait(1.4); shot("moment-\(found)"); audit("moment-\(found)")
            let more = button("Mehr dazu")
            if more.exists {
                button("Andere Gründe").tap(); wait(0.8); shot("andere-\(found)")
                if more.isHittable { more.tap(); wait(1); shot("thema-\(found)"); audit("thema-\(found)")
                    at(0.5, 0.85).press(forDuration: 0.05, thenDragTo: at(0.5, 0.25)); wait(0.8); shot("thema-\(found)-unten")
                }
            }
            closeSheet()
        }
        XCTAssertGreaterThan(found, 0, "Kein Moment beim Halten gefunden")
        // Zeichen im Verlauf antippen: Raster, weil die Lage vom Tag abhängt (Trefferkreis 24 pt).
        let opened = any("Mögliche Erklärung")
        search: for y in stride(from: 0.08, through: 0.72, by: 0.13) {
            for x in stride(from: 0.06, through: 0.88, by: 0.1) {
                chart.coordinate(withNormalizedOffset: CGVector(dx: x, dy: y)).tap()
                if opened.waitForExistence(timeout: 0.4) { break search }
            }
        }
        guard opened.exists else { return XCTFail("Kein Zeichen antippbar") }
        wait(1); shot("zeichen-angetippt")
        let all = button("Alle Themen")
        scrollTo(all)
        guard all.exists else { return XCTFail("Zeile „Alle Themen“ fehlt") }
        all.tap(); wait(1); shot("alle-themen")
        // Jedes Thema einmal, damit Kurven, Nummern und lange Namen in der Zeitwahl geprüft sind.
        for (i, t) in ["Traubenzucker statt Donut", "Aufstehen", "Pizza und Spätes", "Kraft und Sprint", "Erst Insulin, dann essen", "Alter Katheter"].enumerated() {
            let b = button(t)
            scrollTo(b)
            guard b.exists else { XCTFail("Thema fehlt: \(t)"); continue }
            b.tap(); wait(1); shot("liste-\(i)"); audit("liste-\(i)")
            app.buttons["Zurück"].firstMatch.tap(); wait(0.6)
        }
    }

    func testMahlzeitZeilen() {
        launch()
        let row = app.buttons.matching(NSPredicate(format: "label CONTAINS 'KH ' AND label CONTAINS ' g'")).firstMatch
        scrollTo(row)
        guard row.exists else { return XCTFail("Keine Mahlzeit in den simulierten Daten") }
        row.tap(); wait(1.5); shot("verlauf"); fits(); audit("verlauf")
        for h in ["2", "4"] { button(h).tap(); wait(1); shot("verlauf-\(h)h") }
        button("Fertig").tap(); wait(0.8); shot("zurueck")
    }

    func testAuswertung() {
        launch()
        app.buttons["Auswertung"].tap(); wait(6); shot("auswertung"); audit("auswertung")
        for t in ["30 Tage", "90 Tage", "14 Tage"] { app.buttons[t].tap(); wait(4); shot("tage-\(t)") }
        for (i, f) in ["Tagesprofil", "Nächte", "Training", "Bewegung im Alltag", "Katheter", "Wochen und Monate", "Was sich wiederholt", "Schlaf und Tag", "Auffällig", "Wie belastbar"].enumerated() {
            let b = button(f)
            scrollTo(b)
            guard b.exists else { XCTFail("Zeile fehlt: \(f)"); continue }
            b.tap(); wait(1.2); shot("blatt-\(i)-\(f)"); audit("blatt-\(f)")
            at(0.5, 0.85).press(forDuration: 0.05, thenDragTo: at(0.5, 0.35)); wait(0.6); shot("blatt-\(i)-unten")
            closeSheet()
        }
    }

    func testKoerper() {
        launch()
        app.buttons["Körper"].tap(); wait(5); shot("koerper"); audit("koerper")
        app.swipeUp(); wait(0.8); shot("koerper-unten")
    }

    func testEinstellungen() {
        launch()
        app.buttons["Einstellungen"].tap(); wait(1.2); shot("einstellungen"); audit("einstellungen")
        for i in 1...4 { at(0.5, 0.8).press(forDuration: 0.05, thenDragTo: at(0.5, 0.3)); wait(0.6); shot("einstellungen-\(i)") }
        closeSheet()
        for (i, f) in ["Live-Aktivitäten", "Siri und AirPods", "Mahlzeit"].enumerated() {
            app.buttons["Einstellungen"].tap(); wait(1)
            let b = button(f)
            for _ in 0..<5 where !b.isHittable { at(0.5, 0.75).press(forDuration: 0.05, thenDragTo: at(0.5, 0.45)) }
            b.tap(); wait(1); shot("seite-\(i)-\(f)"); audit("seite-\(f)")
            at(0.5, 0.8).press(forDuration: 0.05, thenDragTo: at(0.5, 0.3)); wait(0.6); shot("seite-\(i)-unten")
            closeSheet()
        }
    }

    // Halten, zum Mikro ziehen, einrasten, Stopp, Ergebnis, ändern, ergänzen, eintragen, Verlauf, zurück.
    func testAufnahme() {
        launch()
        record.press(forDuration: 0.6, thenDragTo: mic, withVelocity: .default, thenHoldForDuration: 0.1)
        wait(1.2); shot("kamera")
        wait(4); shot("kamera-spaeter"); audit("kamera")
        mic.withOffset(CGVector(dx: 12, dy: 0)).tap(); wait(1); shot("nur-ton")
        record.tap(); wait(0.9); shot("ordnet-zu")
        result("aufnahme")
    }

    func testDiktat() {
        launch()
        mic.press(forDuration: 1.2, thenDragTo: mic.withOffset(CGVector(dx: 0, dy: -110)), withVelocity: .default, thenHoldForDuration: 0.1)
        wait(3); shot("diktat"); audit("diktat")
        button("Fertig").tap(); wait(0.5); shot("karte-faehrt-hoch")
        wait(0.6); shot("ordnet-zu")
        result("diktat")
    }

    private func result(_ name: String) {
        let done = button("Eintragen")
        for _ in 0..<60 where !(done.exists && done.isEnabled) { wait(0.5) }
        XCTAssertTrue(done.isEnabled, "Zuordnung wird nicht fertig")
        wait(3); shot("ergebnis"); audit("\(name)-ergebnis")
        app.buttons["Uhrzeit"].tap(); wait(1); shot("uhrzeit")
        XCTAssertTrue(app.pickerWheels.firstMatch.exists, "Zeitrad öffnet nicht")
        at(0.5, 0.95).tap(); wait(0.8)
        XCTAssertFalse(app.pickerWheels.firstMatch.exists, "Zeitrad schließt nicht")
        if app.buttons["+"].firstMatch.exists { app.buttons["+"].firstMatch.tap(); wait(0.8); shot("menge-plus") }
        let add = button("Etwas ergänzen")
        if add.exists {
            add.tap(); wait(0.8)
            let f = app.textFields["Lebensmittel suchen"]
            if f.exists { f.tap(); wait(0.5); f.typeText("Banane"); wait(1.5) }
            shot("ergaenzen-tastatur")
            let hit = button("Banane"); if hit.exists { hit.tap(); wait(1) }
            shot("ergaenzt")
        }
        if app.keyboards.firstMatch.exists { app.keyboards.buttons.element(boundBy: app.keyboards.buttons.count - 1).tap(); wait(0.6) }
        button("Eintragen").tap(); wait(0.5); shot("einflug"); wait(2.5); shot("verlauf-neu"); fits(); audit("\(name)-verlauf")
        let parts = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Bestandteil'")).firstMatch
        if parts.exists { parts.tap(); wait(1.2); shot("bestandteile"); at(0.5, 0.1).tap(); app.swipeDown(velocity: .fast); wait(1) }
        shot("nach-bestandteilen")
        if button("Zurück").exists { button("Zurück").tap(); wait(1.5); shot("zurueck-ergebnis"); button("Eintragen").tap(); wait(3) }
        if button("Fertig").exists { button("Fertig").tap() }
        wait(1.2); shot("jetzt-danach")
    }

    func testSchnellwahl() {
        launch()
        for u in ["schnellwahl", "keton"] {
            app.open(URL(string: "haze://\(u)")!); wait(2); shot(u); audit(u)
            closeSheet()
        }
    }
}
