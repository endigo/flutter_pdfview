import XCTest

@MainActor
final class ReaderUITests: XCTestCase {
    private let app = XCUIApplication(bundleIdentifier: "dev.fpvtest.rnpdf")

    override func setUp() async throws {
        continueAfterFailure = false
        app.launch()
        count("1 / 3")
    }

    private func element(_ id: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    private func wait(_ id: String, _ format: String, _ value: String) {
        let predicate = NSPredicate(format: format, value)
        let check = XCTNSPredicateExpectation(predicate: predicate, object: element(id))
        XCTAssertEqual(XCTWaiter.wait(for: [check], timeout: 18), .completed, app.debugDescription)
    }

    private func count(_ label: String) { wait("count", "label == %@", label) }
    private func hint(_ label: String) { wait("hint", "label CONTAINS %@", label) }
    private func action(_ label: String) { element("action-" + label).tap() }

    private func demo(_ name: String) {
        element("tab-More").tap()
        let link = element("demo-" + name)
        XCTAssertTrue(link.waitForExistence(timeout: 5))
        if !link.isHittable { app.swipeUp() }
        link.tap()
    }

    private func capture(_ name: String) {
        Thread.sleep(forTimeInterval: 0.6)
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    private func point(_ x: CGFloat, _ y: CGFloat, width: CGFloat = 612) -> XCUICoordinate {
        let frame = element("pdf").frame
        let scale = frame.width / width
        return app.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: frame.minX + x * scale, dy: frame.minY + y * scale))
    }

    func testReader() {
        capture("Text")
        point(90, 63).tap()
        hint("Page 1")
        let hit = element("hint").label
        XCTAssertTrue(hit.contains("89.") || hit.contains("90."), hit)
        capture("Coordinates")
        point(90, 800).tap()
        Thread.sleep(forTimeInterval: 0.5)
        XCTAssertEqual(element("hint").label, hit)
        action("Next")
        count("2 / 3")
        action("Prev")
        count("1 / 3")
        action("Text")
        XCTAssertTrue(app.staticTexts["Alpha searchable Beta"].waitForExistence(timeout: 5))
        capture("Extract")
        app.alerts.buttons.firstMatch.tap()
        element("tab-Guide").tap()
        count("1 / 36")
        capture("Guide")
        action("3×")
        capture("Zoom3")
        action("1×")
        Thread.sleep(forTimeInterval: 0.4)
        point(210, 350).doubleTap()
        capture("DoubleTap")
        action("1×")
        Thread.sleep(forTimeInterval: 0.4)
        element("pdf").pinch(withScale: 2, velocity: 1.2)
        capture("Pinch")
        action("1×")
        Thread.sleep(forTimeInterval: 0.4)
        element("pdf").swipeUp()
        wait("count", "label != %@", "1 / 36")
        capture("Vertical")
    }

    func testLinks() {
        demo("Links")
        count("1 / 6")
        capture("Links")
        point(104, 148, width: 400).tap()
        count("5 / 6")
        capture("Internal")
        demo("Links")
        count("1 / 6")
        point(104, 248, width: 400).tap()
        XCTAssertTrue(app.alerts.firstMatch.waitForExistence(timeout: 6))
        capture("Web")
        app.alerts.buttons["Stay here"].tap()
        hint("stopped")
        capture("Blocked")
        demo("Outline")
        XCTAssertTrue(element("outline-6").waitForExistence(timeout: 6))
        capture("Outline")
        element("outline-6").tap()
        count("5 / 6")
        capture("Owl")
    }

    func testLayouts() {
        demo("Scroll")
        count("1 / 6")
        element("pdf").swipeLeft()
        wait("count", "label != %@", "1 / 6")
        capture("Horizontal")
        demo("Paging")
        count("3 / 6")
        capture("Initial")
        element("pdf").swipeLeft()
        count("4 / 6")
        capture("Paging")
        demo("RTL")
        count("1 / 5")
        capture("RTL")
        element("pdf").swipeRight()
        count("2 / 5")
        capture("RTLTurn")
        demo("Fit")
        count("4 / 6")
        capture("Width")
        action("height")
        capture("Height")
        action("page")
        capture("Page")
        action("Gap 12")
        capture("Spacing")
        demo("Zoom")
        count("1 / 36")
        action("3×")
        capture("ZoomMax")
        element("pdf").pinch(withScale: 0.25, velocity: -2)
        capture("ZoomMin")
    }

    func testPagingZoom() {
        demo("Paging")
        count("3 / 6")
        let pdf = element("pdf")
        let scale = min(pdf.frame.width / 400, pdf.frame.height / 600)
        func tapAt(_ x: CGFloat) -> XCUICoordinate {
            pdf.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
                .withOffset(CGVector(dx: (x - 200) * scale, dy: 0))
        }
        let left = tapAt(20)
        let right = tapAt(380)
        func checkPage(_ name: String, x: CGFloat) {
            capture(name)
            let previous = element("hint").label
            tapAt(x).tap()
            wait("hint", "label != %@", previous)
            hint("Page 3")
            let hit = element("hint").label
            let coordinate = hit.components(separatedBy: "·").last?.split(separator: ",").first
            let value = coordinate.flatMap { Double($0.trimmingCharacters(in: .whitespaces)) }
            XCTAssertEqual(value ?? -1, Double(x), accuracy: 2, hit)
            count("3 / 6")
        }
        left.doubleTap()
        capture("PagingIn")
        right.doubleTap()
        checkPage("PagingDoubleTap", x: 80)
        left.doubleTap()
        capture("PagingBeforeReset")
        action("1×")
        checkPage("PagingSetZoom", x: 120)
        right.doubleTap()
        capture("PagingBeforePinch")
        pdf.pinch(withScale: 0.25, velocity: -2)
        checkPage("PagingPinch", x: 160)
    }

