//
//  FeedBatch.swift
//  SpoolKid
//
//  Purpose: The rules of a batch Load or Unload on several toolheads, as the
//  U1 screen runs it (`AUTO_FEEDING_BATCH`): which toolheads can take part,
//  the steps in order with the channel state that ends each, and the short
//  label of the step a toolhead is on. Captured from the U1 on 2026-12-02.
//

//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

import Foundation

nonisolated enum FeedBatchKind: Equatable, Sendable {
    case load, unload
}

/// One command of a batch and the channel state that ends it.
nonisolated struct FeedBatchStep: Equatable, Sendable {
    let toolhead: Int
    let gcode: String
    /// The `channel_action_state` that ends this step.
    let finish: String
    /// The prefix every action state of this step's kind starts with.
    let activePrefix: String
    /// Whether this step finishes its toolhead (unload's prepare does not).
    let endsToolhead: Bool

    /// Whether the channel's action shows this step under way: a state of its
    /// kind that is neither a finish nor a failure. The U1 screen sends an
    /// unload's doing stage itself (live pass 2026-12-03), so the app checks
    /// this before sending a step and sends nothing when it holds.
    func isStarted(by action: String) -> Bool {
        action.hasPrefix(activePrefix) && !action.hasSuffix("_finish") && !action.hasSuffix("_fail")
    }
}

nonisolated enum FeedBatch {
    /// Load: one step per toolhead, ended by `load_finish`. Unload: a prepare
    /// step ended by `unload_heat_finish` (the nozzle is hot), then a doing
    /// step ended by `unload_finish`. Toolheads run in ascending order.
    static func steps(_ kind: FeedBatchKind, toolheads: [Int]) -> [FeedBatchStep] {
        let order = Array(Set(toolheads)).sorted()
        var steps: [FeedBatchStep] = []
        for (position, toolhead) in order.enumerated() {
            let next = position + 1 < order.count ? order[position + 1] : nil
            switch kind {
            case .load:
                steps.append(FeedBatchStep(
                    toolhead: toolhead, gcode: PrinterCommands.batchLoad(toolhead: toolhead, next: next),
                    finish: "load_finish", activePrefix: "load_", endsToolhead: true
                ))
            case .unload:
                steps.append(FeedBatchStep(
                    toolhead: toolhead, gcode: PrinterCommands.batchUnloadPrepare(toolhead: toolhead, next: next),
                    finish: "unload_heat_finish", activePrefix: "unload_", endsToolhead: false
                ))
                steps.append(FeedBatchStep(
                    toolhead: toolhead, gcode: PrinterCommands.batchUnloadDoing(toolhead: toolhead),
                    finish: "unload_finish", activePrefix: "unload_", endsToolhead: true
                ))
            }
        }
        return steps
    }

    /// A toolhead can join a batch when its own sheet would offer that action:
    /// Load (not Set Filament, which the printer would refuse) or Unload.
    static func isEligible(
        _ kind: FeedBatchKind, channel: FeedChannel?, sensorLoaded: Bool, bay: AceBay?,
        activity: PrinterActivity, running: Bool
    ) -> Bool {
        let actions = FeedControlsPlan.actions(
            channel: channel, sensorLoaded: sensorLoaded, bay: bay, activity: activity, running: running
        )
        return actions.contains(kind == .load ? .load : .unload)
    }

    /// Why a toolhead can't join a batch, shown under its dash; nil when it can,
    /// or while a print runs (the bar's buttons are off then anyway).
    static func exclusionReason(
        _ kind: FeedBatchKind, channel: FeedChannel?, sensorLoaded: Bool, bay: AceBay?,
        activity: PrinterActivity, running: Bool
    ) -> String? {
        if activity.blocksWrites { return nil }
        if isEligible(kind, channel: channel, sensorLoaded: sensorLoaded, bay: bay, activity: activity, running: running) { return nil }
        if FeedControlsPlan.isRunning(channel: channel, tracked: running) {
            return String(localized: "Busy (batch toolhead)", defaultValue: "Busy", comment: "Printer tab, batch Load or Unload: under a toolhead that can't be ticked because it is already loading, unloading or ejecting.")
        }
        let loaded = FeedControlsPlan.headLoaded(channel: channel, sensorLoaded: sensorLoaded)
        switch kind {
        case .load:
            if loaded {
                return String(localized: "Already loaded", comment: "Printer tab, batch Load: under a toolhead that can't be ticked because filament is already in it.")
            }
            let actions = FeedControlsPlan.actions(channel: channel, sensorLoaded: sensorLoaded, bay: bay, activity: activity, running: running)
            if actions.contains(.setFilament) {
                return String(localized: "Set filament first", comment: "Printer tab, batch Load: under a toolhead that can't be ticked because the ACE couldn't read its spool's material; set it in the toolhead's sheet or on the printer.")
            }
            return String(localized: "No filament", comment: "Printer tab, batch Load: under a toolhead that can't be ticked because no filament waits at its feeder.")
        case .unload:
            return String(localized: "Not loaded", comment: "Printer tab, batch Unload: under a toolhead that can't be ticked because it holds no filament.")
        }
    }

    /// The short name of what a channel is doing, nil when it is not mid-step.
    static func stepLabel(action: String) -> String? {
        switch action {
        case "load_homing", "load_picking", "unload_homing", "unload_picking":
            String(localized: "Preparing", comment: "Printer tab, batch Load or Unload: the toolhead is being homed and picked up.")
        case "load_heating", "unload_heating":
            String(localized: "Heating (batch step)", defaultValue: "Heating", comment: "Printer tab, batch Load or Unload: the toolhead's nozzle is heating.")
        case "load_feeding", "load_extruding":
            String(localized: "Loading (batch step)", defaultValue: "Loading", comment: "Printer tab, batch Load: filament is being fed into the toolhead.")
        case "load_flushing":
            String(localized: "Purging", comment: "Printer tab, batch Load: the toolhead purges the old filament.")
        case "unload_heat_finish", "unload_doing":
            String(localized: "Unloading (batch step)", defaultValue: "Unloading", comment: "Printer tab, batch Unload: filament is being pulled out of the toolhead.")
        default:
            nil
        }
    }
}

/// How a batch ended.
nonisolated enum FeedBatchOutcome: Equatable, Sendable {
    /// Every chosen toolhead finished.
    case done
    /// The user's Cancel ended it after this toolhead (nil: before any finished).
    case stopped(after: Int?)
    /// This toolhead's step failed or was refused; the batch went no further.
    case failed(toolhead: Int?, reason: String)
    /// The connection dropped; the printer may still be working.
    case interrupted
}

/// A batch in flight, or ended and still shown until dismissed.
nonisolated struct FeedBatchRun: Equatable, Sendable {
    let kind: FeedBatchKind
    /// The chosen toolheads, ascending.
    let toolheads: [Int]
    var finished: Set<Int> = []
    /// The toolhead whose step runs now.
    var current: Int?
    /// Cancel was tapped: no further toolhead is started.
    var stopping = false
    /// Set when the batch ended.
    var outcome: FeedBatchOutcome?
}
