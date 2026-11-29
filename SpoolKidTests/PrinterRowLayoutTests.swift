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

    @Test func theOpenDuoShrinksTheHeaderSoToolheadsReachFullDetail() {
        // 951 x 555 pt of room, 84 pt of padding, gaps and job line.
        let width = PrinterRowLayout.headerWidth(availableWidth: 919, availableHeight: 555, fixedHeight: 84)
        #expect(width < 420 && width >= 300)
        let row = 555 - 84 - PrinterRowLayout.headerHeight(width: width)
        #expect(PrinterRowLayout.toolheadWidth(rowWidth: 919, availableHeight: row) >= 120)
    }

    @Test func aNarrowScreenKeepsTheUsualHeader() {
        #expect(PrinterRowLayout.headerWidth(availableWidth: 434, availableHeight: 540, fixedHeight: 84) == 420)
        #expect(PrinterRowLayout.headerWidth(availableWidth: 370, availableHeight: 700, fixedHeight: 84) == 370)
    }

    @Test func aTallWideScreenKeepsTheFullHeader() {
        #expect(PrinterRowLayout.headerWidth(availableWidth: 700, availableHeight: 1100, fixedHeight: 84) == 420)
    }

    @Test func theHeaderNeverGoesBelowThreeHundred() {
        #expect(PrinterRowLayout.headerWidth(availableWidth: 700, availableHeight: 400, fixedHeight: 84) == 300)
    }
}
