//
//  TagsBottomToolbarUITests.swift
//  SpoolKidUITests
//
//  Purpose: The Tags tab's scan actions are named icon buttons in its floating
//  bottom bar, Scan Label left of Scan Tag.
//

//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

import XCTest

final class TagsBottomToolbarUITests: XCTestCase {
    override func setUp() {
        super.setUp()
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
    }

    @MainActor
    func testScanButtonsAreIconsInTheBottomBar() {
        let app = XCUIApplication()
        app.launchArguments += [
            "-disableVocabularyRefresh", "YES", "-disableMessages", "YES", "-has_completed_welcome", "YES",
            "-changelog_auto_show", "NO",
            "-support_opted_out", "YES",
            // The app reopens on the last tab used; 0 is Tags.
            "-last_selected_tab", "0"
        ]
        app.pinEnglish()
        app.launch()
        let close = app.popovers.buttons["Close"]
        for _ in 0..<6 where close.waitForExistence(timeout: 3) {
            close.tap()
            _ = close.waitForNonExistence(timeout: 2)
        }

        let scanTag = app.buttons["Scan Tag"]
        let scanLabel = app.buttons["Scan Label"]
        XCTAssertTrue(scanTag.waitForExistence(timeout: 5))
        XCTAssertTrue(scanLabel.exists)
        // The name under each icon is part of its button, not a second
        // element VoiceOver would read on its own.
        XCTAssertFalse(app.staticTexts["Scan Tag"].exists)
        XCTAssertFalse(app.staticTexts["Scan Label"].exists)
        XCTAssertLessThan(scanLabel.frame.maxX, scanTag.frame.minX)
    }

    /// Using Scan Tag retires its tip, which makes the Scan Label tip current
    /// while the scan runs. It must wait for the Tags root: over the scan's
    /// result it points at a button that is not there (0.40 TestFlight report).
    @MainActor
    func testTheScanLabelTipWaitsForTheTagsRoot() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .phone, "Scan Tag needs an iPhone")
        let app = XCUIApplication()
        app.launchArguments += [
            "-ui_fresh_tips", "-ui_simulated_tag", "04479D41C82A81",
            "-disableVocabularyRefresh", "YES", "-disableMessages", "YES", "-has_completed_welcome", "YES",
            "-changelog_auto_show", "NO",
            "-support_opted_out", "YES",
            "-backend_kind", "local", "-no_printers",
            "-last_selected_tab", "0"
        ]
        app.pinEnglish()
        app.launch()
        continueAfterFailure = true

        XCTAssertTrue(app.popovers.buttons["Close"].waitForExistence(timeout: 10), "The Scan Tag tip did not show")
        let result = app.navigationBars["Scan Result"]
        let labelTip = app.popovers.staticTexts["Scan Label"]
        var tipDuringScan = false
        // The first tap only hides the tip; the next one scans.
        for _ in 0..<3 where !result.exists {
            app.buttons["Scan Tag"].tap()
            tipDuringScan = labelTip.waitForExistence(timeout: 2) || tipDuringScan
            _ = result.waitForExistence(timeout: 4)
        }
        XCTAssertTrue(result.exists, app.debugDescription)
        // Scan Result has a tip of its own, which may show.
        let tipOverResult = labelTip.waitForExistence(timeout: 4)
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "scan-result"
        shot.lifetime = .keepAlways
        add(shot)
        XCTAssertFalse(tipOverResult, "The Scan Label tip shows over Scan Result")
        // iOS 26 clears it soon after the push, so it must not come up at all.
        XCTAssertFalse(tipDuringScan, "The Scan Label tip shows during the scan")

        // Held back, not lost: it shows once the root is back.
        let close = app.popovers.buttons["Close"]
        if close.exists { close.tap() }
        result.buttons.firstMatch.tap()
        XCTAssertTrue(labelTip.waitForExistence(timeout: 5), "The Scan Label tip did not return")
    }
}
