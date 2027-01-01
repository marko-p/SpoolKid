//
//  KlipperPrinterTabUITests.swift
//  SpoolKidUITests
//
//  Purpose: A Klipper printer's Printer tab, driven by the debug
//  `-klipper_fixture` launch argument: a canned printer that takes the
//  commands SpoolKid sends. It names a Spoolman no simulator uses, so the
//  Library on this simulator doesn't matter.
//

//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

import XCTest

final class KlipperPrinterTabUITests: XCTestCase {
    override func setUp() {
        super.setUp()
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
    }

    @MainActor
    private func launch(_ kind: String) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments += [
            "-klipper_fixture", kind, "-disableVocabularyRefresh", "YES", "-disableMessages", "YES", "-has_completed_welcome", "YES",
            "-changelog_auto_show", "NO", "-support_opted_out", "YES"
        ]
        app.pinEnglish()
        app.launch()
        let close = app.popovers.buttons["Close"]
        for _ in 0..<6 where close.waitForExistence(timeout: 3) {
            close.tap()
            _ = close.waitForNonExistence(timeout: 2)
        }
        let printerTab = app.tabBars.buttons["Printer"]
        XCTAssertTrue(printerTab.waitForExistence(timeout: 10))
        printerTab.tap()
        return app
    }

    private func button(_ app: XCUIApplication, _ start: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", start)).firstMatch
    }

    /// The gate's own state decides: it is empty only once the printer shows it so.
    @MainActor
    func testClearingAGate() {
        let app = launch("mmu")
        XCTAssertTrue(app.staticTexts["ERCF v2"].waitForExistence(timeout: 15))
        button(app, "Gate 1, PETG").tap()
        XCTAssertTrue(app.staticTexts["Spool #2"].waitForExistence(timeout: 5))
        app.buttons["Clear"].tap()
        XCTAssertTrue(app.staticTexts["Clear Gate 1?"].waitForExistence(timeout: 5))
        // The sheet's own Clear is still behind the question.
        app.buttons.matching(identifier: "Clear").allElementsBoundByIndex.last { $0.isHittable }?.tap()
        XCTAssertTrue(app.staticTexts["No spool assigned"].waitForExistence(timeout: 5))
    }

    /// Another Spoolman's lane gets the material and color, and the popup says so.
    @MainActor
    func testAFCLanesAndTheirHeads() {
        let app = launch("afc")
        XCTAssertTrue(app.staticTexts["Turtle_1"].waitForExistence(timeout: 15))
        XCTAssertTrue(app.staticTexts["HTLF_1"].exists)
        XCTAssertTrue(button(app, "Print Head 0, PETG").exists)
        XCTAssertTrue(button(app, "Print Head 1, ASA").exists)
        button(app, "lane1, PLA").tap()
        XCTAssertTrue(app.navigationBars["lane1"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Assign Spool"].isEnabled)
        app.buttons["Clear"].tap()
        XCTAssertTrue(app.staticTexts["Clear lane1?"].waitForExistence(timeout: 5))
        app.buttons.matching(identifier: "Clear").allElementsBoundByIndex.last { $0.isHittable }?.tap()
        XCTAssertTrue(app.staticTexts["No spool assigned"].waitForExistence(timeout: 10))
    }

    @MainActor
    func testToolsAreTheHeads() {
        let app = launch("tools")
        for number in 0..<4 { XCTAssertTrue(button(app, "T\(number), ").waitForExistence(timeout: 15), "T\(number)") }
        button(app, "T0, ").tap()
        XCTAssertTrue(app.navigationBars["T0"].waitForExistence(timeout: 5))
        // This printer's Spoolman is not the Library's, so a head can't take a spool.
        XCTAssertFalse(app.buttons["Assign Spool"].isEnabled)
    }
}
