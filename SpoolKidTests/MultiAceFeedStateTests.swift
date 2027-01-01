//
//  MultiAceFeedStateTests.swift
//  SpoolKidTests
//
//  Purpose: What multiACE's own state adds to a toolhead's feed channel, its
//  label and its dryer, from states a U1 reported on 2026-12-29.
//

//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

import Testing
@testable import SpoolKid

@MainActor
struct MultiAceFeedStateTests {
    private func ace(
        mode: String = "multi", source: [String: Any] = [:], manual: [String: Any] = [:],
        slotStatus: String = "ready", boundColor: String = "CBC6B8", dryerState: String = "idle"
    ) -> AceStatus {
        MultiAceStatus.parse([
            "api_version": 1, "mode": mode, "head_source": source, "head_manual": manual,
            "spool_mode": "spoolman", "spool_binding": ["0_1": "26"],
            "spools": ["26": ["spoolman_id": "56", "color": boundColor]],
            "aces": [[
                "idx": 0, "unit_present": true, "connected": true,
                "dryer_status": ["state": dryerState, "fault": dryerState == "fault" ? "lid" : ""],
                "slots": [
                    ["index": 0, "status": "empty"],
                    ["index": 1, "status": slotStatus, "rfid": 2, "uid": "045B1356C92A81", "material": "PLA", "color": [203, 198, 184]],
                ],
            ] as [String: Any]],
        ])
    }

    private let source: [String: Any] = ["1": ["ace_index": 0, "slot": 1]]

    private func channel(_ state: String, atExtruder: Bool? = false, detected: Bool = true) -> FeedChannel {
        FeedChannel(action: "none", error: "ok", filamentDetected: detected, state: state, atExtruder: atExtruder)
    }

    private func resolved(_ channel: FeedChannel, toolhead: Int = 1, _ ace: AceStatus) -> String? {
        FeedChannels.resolve([toolhead: channel], ace: ace)[toolhead]?.state
    }

    private func actions(_ channel: FeedChannel, _ ace: AceStatus) -> [FeedControlsAction] {
        FeedControlsPlan.actions(
            channel: FeedChannels.resolve([1: channel], ace: ace)[1], sensorLoaded: true,
            bay: ace.bay(feeding: 1), activity: .idle, running: false
        )
    }

    // MARK: - Feed channel

    @Test func aFilledBayOffersLoadAlthoughTheChannelWaitsForAnInsert() {
        #expect(actions(channel("wait_insert"), ace()) == [.load, .eject])
    }

    @Test func afterARestartALoadedHeadOffersUnload() {
        #expect(actions(channel("wait_insert", atExtruder: true), ace(source: source)) == [.unload])
    }

    @Test func filamentOfUnknownOriginAtTheHeadIsNotGuessed() {
        #expect(resolved(channel("wait_insert", atExtruder: true), ace()) == "wait_insert")
        #expect(resolved(channel("wait_insert", atExtruder: false), ace(source: source)) == "wait_insert")
    }

    @Test func anEmptyOrBusyBayStaysWaiting() {
        #expect(resolved(channel("wait_insert", detected: false), ace(slotStatus: "empty")) == "wait_insert")
        #expect(resolved(channel("wait_insert"), ace(slotStatus: "preload")) == "wait_insert")
    }

    @Test func aHeadNoBayFeedsKeepsItsChannel() {
        #expect(resolved(channel("wait_insert"), ace(mode: "normal")) == "wait_insert")
        #expect(resolved(channel("wait_insert"), ace(manual: ["1": true])) == "wait_insert")
        #expect(resolved(channel("wait_insert"), AceStatus(units: [])) == "wait_insert")
    }

    @Test func everyOtherChannelStateIsKept() {
        for state in ["preload_finish", "load_feeding", "load_finish", "load_fail", "unload_doing", ""] {
            #expect(resolved(channel(state), ace()) == state, "\(state)")
        }
    }

    @Test func theChannelReadsTheExtruderSensor() {
        let parsed = FeedChannels.parse(
            status: ["filament_feed left": ["extruder1": ["channel_state": "load_heating", "filament_at_extruder": true], "extruder0": ["channel_state": "wait_insert"]]],
            toolheadCount: 2
        )
        #expect(parsed[1]?.atExtruder == true)
        #expect(parsed[0]?.atExtruder == nil)
    }

    // MARK: - Bound spool

    private func head(_ color: String, spoolID: Int? = nil) -> ToolheadState {
        ToolheadState(index: 1, material: "PLA", vendor: "Bambu Lab", colorHexes: [color], alpha: 255,
                      isLoaded: true, isOfficial: false, spoolID: spoolID)
    }

    @Test func aBoundSpoolReadsSpoolmanNotAceTag() {
        #expect(AceSpoolOffer.source(for: head("CBC6B8"), bay: ace().bay(feeding: 1), ace: ace()) == .spoolman)
    }

    @Test func aDifferentAssignedSpoolIsTheBoundOne() {
        let assigned = ace(boundColor: "d3c1c0")
        #expect(assigned.boundSpoolID(for: head("D3C1C0")) == 56)
        #expect(AceSpoolOffer.source(for: head("D3C1C0"), bay: assigned.bay(feeding: 1), ace: assigned) == .spoolman)
    }

    @Test func dataThatIsNotTheBoundSpoolsKeepsItsLabel() {
        let other = ace(boundColor: "112233")
        #expect(other.boundSpoolID(for: head("CBC6B8")) == nil)
        #expect(AceSpoolOffer.source(for: head("CBC6B8"), bay: other.bay(feeding: 1), ace: other) == .aceTag)
        #expect(AceSpoolOffer.source(for: head("445566"), bay: other.bay(feeding: 1), ace: other) == .byHand)
    }

    // MARK: - Dryer

    @Test func aFaultedMultiAceDryerOffersStart() {
        #expect(ace(dryerState: "fault").units[0].offersDryStart)
        #expect(ace(dryerState: "idle").units[0].offersDryStart)
        #expect(!ace(dryerState: "heating").units[0].offersDryStart)
        #expect(!ace(dryerState: "cooldown").units[0].offersDryStart)
    }

    @Test func aFaultedAce2kDryerIsClearedFirst() {
        let status = AceStatus.parse(status: ["ace2k_units": ["units": ["ace2k a"]], "ace2k a": ["dryer": ["state": "fault"]]])
        #expect(status.units.first?.offersDryStart == false)
    }
}
