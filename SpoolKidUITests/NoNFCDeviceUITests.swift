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
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments += [
            "-simulate_nfc", "NO", "-disableVocabularyRefresh", "YES", "-disableMessages", "YES",
            "-has_completed_welcome", "YES", "-changelog_auto_show", "NO", "-support_opted_out", "YES"
        ]
        app.launch()
        XCTAssertTrue(app.tabBars.buttons["Library"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.tabBars.buttons["Tags"].exists)
        XCTAssertTrue(app.tabBars.buttons["Library"].isSelected)
    }
}
