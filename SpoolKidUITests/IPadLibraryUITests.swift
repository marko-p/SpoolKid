//
//  IPadLibraryUITests.swift
//  SpoolKidUITests
//
//  Purpose: On iPad a first-run tip's Close retires it, so the Library's
//  bottom-bar actions and Add Spool's Save work on the first tap. TipKit's
//  own popover ignored its X there: the tip stayed, came back every launch,
//  and its dismiss region swallowed the tap meant for the screen.
//  Runs on an iPad simulator only; every run starts with all tips unseen.
//

//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

import XCTest

final class IPadLibraryUITests: XCTestCase {
    override func setUpWithError() throws {
        try super.setUpWithError()
        continueAfterFailure = false
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad, "iPad only")
        XCUIDevice.shared.orientation = .portrait
    }

    /// Each Close takes its tip away; the Library's group then shows the next.
    @MainActor
    func testATipsCloseButtonRetiresIt() {
        let app = launch()
        let close = app.popovers.buttons["Close"]
        XCTAssertTrue(close.waitForExistence(timeout: 15), "The Library's first tip did not show")
        let first = tipTitle(in: app)
        close.tap()
        let retired = NSPredicate { _, _ in
            !close.exists || self.tipTitle(in: app) != first
        }
        let closed = expectation(for: retired, evaluatedWith: nil)
        wait(for: [closed], timeout: 5)
        attachShot(app, "after-tip-close")
    }

    @MainActor
    func testWeighSpoolsOpensInTheRightColumn() {
        let app = launch()
        let weigh = app.buttons["Weigh Spools"]
        XCTAssertTrue(weigh.waitForExistence(timeout: 10), app.debugDescription)
        closeTips(in: app)
        weigh.tap()
        closeTips(in: app)
        let opened = app.buttons["Choose"].waitForExistence(timeout: 5)
        attachShot(app, "weigh-spools")
        XCTAssertTrue(opened, "Weigh Spools did not open:\n\(app.debugDescription)")
    }

    @MainActor
    func testAddSpoolSaveClosesTheSheet() {
        let app = launch()
        let add = app.buttons["library.addSpool"]
        XCTAssertTrue(add.waitForExistence(timeout: 10), app.debugDescription)
        closeTips(in: app)
        let before = spoolCount(in: app)
        add.tap()
        XCTAssertTrue(app.navigationBars["Select Filament"].waitForExistence(timeout: 5), app.debugDescription)
        pickFilament(in: app)
        closeTips(in: app)
        app.navigationBars["Add Spool"].buttons["Save"].tap()
        let closed = app.navigationBars["Add Spool"].waitForNonExistence(timeout: 10)
        attachShot(app, "after-save")
        XCTAssertTrue(closed, "Save did not close Add Spool:\n\(app.debugDescription)")
        closeTips(in: app)
        let added = NSPredicate { _, _ in self.spoolCount(in: app) == before + 1 }
        wait(for: [expectation(for: added, evaluatedWith: nil)], timeout: 10)
    }

    /// A tip left up (hidden by a tap outside, not closed) must not come back
    /// over Add Spool: the Library bar returns each time the sheet's keyboard
    /// goes down, and a popover presented from under the sheet dismissed it.
    @MainActor
    func testATipLeftUpNeverClosesTheAddSpoolSheet() {
        let app = launch()
        let add = app.buttons["library.addSpool"]
        XCTAssertTrue(app.popovers.buttons["Close"].waitForExistence(timeout: 15), "The Library's first tip did not show")
        // The first tap only hides the tip; the next opens the flow.
        for _ in 0..<3 where !app.navigationBars["Select Filament"].exists {
            add.tap()
            _ = app.navigationBars["Select Filament"].waitForExistence(timeout: 3)
        }
        XCTAssertTrue(app.navigationBars["Select Filament"].exists, app.debugDescription)
        let addNew = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Add New Filament'")).firstMatch
        for _ in 0..<5 where !(addNew.exists && addNew.isHittable) { app.swipeUp() }
        addNew.tap()
        let nameField = app.textFields["Name"]
        XCTAssertTrue(nameField.waitForExistence(timeout: 5), app.debugDescription)
        nameField.tap()
        nameField.typeText("X")
        // Pushing the picker takes the keyboard down.
        app.buttons["filamentForm.manufacturer"].tap()
        XCTAssertTrue(app.navigationBars["Manufacturer"].waitForExistence(timeout: 5), app.debugDescription)
        sleep(3)
        XCTAssertTrue(app.navigationBars["Manufacturer"].exists, "The sheet closed:\n\(app.debugDescription)")
        XCTAssertEqual(app.popovers.count, 0, "A tip presented over the sheet")
    }

    @MainActor
    private func launch() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments += [
            "-ui_fresh_tips",
            "-disableVocabularyRefresh", "YES", "-disableMessages", "YES", "-has_completed_welcome", "YES",
            "-changelog_auto_show", "NO",
            "-support_opted_out", "YES",
            "-backend_kind", "local",
            "-ui_start_spoolman_tab"
        ]
        app.pinEnglish()
        app.launch()
        return app
    }

    /// The leading number of the Library's "N / 5,000 spools" line: spools
    /// of one filament fold into a single row, so rows cannot be counted.
    @MainActor
    private func spoolCount(in app: XCUIApplication) -> Int {
        let label = app.staticTexts["library.counts"].label
        return Int(label.prefix { $0.isNumber }) ?? -1
    }

    @MainActor
    private func tipTitle(in app: XCUIApplication) -> String? {
        app.popovers.staticTexts.allElementsBoundByIndex.first?.label
    }

    /// The first "My Filaments" row, else a filament made through Add New Filament.
    @MainActor
    private func pickFilament(in app: XCUIApplication) {
        let header = app.staticTexts["My Filaments"]
        if header.waitForExistence(timeout: 5) {
            let rows = app.buttons.allElementsBoundByIndex.filter { $0.frame.minY > header.frame.maxY && $0.isHittable }
            if let first = rows.min(by: { $0.frame.minY < $1.frame.minY }) {
                first.tap()
                XCTAssertTrue(app.navigationBars["Add Spool"].waitForExistence(timeout: 5), app.debugDescription)
                return
            }
        }
        let addNew = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Add New Filament'")).firstMatch
        XCTAssertTrue(addNew.waitForExistence(timeout: 5), app.debugDescription)
        addNew.tap()
        let nameField = app.textFields["Name"]
        XCTAssertTrue(nameField.waitForExistence(timeout: 5), app.debugDescription)
        nameField.tap()
        nameField.typeText("UITest Filament \(UUID().uuidString.prefix(6))")
        app.buttons["filamentForm.manufacturer"].tap()
        let search = app.searchFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 5), app.debugDescription)
        search.tap()
        search.typeText("UITest Brand \(UUID().uuidString.prefix(6))")
        let use = app.buttons["manufacturerPicker.useTyped"]
        XCTAssertTrue(use.waitForExistence(timeout: 5), app.debugDescription)
        use.tap()
        app.navigationBars["Add Filament"].buttons["Save"].tap()
        XCTAssertTrue(app.navigationBars["Add Spool"].waitForExistence(timeout: 10), app.debugDescription)
    }

    /// Closes the tips showing now, one after another. A Close that leaves
    /// its tip up fails the test: that tip's dismiss region would take the
    /// next tap meant for the screen.
    @MainActor
    private func closeTips(in app: XCUIApplication) {
        let close = app.popovers.buttons["Close"]
        for _ in 0..<6 where close.waitForExistence(timeout: 3) {
            let title = tipTitle(in: app)
            close.tap()
            let retired = NSPredicate { _, _ in !close.exists || self.tipTitle(in: app) != title }
            wait(for: [expectation(for: retired, evaluatedWith: nil)], timeout: 5)
        }
    }

    @MainActor
    private func attachShot(_ app: XCUIApplication, _ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }
}
