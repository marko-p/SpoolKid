//
//  AceLineDashTests.swift
//  SpoolKidTests
//
//  Purpose: The flowing dashes on a moving ACE line: the phase and its
//  direction over time, and the light or dark test that picks the dash colour.
//

//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

import CoreGraphics
import Testing
@testable import SpoolKid

@Suite struct AceLineDashTests {
    @Test func stillLineHasNoPhase() {
        #expect(AceLineDash.phase(for: .none, time: 1.0) == nil)
    }

    @Test func toToolheadPhaseDecreasesSoDashesMoveTowardTheToolhead() {
        // 24 pt/s over a 12 pt period: 0.1 s is 2.4 pt of travel, so the phase is 12 - 2.4.
        let phase = AceLineDash.phase(for: .toToolhead, time: 0.1)
        #expect(phase != nil)
        #expect(abs((phase ?? 0) - 9.6) < 0.0001)
    }

    @Test func fromToolheadPhaseIncreasesSoDashesMoveTowardTheBay() {
        let phase = AceLineDash.phase(for: .fromToolhead, time: 0.1)
        #expect(abs((phase ?? 0) - 2.4) < 0.0001)
    }

    @Test func phaseStaysWithinOnePeriodAtAnyTime() {
        for time in stride(from: 0.0, through: 3.0, by: 0.037) {
            for flow in [AceLineFlow.toToolhead, .fromToolhead] {
                let phase = AceLineDash.phase(for: flow, time: time) ?? -1
                #expect(phase >= 0 && phase <= 12)
            }
        }
    }

    @Test func lightAndDarkColours() {
        #expect(AceLineDash.isLight(colorHex: "FFFFFF"))
        #expect(AceLineDash.isLight(colorHex: "FDD835"))
        #expect(!AceLineDash.isLight(colorHex: "000000"))
        #expect(!AceLineDash.isLight(colorHex: "1E88E5"))
    }

    @Test func nilOrUnreadableColourCountsAsDark() {
        #expect(!AceLineDash.isLight(colorHex: nil))
        #expect(!AceLineDash.isLight(colorHex: "not a colour"))
    }
}
