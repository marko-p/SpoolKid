//
//  AceLinesTests.swift
//  SpoolKidTests
//
//  Purpose: Which ACE 2 Pro bays get a line to a printer toolhead, and the
//  kind, colour and flow of each line.
//

//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

import Testing
@testable import SpoolKid

private func lineBay(lane: Int, toolhead: Int? = 0, motion: AceBayMotion = .idle, filament: Bool = true) -> AceBay {
    AceBay(
        lane: lane, hasFilament: filament, motion: motion, isBlocked: false, error: nil,
        tagUID: nil, tagMaterial: nil, tagBrand: nil, tagColorHex: nil, materialSet: nil, toolhead: toolhead
    )
}

private func lineUnit(_ object: String, linked: Bool = true, bays: [AceBay]) -> AceUnit {
    AceUnit(
        object: object, name: nil, isLinked: linked, chamberC: nil, humidity: nil,
        dryer: AceDryer(state: .idle, targetC: nil, remainingMinutes: nil, durationMinutes: nil, fault: nil, mode: nil, humidityAllowed: false, lastTempC: nil, lastMinutes: nil),
        bays: bays
    )
}

/// The colour a test asks for: the bay's lane, so each line is traceable.
private func laneColor(_ unit: AceUnit, _ bay: AceBay) -> String? {
    "\(unit.object)-\(bay.lane)"
}

@Suite struct AceLinesTests {
    @Test func unmappedBayHasNoLine() {
        let status = AceStatus(units: [lineUnit("ace2k a", bays: [lineBay(lane: 1, toolhead: nil)])])
        #expect(AceLines.lines(for: status, colorHex: laneColor).isEmpty)
    }

    @Test func unlinkedUnitHasNoLines() {
        let status = AceStatus(units: [lineUnit("ace2k a", linked: false, bays: [lineBay(lane: 1), lineBay(lane: 2)])])
        #expect(AceLines.lines(for: status, colorHex: laneColor).isEmpty)
    }

    @Test func emptyBayIsEmptyKind() {
        let status = AceStatus(units: [lineUnit("ace2k a", bays: [lineBay(lane: 1, filament: false)])])
        let lines = AceLines.lines(for: status, colorHex: { _, _ in "00FF00" })
        #expect(lines.count == 1)
        #expect(lines[0].kind == .empty)
        #expect(lines[0].colorHex == nil)
        #expect(lines[0].toolhead == 0)
        #expect(lines[0].key == AceBayKey(unit: "ace2k a", lane: 1))
    }

    @Test func feederIsActiveOthersAlternate() {
        let status = AceStatus(units: [lineUnit("ace2k a", bays: [
            lineBay(lane: 1, motion: .following),
            lineBay(lane: 2),
        ])])
        let lines = AceLines.lines(for: status, colorHex: laneColor)
        #expect(lines.count == 2)
        #expect(lines[0].kind == .active)
        #expect(lines[0].colorHex == "ace2k a-1")
        #expect(lines[1].kind == .alternate)
        #expect(lines[1].colorHex == "ace2k a-2")
    }

    @Test func ambiguousToolheadHasNoActive() {
        let status = AceStatus(units: [lineUnit("ace2k a", bays: [
            lineBay(lane: 1, toolhead: 1),
            lineBay(lane: 2, toolhead: 1),
        ])])
        let lines = AceLines.lines(for: status, colorHex: laneColor)
        #expect(lines.map(\.kind) == [.alternate, .alternate])
    }

    @Test func flowFollowsMotion() {
        let expected: [(AceBayMotion, AceLineFlow)] = [
            (.loading, .toToolhead), (.feeding, .toToolhead), (.following, .none),
            (.unloading, .fromToolhead), (.rollingBack, .fromToolhead),
            (.idle, .none), (.other("weird"), .none),
        ]
        for (motion, flow) in expected {
            let status = AceStatus(units: [lineUnit("ace2k a", bays: [lineBay(lane: 1, motion: motion)])])
            #expect(AceLines.lines(for: status, colorHex: laneColor)[0].flow == flow)
        }
    }
}
