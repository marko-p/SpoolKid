//
//  FeedChannel.swift
//  SpoolKid
//
//  Purpose: The U1's filament_feed left and right Moonraker objects, one feed
//  channel per toolhead, and the phase of each channel's Load or Unload. Field
//  shapes and the action states were read from a live U1 on 2026-11-30.
//

//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

import Foundation

nonisolated struct FeedChannel: Equatable, Sendable {
    /// The channel's action state, such as "load_feeding" or "unload_finish".
    let action: String
    /// The channel's error code; "ok" when there is none, and `malformedError`
    /// when the printer sent a value that is not a string.
    let error: String
    /// Whether the feeder sees filament at this channel.
    let filamentDetected: Bool
    /// The channel's overall state: "load_finish" with filament at the head,
    /// "preload_finish" with filament waiting at the feeder, "wait_insert"
    /// with none, and the in-between states. Empty when the printer sent none.
    let state: String
    /// Whether filament reaches the toolhead's extruder; nil when the printer doesn't say.
    let atExtruder: Bool?

    init(action: String, error: String, filamentDetected: Bool, state: String = "", atExtruder: Bool? = nil) {
        self.action = action
        self.error = error
        self.filamentDetected = filamentDetected
        self.state = state
        self.atExtruder = atExtruder
    }

    /// Stands in for an error value of the wrong JSON type. Any error other
    /// than "ok" fails the phase, so a malformed error can never read as success.
    static let malformedError = "malformed_error"

    /// Whether the filament reaches the toolhead, from `channel_state`: only
    /// "load_finish" is loaded. `print_task_config.filament_exist` is the
    /// feeder's presence, not the head's (it flips with the bay's insert), so
    /// the channel decides. Nil when the printer sent no state.
    var headLoaded: Bool? {
        state.isEmpty ? nil : state == "load_finish"
    }

    /// Filament waits at the feeder and can be loaded: detected, and the state
    /// is neither "wait_insert" (nothing taken in yet) nor "preload_feeding"
    /// (still being pulled in).
    var hasFilamentToLoad: Bool {
        filamentDetected && state != "wait_insert" && state != "preload_feeding"
    }

    var phase: FeedPhase {
        if action.hasSuffix("_fail") {
            return .failed(error.isEmpty || error == "ok" ? action : error)
        }
        if !error.isEmpty, error != "ok" {
            return .failed(error)
        }
        if action.hasPrefix("load_") {
            return action.hasSuffix("_finish") ? .loaded : .loading
        }
        if action.hasPrefix("unload_") {
            return action.hasSuffix("_finish") ? .unloaded : .unloading
        }
        return .idle
    }
}

nonisolated enum FeedPhase: Equatable, Sendable {
    case idle, loading, unloading, loaded, unloaded
    case failed(String)
}

nonisolated enum FeedChannels {
    static let objects = ["filament_feed left", "filament_feed right"]

    /// One channel per toolhead, keyed by the 0-based toolhead. Toolhead n is
    /// the key "extruder<n>" inside either object; the left object wins if both
    /// report it.
    static func parse(status: [String: [String: Any]], toolheadCount: Int) -> [Int: FeedChannel] {
        var channels: [Int: FeedChannel] = [:]
        for object in objects {
            guard let fields = status[object] else { continue }
            for toolhead in 0..<max(toolheadCount, 0) where channels[toolhead] == nil {
                guard let channel = fields["extruder\(toolhead)"] as? [String: Any] else { continue }
                channels[toolhead] = FeedChannel(
                    action: channel["channel_action_state"] as? String ?? "",
                    error: channelError(channel["channel_error"]),
                    filamentDetected: channel["filament_detected"] as? Bool == true,
                    state: channel["channel_state"] as? String ?? "",
                    atExtruder: channel["filament_at_extruder"] as? Bool
                )
            }
        }
        return channels
    }

    /// Under multiACE a channel reads "wait_insert" after every restart, and
    /// a spool put into the ACE doesn't move it on, so there multiACE's own
    /// state decides: a head with a source is loaded, and an idle filled bay
    /// waits to be loaded. Filament at the extruder that no source explains
    /// (or a source without filament there) is left as it is, never guessed.
    static func resolve(_ channels: [Int: FeedChannel], ace: AceStatus) -> [Int: FeedChannel] {
        guard let multi = ace.multiAce else { return channels }
        return Dictionary(uniqueKeysWithValues: channels.map { toolhead, channel in
            guard channel.state == "wait_insert", multi.feeds(toolhead) else { return (toolhead, channel) }
            let state: String
            if multi.headSource[toolhead] != nil {
                guard channel.atExtruder != false else { return (toolhead, channel) }
                state = "load_finish"
            } else {
                guard channel.atExtruder != true, channel.filamentDetected,
                      let bay = ace.bay(feeding: toolhead), bay.hasFilament, bay.motion == .idle else { return (toolhead, channel) }
                state = "preload_finish"
            }
            return (toolhead, FeedChannel(
                action: channel.action, error: channel.error, filamentDetected: channel.filamentDetected,
                state: state, atExtruder: channel.atExtruder
            ))
        })
    }

    /// Absent or null means no error. A string is the error code. Anything
    /// else is malformed, which fails the phase rather than reading as success.
    private static func channelError(_ value: Any?) -> String {
        guard let value, !(value is NSNull) else { return "ok" }
        return (value as? String) ?? FeedChannel.malformedError
    }
}
