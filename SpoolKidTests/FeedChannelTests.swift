//
//  FeedChannelTests.swift
//  SpoolKidTests
//
//  Purpose: The U1's filament_feed left and right objects, parsed from
//  Moonraker status into one feed channel per toolhead.
//

import Foundation
import Testing
@testable import SpoolKid

/// One channel as a filament_feed object reports it.
private func ch(_ action: String, error: String = "ok", detected: Bool = true,
                channelState: String = "idle") -> [String: Any] {
    [
        "channel_action_state": action,
        "channel_error": error,
        "filament_detected": detected,
        "channel_state": channelState,
    ]
}

@Test func channelsAreFoundInEitherFeeder() {
    let status: [String: [String: Any]] = [
        "filament_feed left": ["extruder0": ch("load_finish"), "extruder1": ch("load_finish")],
        "filament_feed right": ["extruder2": ch("wait_insert", detected: false), "extruder3": ch("load_finish")],
    ]
    let channels = FeedChannels.parse(status: status, toolheadCount: 4)
    #expect(channels.count == 4)
    #expect(channels[2]?.filamentDetected == false)
    #expect(channels[0]?.phase == .loaded)
    #expect(channels[3]?.phase == .loaded)
}

@Test func channelsBeyondTheToolheadCountAreIgnored() {
    let status: [String: [String: Any]] = [
        "filament_feed left": ["extruder0": ch("load_finish"), "extruder7": ch("load_finish")],
    ]
    let channels = FeedChannels.parse(status: status, toolheadCount: 4)
    #expect(Set(channels.keys) == [0])
}

@Test func missingFeedObjectsGiveNoChannels() {
    #expect(FeedChannels.parse(status: [:], toolheadCount: 4).isEmpty)
}

@Test func phasesFollowTheActionState() {
    let expected: [(String, FeedPhase)] = [
        ("load_feeding", .loading), ("load_picking", .loading), ("load_heating", .loading),
        ("load_extruding", .loading), ("load_flushing", .loading),
        ("unload_homing", .unloading), ("unload_picking", .unloading), ("unload_heating", .unloading),
        ("unload_doing", .unloading),
        ("load_finish", .loaded), ("unload_finish", .unloaded),
        ("wait_insert", .idle), ("preload_feeding", .idle), ("preload_finish", .idle),
    ]
    for (action, phase) in expected {
        let channel = FeedChannel(action: action, error: "ok", filamentDetected: true)
        #expect(channel.phase == phase, "\(action)")
    }
}

@Test func aFailOrAnErrorIsFailed() {
    #expect(FeedChannel(action: "load_fail", error: "distance", filamentDetected: true).phase == .failed("distance"))
    #expect(FeedChannel(action: "load_finish", error: "general", filamentDetected: true).phase == .failed("general"))
}

@Test func theActionStateWinsOverTheChannelState() {
    let status: [String: [String: Any]] = [
        "filament_feed right": ["extruder0": ch("unload_finish", channelState: "preload_finish")],
    ]
    #expect(FeedChannels.parse(status: status, toolheadCount: 4)[0]?.phase == .unloaded)
}

@Test func unknownInFlightStatesAreLoadingOrUnloading() {
    #expect(FeedChannel(action: "load_homing", error: "ok", filamentDetected: true).phase == .loading)
    #expect(FeedChannel(action: "unload_cutting", error: "ok", filamentDetected: true).phase == .unloading)
}

@Test func unloadFailIsFailed() {
    #expect(FeedChannel(action: "unload_fail", error: "ok", filamentDetected: true).phase == .failed("unload_fail"))
}

@Test func aMalformedErrorFailsALoadRatherThanReadingAsLoaded() {
    let status: [String: [String: Any]] = [
        "filament_feed left": ["extruder0": ["channel_action_state": "load_finish",
                                             "channel_error": 3,
                                             "filament_detected": true]],
    ]
    let phase = FeedChannels.parse(status: status, toolheadCount: 4)[0]?.phase
    #expect(phase == .failed(FeedChannel.malformedError))
    #expect(phase != .loaded)
}

@Test func anAbsentOrNullErrorIsOk() {
    let status: [String: [String: Any]] = [
        "filament_feed left": [
            "extruder0": ["channel_action_state": "load_finish", "channel_error": NSNull()],
            "extruder1": ["channel_action_state": "unload_finish"],
        ],
    ]
    let channels = FeedChannels.parse(status: status, toolheadCount: 4)
    #expect(channels[0]?.phase == .loaded)
    #expect(channels[1]?.phase == .unloaded)
}

@Test func wrongTypedFieldsReadAsAbsent() {
    let status: [String: [String: Any]] = [
        "filament_feed left": ["extruder0": [
            "channel_action_state": 3,
            "channel_error": NSNull(),
            "filament_detected": "yes",
        ]],
    ]
    let channel = FeedChannels.parse(status: status, toolheadCount: 4)[0]
    #expect(channel?.action == "")
    #expect(channel?.filamentDetected == false)
    #expect(channel?.phase == .idle)
}

@Test func theChannelStateIsParsed() {
    let status: [String: [String: Any]] = [
        "filament_feed right": ["extruder3": ch("unload_finish", channelState: "preload_finish")],
    ]
    let channel = FeedChannels.parse(status: status, toolheadCount: 4)[3]
    #expect(channel?.state == "preload_finish")
    #expect(channel?.headLoaded == false)
    #expect(channel?.hasFilamentToLoad == true)
}

@Test func onlyLoadFinishIsALoadedHead() {
    // The capture's channel_state sequences for T4 (20:51 to 22:03).
    let loaded = ["load_finish"]
    let notLoaded = ["wait_insert", "preload_feeding", "preload_finish", "load_homing", "load_picking",
                     "load_feeding", "load_fail", "unload_homing", "unload_picking", "unload_heating", "unload_doing"]
    for state in loaded {
        #expect(FeedChannel(action: "", error: "ok", filamentDetected: true, state: state).headLoaded == true, "\(state)")
    }
    for state in notLoaded {
        #expect(FeedChannel(action: "", error: "ok", filamentDetected: true, state: state).headLoaded == false, "\(state)")
    }
    #expect(FeedChannel(action: "", error: "ok", filamentDetected: true, state: "").headLoaded == nil)
}

@Test func filamentToLoadNeedsADetectedFilamentPastWaitingAndPreloading() {
    func toLoad(_ state: String, detected: Bool = true) -> Bool {
        FeedChannel(action: "", error: "ok", filamentDetected: detected, state: state).hasFilamentToLoad
    }
    #expect(toLoad("preload_finish"))
    #expect(toLoad("load_fail"))
    #expect(!toLoad("wait_insert"))
    #expect(!toLoad("preload_feeding"))
    #expect(!toLoad("preload_finish", detected: false))
}

@Test func aMissingOrWrongTypedChannelStateIsEmpty() {
    let status: [String: [String: Any]] = [
        "filament_feed left": ["extruder0": ["channel_action_state": "load_finish"],
                               "extruder1": ["channel_state": 3]],
    ]
    let channels = FeedChannels.parse(status: status, toolheadCount: 4)
    #expect(channels[0]?.state == "")
    #expect(channels[1]?.state == "")
}
