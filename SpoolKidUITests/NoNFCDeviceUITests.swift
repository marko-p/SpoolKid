//
//  NoNFCDeviceUITests.swift
//  SpoolKidUITests
//
//  A device without an NFC reader has no Tags tab and opens on the Library.
//

//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

import XCTest

final class NoNFCDeviceUITests: XCTestCase {
    @MainActor
    func testNoNFCHidesTheTagsTabAndOpensOnLibrary() {
        checkOpensOnLibraryWithoutTags(launch())
    }

    /// A Bambu printer has no reader the app can use, so Tags stays hidden.
    @MainActor
    func testABambuPrinterDoesNotBringTheTagsTabBack() {
        let app = launch(extra: ["-bambu_fixture"])
        checkOpensOnLibraryWithoutTags(app)
        XCTAssertTrue(app.tabBars.buttons["Printer"].exists)
    }

    @MainActor
    private func launch(extra: [String] = []) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments += extra + [
            // A saved U1 can read tags, which rightly brings the Tags tab back.
            // Saved tab 0 is Tags: hidden, so the app must open on the Library.
            "-simulate_nfc", "NO", "-no_printers", "-last_selected_tab", "0",
            "-disableVocabularyRefresh", "YES", "-disableMessages", "YES",
            "-has_completed_welcome", "YES", "-changelog_auto_show", "NO", "-support_opted_out", "YES"
        ]
        app.launch()
        return app
    }

    @MainActor
    private func checkOpensOnLibraryWithoutTags(_ app: XCUIApplication) {
        XCTAssertTrue(app.tabBars.buttons["Library"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.tabBars.buttons["Tags"].exists)
        XCTAssertTrue(app.tabBars.buttons["Library"].isSelected)
    }
}
