//
//  PrinterRowLayoutTests.swift
//  SpoolKidTests
//
//  How wide the Printer tab draws each toolhead.
//

import Testing
import CoreGraphics
@testable import SpoolKid

struct PrinterRowLayoutTests {
    @Test func aWideTallScreenCapsAtOneHundredSixtyPoints() {
        #expect(PrinterRowLayout.toolheadWidth(rowWidth: 900, availableHeight: 900) == 160)
    }

    @Test func aNarrowScreenSharesTheRowAfterTheGaps() {
        // (370 - 3 * 8) / 4 = 86.5
        #expect(PrinterRowLayout.toolheadWidth(rowWidth: 370, availableHeight: 900) == 86.5)
    }

    @Test func aShortScreenIsLimitedByHeight() {
        // 222 pt of height fits a toolhead 100 pt wide.
        #expect(abs(PrinterRowLayout.toolheadWidth(rowWidth: 600, availableHeight: 222) - 100) < 0.001)
    }

    @Test func noRoomGivesNoWidth() {
        #expect(PrinterRowLayout.toolheadWidth(rowWidth: 600, availableHeight: -10) == 0)
    }
}
