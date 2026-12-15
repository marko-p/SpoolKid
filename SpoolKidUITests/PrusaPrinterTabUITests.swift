//
//  PrusaPrinterTabUITests.swift
//  SpoolKidUITests
//
//  Purpose: A Prusa printer's Printer tab, driven by the debug `-prusa_fixture`
//  printer: a simulated XL with five heads (PLA, PETG, ASA, PLA, PVA), head 1
//  active, Spoolman Connect running, nothing assigned, no server.
//

//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

import XCTest

final class PrusaPrinterTabUITests: XCTestCase {
    override func setUp() {
        super.setUp()
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
    }

    @MainActor
    private func launch(extra: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments += extra
        app.launchArguments += [
            "-prusa_fixture", "-disableVocabularyRefresh", "YES", "-disableMessages", "YES", "-has_completed_welcome", "YES",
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

    /// Load turns on once the fixture's device has arrived.
    @MainActor
    private func waitForBar(_ app: XCUIApplication) {
        let load = app.buttons["Load"]
        XCTAssertTrue(load.waitForExistence(timeout: 10))
        expectation(for: NSPredicate(format: "isEnabled == true"), evaluatedWith: load)
        waitForExpectations(timeout: 15)
    }

    private func head(_ app: XCUIApplication, _ name: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", name + ",")).firstMatch
    }

    /// Without Spoolman Connect the tab says so and its guide opens on step 1.
    @MainActor
    func testMissingSpoolmanConnectOffersTheGuide() {
        let app = launch(extra: ["-prusa_fixture_no_connect"])
        XCTAssertTrue(app.staticTexts["Set Up Spoolman Connect"].waitForExistence(timeout: 15))
        XCTAssertTrue(app.staticTexts["Install Spoolman Connect on Prusa Connect to assign spools."].exists)
        app.buttons["spoolmanConnectHowTo"].tap()
        XCTAssertTrue(app.navigationBars["Set Up Spoolman Connect"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Install Spoolman Connect"].exists)
        XCTAssertTrue(app.buttons["Open Prusa Connect"].exists)
        XCTAssertTrue(app.buttons["Check Again"].exists)
    }

    @MainActor
    func testShowsFiveHeadsAndTheBar() {
        let app = launch()
        waitForBar(app)
        for n in 1...5 { XCTAssertTrue(head(app, "Head \(n)").exists, "Head \(n)") }
        XCTAssertTrue(head(app, "Head 2").label.contains("PETG"))
        for name in ["Refresh", "Load", "Unload", "Scan Tag"] where name != "Scan Tag" || app.buttons["Scan Tag"].exists {
            XCTAssertTrue(app.buttons[name].exists, name)
        }
    }

    @MainActor
    func testLoadNamesActiveHeadAndMaterial() {
        let app = launch()
        waitForBar(app)
        app.buttons["Load"].tap()
        XCTAssertTrue(app.staticTexts["Load PLA into Head 1?"].waitForExistence(timeout: 5))
    }

    @MainActor
    func testHeadSheetOffersAssign() {
        let app = launch()
        waitForBar(app)
        head(app, "Head 2").tap()
        XCTAssertTrue(app.navigationBars["Head 2"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["No spool assigned"].exists)
        // The sheet opens at half height; the footer and Assign Spool are below it.
        app.navigationBars["Head 2"].swipeUp()
        // Head 2 isn't the active head: Load and Unload are off and the footer says why.
        let footer = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Pick this head on the printer first'")).firstMatch
        XCTAssertTrue(footer.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Assign Spool"].exists)
    }
}