    func testSources() {
        demo("Password")
        XCTAssertTrue(element("password").waitForExistence(timeout: 5))
        capture("Password")
        action("Start on page 2")
        hint("Opening at page 2")
        action("Try wrong")
        XCTAssertTrue(app.staticTexts["Incorrect password. Try again."].waitForExistence(timeout: 5))
        capture("Retry")
        action("Use sample")
        count("2 / 2")
        capture("Unlocked")
        for name in ["Bytes", "Base64", "Asset"] {
            demo(name)
            count(name == "Asset" ? "1 / 6" : "1 / 3")
            capture(name)
        }
        element("tab-Online").tap()
        count("1 / 6")
        capture("Online")
        demo("Cache")
        count("1 / 36")
        capture("Download")
        action("Check server")
        hint("validated")
        capture("Cache")
    }

    func testText() {
        demo("Search")
        count("1 / 3")
        action("Find")
        wait("matches", "label == %@", "1 of 3")
        capture("Search")
        action("›")
        count("3 / 3")
        wait("matches", "label == %@", "2 of 3")
        capture("Next")
        action("‹")
        count("1 / 3")
        capture("Previous")
        demo("Positions")
        count("1 / 3")
        action("Show boxes")
        XCTAssertTrue(app.alerts.firstMatch.waitForExistence(timeout: 5))
        capture("Positions")
        app.alerts.buttons.firstMatch.tap()
    }

    func testBackgroundRestoresZoomedPage() {
        element("tab-Guide").tap()
        count("1 / 36")
        action("Next")
        count("2 / 36")
        action("3×")
        Thread.sleep(forTimeInterval: 0.8)
        let reader = element("pdf")
        let before = reader.screenshot().pngRepresentation
        XCUIDevice.shared.press(.home)
        XCTAssertTrue(app.wait(for: .runningBackground, timeout: 10))
        app.activate()
        count("2 / 36")
        XCTAssertEqual(reader.screenshot().pngRepresentation, before)
        action("1×")
        action("Next")
        count("3 / 36")
    }

    func testHideAndShow() {
        demo("Search")
        count("1 / 3")
        action("Find")
        wait("matches", "label == %@", "1 of 3")
        action("›")
        count("3 / 3")
        action("Hide reader")
        XCTAssertTrue(app.staticTexts["Reader hidden"].waitForExistence(timeout: 5))
        capture("Hidden")
        action("Show reader")
        count("3 / 3")
        wait("matches", "label == %@", "2 of 3")
        action("Find")
        wait("matches", "label == %@", "1 of 3")
        count("1 / 3")
        capture("Revealed")
        point(90, 62).press(forDuration: 0.8)
        XCTAssertTrue(element("Selection end").waitForExistence(timeout: 5))
        action("Hide reader")
        action("Show reader")
        XCTAssertTrue(element("Selection start").waitForExistence(timeout: 5))
        XCTAssertTrue(element("Selection end").exists)
        capture("RevealedSelection")
    }

    func testSelect() {
        demo("Selection")
        count("1 / 3")
        point(90, 62).press(forDuration: 0.8)
        hint("Alpha")
        capture("Selection")
        let end = element("Selection end")
        XCTAssertTrue(end.waitForExistence(timeout: 5))
        end.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).press(forDuration: 0.1, thenDragTo: point(282, 66))
        hint("searchable")
        capture("Handles")
        element("pdf-copy").tap()
        let paste = element("paste")
        paste.tap()
        paste.press(forDuration: 1)
        let item = app.menuItems["Paste"].firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 5), app.debugDescription)
        item.tap()
        XCTAssertTrue((paste.value as? String)?.contains("searchable") == true, app.debugDescription)
        capture("Copied")
        action("Disable copy")
        XCTAssertFalse(element("pdf-copy").exists)
        capture("NoCopy")
    }

    func testImages() {
        demo("Images")
        XCTAssertTrue(element("thumb-4").waitForExistence(timeout: 10), app.debugDescription)
        capture("Thumbnails")
        element("thumb-4").tap()
        count("5 / 6")
        capture("ThumbnailJump")
        demo("Dark")
        count("1 / 5")
        capture("Dark")
        action("Light mode")
        capture("Light")
        action("Dark mode")
        capture("DarkAgain")
    }

    func testOpenWeb() {
        demo("Links")
        count("1 / 6")
        point(104, 248, width: 400).tap()
        XCTAssertTrue(app.alerts.firstMatch.waitForExistence(timeout: 6))
        app.alerts.buttons["Open"].tap()
        let browser = XCUIApplication(bundleIdentifier: "com.apple.mobilesafari")
        XCTAssertTrue(browser.wait(for: .runningForeground, timeout: 12))
        _ = browser.staticTexts["Example Domain"].waitForExistence(timeout: 8)
        capture("Browser")
        app.activate()
    }

    func testCycles() {
        demo("Stress")
        capture("Running")
        let done = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == '300 / 300'"), object: element("cycles"))
        XCTAssertEqual(XCTWaiter.wait(for: [done], timeout: 155), .completed)
        capture("Stress")
        let result = element("stress-result").label
        XCTAssertTrue(result.hasSuffix("· 0 errors"), result)
        print("After 300 cycles", result)
        element("tab-Text").tap()
        count("1 / 3")
        capture("Reopened")
    }
}
