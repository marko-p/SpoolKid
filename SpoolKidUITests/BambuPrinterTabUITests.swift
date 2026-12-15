//
//  BambuPrinterTabUITests.swift
//  SpoolKidUITests
//
//  Purpose: A Bambu printer's Printer tab bottom bar (Refresh, Load, Unload, Scan Tag) and its AMS card fold, driven by the debug `-bambu_fixture` printer: one AMS, three filled slots, the third loaded, no server.
//

//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

import XCTest

final class BambuPrinterTabUITests: XCTestCase {
    override func setUp() {
        super.setUp()
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
    }

    @MainActor
    private func launch() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments += [
            "-bambu_fixture", "-disableVocabularyRefresh", "YES", "-disableMessages", "YES", "-has_completed_welcome", "YES",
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

    /// The Load button turns on once the fixture's status has arrived.
    @MainActor
    private func waitForBar(_ app: XCUIApplication) {
        let load = app.buttons["Load"]
        XCTAssertTrue(load.waitForExistence(timeout: 10))
        let enabled = NSPredicate(format: "isEnabled == true")
        expectation(for: enabled, evaluatedWith: load)
        waitForExpectations(timeout: 15)
    }

    private func text(_ app: XCUIApplication, containing fragment: String) -> XCUIElement {
        app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", fragment)).firstMatch
    }

    @MainActor
    func testBarShowsFourActions() {
        let app = launch()
        waitForBar(app)
        for name in ["Refresh", "Load", "Unload", "Scan Tag"] {
            XCTAssertTrue(app.buttons[name].exists, name)
        }
        XCTAssertLessThan(app.buttons["Refresh"].frame.minX, app.buttons["Load"].frame.minX)
        XCTAssertLessThan(app.buttons["Load"].frame.minX, app.buttons["Unload"].frame.minX)
        XCTAssertLessThan(app.buttons["Unload"].frame.minX, app.buttons["Scan Tag"].frame.minX)
    }

    @MainActor
    func testLoadPickConfirmsSlotName() {
        let app = launch()
        waitForBar(app)
        app.buttons["Load"].tap()
        XCTAssertTrue(app.staticTexts["Tap a slot to load"].waitForExistence(timeout: 5))
        // The cards open for the pick; the first slot is the red PLA.
        let first = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'PLA'")).element(boundBy: 0)
        XCTAssertTrue(first.waitForExistence(timeout: 5))
        first.tap()
        XCTAssertTrue(text(app, containing: "AMS 1 · Slot 1").waitForExistence(timeout: 5))
        XCTAssertTrue(text(app, containing: "is unloaded first.").exists)
    }

    @MainActor
    func testUnloadNamesLoadedFilament() {
        let app = launch()
        waitForBar(app)
        app.buttons["Unload"].tap()
        XCTAssertTrue(text(app, containing: "Unload PLA").waitForExistence(timeout: 5))
    }

    @MainActor
    func testCardFoldSurvivesRelaunch() {
        let app = launch()
        waitForBar(app)
        let firstSlot = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'PLA'")).element(boundBy: 0)
        // The fold is stored on the simulator, so start from folded whatever an earlier run left.
        if firstSlot.exists { app.switches["AMS 1"].tap() }
        XCTAssertTrue(firstSlot.waitForNonExistence(timeout: 5), "A folded card hides its slots")
        app.switches["AMS 1"].tap()
        XCTAssertTrue(firstSlot.waitForExistence(timeout: 5))
        app.terminate()

        let again = launch()
        waitForBar(again)
        XCTAssertTrue(again.buttons.matching(NSPredicate(format: "label BEGINSWITH 'PLA'")).element(boundBy: 0).waitForExistence(timeout: 5))
    }

    @MainActor
    func testScanTagShowsWhyMountIsUnavailable() {
        let app = launch()
        waitForBar(app)
        // The fixture has no Library spool to match BamBuddy's Spoolman, so Mount is unavailable once checked.
        let scan = app.buttons["Scan Tag"]
        let enabled = NSPredicate(format: "isEnabled == true")
        expectation(for: enabled, evaluatedWith: scan)
        waitForExpectations(timeout: 15)
        scan.tap()
        XCTAssertTrue(app.alerts["Mount Unavailable"].waitForExistence(timeout: 5))
    }
}
