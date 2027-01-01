import XCTest

/// Every other UI test launches with `-has_completed_welcome YES`, so none of
/// them builds the welcome guide. The guide's printer step reads
/// `PrinterService` from the environment, and the cover it lives in sits
/// outside the modifiers that inject it — a fresh install trapped on launch
/// (2026-11-21) and nothing caught it.
final class WelcomeGuideUITests: XCTestCase {
    private func launchGuide(extra: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = [
            "-has_completed_welcome", "NO",
            "-disableVocabularyRefresh", "YES",
            "-disableMessages", "YES",
            "-changelog_auto_show", "NO",
            "-support_opted_out", "YES",
            "-backend_kind", "local",
        ] + extra
        app.pinEnglish()
        app.launch()
        return app
    }

    /// The guide names the device it runs on.
    private var backendTitle: String {
        "Use This \(UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone")"
    }

    /// Reaches the printer step without writing settings: the first step's
    /// Continue writes back the stored tag format unchanged, and the backend
    /// step is swiped past because its Continue would store the on-device
    /// Library as the backend, in the app's own domain, for every later run.
    func testTheGuideShowsAndReachesThePrinterStep() {
        let app = launchGuide(extra: ["-simulate_nfc", "YES"])
        XCTAssertTrue(app.staticTexts["Welcome to SpoolKid"].waitForExistence(timeout: 10))

        app.buttons["Continue"].firstMatch.tap()
        let title = app.staticTexts[backendTitle]
        XCTAssertTrue(title.waitForExistence(timeout: 5))

        title.swipeLeft()
        XCTAssertTrue(app.staticTexts["Connect Your Printer"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.state, .runningForeground)
    }

    /// No NFC and no U1: nothing can write a tag, so no format is asked.
    /// (Owner, 2026-12-30, on an iPad.)
    func testWithoutNFCTheGuideSkipsTheTagFormat() {
        let app = launchGuide(extra: ["-simulate_nfc", "NO", "-no_printers"])
        let title = app.staticTexts[backendTitle]
        XCTAssertTrue(title.waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["Welcome to SpoolKid"].exists)

        title.swipeLeft()
        let skip = app.buttons["Skip for Now"]
        XCTAssertTrue(skip.waitForExistence(timeout: 5))
        skip.tap()
        XCTAssertTrue(app.staticTexts["You're All Set!"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["Tag Format"].exists)
    }

    /// Restarted from Settings by a server user, the guide opened on the
    /// on-device Library, so a plain Continue switched them off their server.
    func testARestartedGuideKeepsTheCurrentServer() {
        for (kind, name) in [("spoolman", "Spoolman"), ("filaman", "FilaMan")] {
            // The last value given for an argument is the one that counts.
            let app = launchGuide(extra: ["-simulate_nfc", "NO", "-no_printers", "-backend_kind", kind])
            XCTAssertTrue(app.staticTexts["Connect to \(name)"].waitForExistence(timeout: 10), kind)
            XCTAssertFalse(app.staticTexts[backendTitle].exists, kind)
            app.terminate()
        }
    }

    /// A U1 has tag readers, so adding one brings the question back.
    func testWithoutNFCAddingAU1AsksForTheTagFormat() {
        let app = launchGuide(extra: ["-simulate_nfc", "NO", "-no_printers"])
        let title = app.staticTexts[backendTitle]
        XCTAssertTrue(title.waitForExistence(timeout: 10))
        title.swipeLeft()

        let address = app.textFields["http://192.168.1.50"]
        XCTAssertTrue(address.waitForExistence(timeout: 5))
        address.tap()
        address.typeText("http://127.0.0.1:9\n")
        app.buttons["Connect"].tap()
        let next = app.buttons["Continue"].firstMatch
        XCTAssertTrue(next.waitForExistence(timeout: 5))
        next.tap()

        XCTAssertTrue(app.staticTexts["Choose a Tag Format"].waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(app.staticTexts["OpenSpool"].exists)
        XCTAssertFalse(app.staticTexts["OpenPrintTag"].exists)
    }
}
