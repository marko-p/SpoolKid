import XCTest

/// Drives the color capture screen on the DEBUG fixture frame source, which
/// stands in for the camera on the Simulator: shutter, review, then Use Color.
final class ColorCaptureFixtureUITests: XCTestCase {
    override func setUp() {
        super.setUp()
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
    }

    @MainActor
    func testFixtureReachesReview() {
        let app = launchToCaptureScreen(fixture: "cast")
        shutterToReview(app)
    }

    /// With no card in view, adding the white circle corrects the reading.
    @MainActor
    func testAddWhiteCircleCorrects() {
        let app = launchToCaptureScreen(fixture: "cast")
        shutterToReview(app)
        let hex = app.staticTexts["colorCapture.hex"]
        XCTAssertTrue(hex.waitForExistence(timeout: 5))
        let first = hex.label

        app.buttons["colorCapture.addCircle.white"].tap()

        XCTAssertTrue(app.staticTexts["Corrected"].waitForExistence(timeout: 5))
        XCTAssertNotEqual(app.staticTexts["colorCapture.hex"].label, first)
    }

    /// Removing the only circle restores the raw reading.
    @MainActor
    func testRemoveCircleRestoresRaw() {
        let app = launchToCaptureScreen(fixture: "cast")
        shutterToReview(app)
        let first = app.staticTexts["colorCapture.hex"].label
        app.buttons["colorCapture.addCircle.white"].tap()
        XCTAssertTrue(app.staticTexts["Corrected"].waitForExistence(timeout: 5))

        let circle = app.descendants(matching: .any)["colorCapture.circle.white"]
        XCTAssertTrue(circle.waitForExistence(timeout: 5))
        circle.tap()
        let remove = app.buttons["Remove"].firstMatch
        XCTAssertTrue(remove.waitForExistence(timeout: 5))
        remove.tap()

        XCTAssertTrue(app.staticTexts["No card used"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.staticTexts["colorCapture.hex"].label, first)
    }

    /// A circle dragged off the card onto the background is reported.
    @MainActor
    func testCircleOnBackgroundIsReported() {
        let app = launchToCaptureScreen(fixture: "cast")
        shutterToReview(app)
        app.buttons["colorCapture.addCircle.white"].tap()

        let circle = app.descendants(matching: .any)["colorCapture.circle.white"]
        XCTAssertTrue(circle.waitForExistence(timeout: 5))
        let start = circle.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        let up = start.withOffset(CGVector(dx: 0, dy: -app.windows.firstMatch.frame.height * 0.3))
        start.press(forDuration: 0.5, thenDragTo: up)

        XCTAssertTrue(app.staticTexts["Move the white circle fully onto the white card."].waitForExistence(timeout: 5))
    }

    /// The circles the live view found come along into review.
    @MainActor
    func testDetectedCirclesCarryIntoReview() {
        let app = launchToCaptureScreen(fixture: "card")
        // Let a few live frames find the card before the shutter.
        Thread.sleep(forTimeInterval: 1)
        shutterToReview(app)
        for role in ["white", "grey", "black"] {
            XCTAssertTrue(app.descendants(matching: .any)["colorCapture.circle.\(role)"].waitForExistence(timeout: 5), role)
        }
    }

    // MARK: - Helpers

    @MainActor
    private func launchToCaptureScreen(fixture: String) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments += [
            "-disableVocabularyRefresh", "YES", "-disableMessages", "YES", "-has_completed_welcome", "YES",
            "-changelog_auto_show", "NO",
            "-support_opted_out", "YES",
            "-color_capture_fixture", fixture
        ]
        app.pinEnglish()
        app.launch()

        // The app reopens on the last tab used, so pick Tags, where Write Tag's Manually row lives.
        let tagsTab = app.tabBars.buttons["Tags"]
        XCTAssertTrue(tagsTab.waitForExistence(timeout: 10))
        tagsTab.tap()

        let manually = app.buttons["Manually"]
        XCTAssertTrue(manually.waitForExistence(timeout: 10))
        // A first-run tip popover takes the first tap to dismiss itself.
        let close = app.popovers.buttons["Close"]
        if close.waitForExistence(timeout: 2) { close.tap() }
        let brand = app.textFields["Brand Name"]
        for _ in 0..<3 where !brand.exists {
            manually.tap()
            _ = brand.waitForExistence(timeout: 3)
        }
        XCTAssertTrue(brand.exists)

        let mode = app.descendants(matching: .any)["filamentColorEditor.mode"]
        for _ in 0..<6 where !mode.exists {
            app.swipeUp()
        }
        XCTAssertTrue(mode.exists)

        let capture = app.descendants(matching: .any)["filamentColorEditor.capture"]
        XCTAssertTrue(capture.waitForExistence(timeout: 5))
        capture.tap()

        // The first-run guide sheet covers the shutter until it is started. Its Start
        // button appears only on the last of its pages, so page forward to it.
        let guideStart = app.buttons["colorCapture.guideStart"]
        for _ in 0..<5 where !guideStart.exists {
            app.swipeLeft()
        }
        if guideStart.waitForExistence(timeout: 2) { guideStart.tap() }

        return app
    }

    @MainActor
    private func shutterToReview(_ app: XCUIApplication) {
        let shutter = app.descendants(matching: .any)["colorCapture.shutter"]
        XCTAssertTrue(shutter.waitForExistence(timeout: 10))
        shutter.tap()

        XCTAssertTrue(app.descendants(matching: .any)["colorCapture.useColor"].waitForExistence(timeout: 5))
    }
}
