//
//  FilamentPositionTests.swift
//  SpoolKidTests
//
//  Purpose: Where an ACE bay's filament is, from the channel states a U1 went through during a load on 2026-12-29.
//

//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

import Foundation
import Testing
@testable import SpoolKid

@MainActor
struct FilamentPositionTests {
    private let en = Locale(identifier: "en_US")

    private func bay(filament: Bool = true, motion: AceBayMotion = .idle, toolhead: Int? = 1, blocked: Bool = false) -> AceBay {
        AceBay(lane: 2, hasFilament: filament, motion: motion, isBlocked: blocked, error: nil, tagUID: nil, tagMaterial: nil,
               tagBrand: nil, tagColorHex: nil, materialSet: nil, toolhead: toolhead)
    }

    private func position(
        _ state: String, at: Bool? = false, action: String? = nil, error: String = "ok",
        bay: AceBay? = nil, inUse: Bool = true
    ) -> FilamentPosition? {
        let channel = FeedChannel(action: action ?? state, error: error, filamentDetected: true, state: state, atExtruder: at)
        return FilamentPosition.of(bay ?? self.bay(), channel: channel, isInUse: inUse)
    }

    @Test func aLoadGoesFromTheAceToTheToolhead() {
        #expect(position("preload_finish", action: "none") == .parked)
        #expect(position("load_homing") == .moving(1))
        #expect(position("load_feeding") == .moving(1))
        #expect(position("load_feeding", at: true) == .atToolhead(1))
        #expect(position("load_heating", at: true) == .atToolhead(1))
        #expect(position("load_extruding", at: true) == .atToolhead(1))
        #expect(position("load_flushing", at: true) == .atToolhead(1))
        #expect(position("load_finish", at: true) == .loaded(1))
        #expect(position("load_finish", at: true, action: "none") == .loaded(1))
    }

    @Test func anUnloadReturnsToTheAce() {
        #expect(position("unload_heating", at: true) == .returning)
        #expect(position("unload_doing") == .returning)
        #expect(position("unload_finish") == .parked)
    }

    @Test func aFailureSaysOnlyWhatTheSensorKnows() {
        #expect(position("load_fail") == .stoppedBefore(1))
        #expect(position("load_fail", at: true) == .atToolhead(1))
        #expect(position("load_fail", at: nil) == nil)
        #expect(position("load_feeding", error: "jam") == .stoppedBefore(1))
    }

    @Test func anUnknownPlaceIsNotGuessed() {
        #expect(position("wait_insert", action: "none") == nil)
        #expect(position("wait_insert", at: true, action: "none") == .atToolhead(1))
        #expect(FilamentPosition.of(bay(), channel: nil, isInUse: true) == nil)
        #expect(position("load_finish", at: true, bay: bay(filament: false)) == nil)
    }

    @Test func aBayTheToolheadDoesNotUseIsParked() {
        #expect(position("load_finish", at: true, inUse: false) == .parked)
        #expect(FilamentPosition.of(bay(toolhead: nil), channel: nil, isInUse: false) == .parked)
        #expect(FilamentPosition.of(bay(motion: .loading, toolhead: nil), channel: nil, isInUse: false) == nil)
    }

    @Test func theAcesOwnMotionKeepsItsWord() {
        #expect(position("preload_finish", action: "none", bay: bay(motion: .unloading)) == nil)
        #expect(position("load_feeding", bay: bay(motion: .other("feeding"))) == .moving(1))
    }

    // MARK: - Text

    @Test func theTextNamesTheToolhead() {
        let expected: [(FilamentPosition, String, String)] = [
            (.parked, "Parked in ACE", "Parked"), (.moving(1), "Moving to T2", "Moving"),
            (.atToolhead(1), "At T2", "At toolhead"), (.loaded(1), "Loaded in T2", "Loaded"),
            (.returning, "Returning to ACE", "Returning"), (.stoppedBefore(1), "Stopped before T2", "Stopped"),
        ]
        for (position, long, short) in expected {
            #expect(AceText.position(position, locale: en) == long)
            #expect(AceText.bayState(bay(), position: position, locale: en) == long)
            #expect(AceText.bayState(bay(), position: position, short: true, locale: en) == short)
        }
    }

    @Test func aProblemOrAnEmptyBayComesBeforeThePosition() {
        #expect(AceText.bayState(bay(blocked: true), position: .parked, locale: en) == "Blocked")
        #expect(AceText.bayState(bay(filament: false), position: .loaded(1), locale: en) == "Empty")
        #expect(AceText.bayState(bay(), locale: en) == "Ready")
    }
}
