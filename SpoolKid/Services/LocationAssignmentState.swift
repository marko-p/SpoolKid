//
//  LocationAssignmentState.swift
//  SpoolKid
//
//  Purpose: The guided assignment session's decision surface, as a pure value.
//  No SwiftUI and no NFC, so the auto-chain and the sticky location slot are
//  testable without hardware.
//
//  Two rules earn their own tests. The location slot is STICKY — a commit
//  clears the spool and keeps the shelf, which is what makes stocking a shelf
//  one scan per spool instead of two. And the auto-chain into a location scan
//  fires only while the location slot is EMPTY, so it does the spool→location
//  chain on the first pass and then stops asking for a tag the session already
//  holds.
//
//  A printer slot (issue #1) is not sticky: a slot holds one spool, so after
//  a spool is mounted the slot clears too, and the next spool asks again.
//

//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

import Foundation

nonisolated struct LocationAssignmentState: Equatable, Sendable {
    nonisolated struct SpoolSlot: Equatable, Sendable {
        let id: Int
        let label: String
    }

    nonisolated struct LocationSlot: Equatable, Sendable {
        let name: String
        /// Set when the "location" is a Bambu printer slot: the commit mounts
        /// the spool through BamBuddy instead of setting a Spoolman location.
        let printerSlot: BambuSlot?

        init(name: String, printerSlot: BambuSlot? = nil) {
            self.name = name
            self.printerSlot = printerSlot
        }
    }

    nonisolated struct Assignment: Equatable, Sendable {
        let spoolId: Int
        let spoolLabel: String
        let locationName: String
        let printerSlot: BambuSlot?

        init(spoolId: Int, spoolLabel: String, locationName: String, printerSlot: BambuSlot? = nil) {
            self.spoolId = spoolId
            self.spoolLabel = spoolLabel
            self.locationName = locationName
            self.printerSlot = printerSlot
        }
    }

    nonisolated enum Target: Equatable, Sendable {
        case spool
        case location
    }

    nonisolated enum Event: Equatable, Sendable {
        case beganScanning(Target)
        case cancelledScan
        case gotSpool(SpoolSlot)
        case gotLocation(LocationSlot)
        case clearedSpool
        case clearedLocation
        case assignmentSucceeded
        case assignmentFailed
    }

    nonisolated enum Effect: Equatable, Sendable {
        case none
        /// The auto-chain: a spool arrived and no shelf is held yet.
        case startLocationScan
        /// Both slots are filled — the caller performs the write and reports
        /// back with `.assignmentSucceeded` or `.assignmentFailed`.
        case commit(Assignment)
    }

    private(set) var spool: SpoolSlot?
    private(set) var location: LocationSlot?
    private(set) var scanning: Target?
    private(set) var assignments: [Assignment] = []

    /// The single source of guidance. Everything the sheet tells the user comes
    /// from here, so there is exactly one place where "what do I do next" is
    /// decided.
    var statusLine: String {
        if let scanning {
            return scanning == .spool
                ? String(localized: "Hold your iPhone near a spool tag", comment: "Status line in the location assignment sheet while scanning for a spool tag.")
                : String(localized: "Hold your iPhone near a location tag", comment: "Status line in the location assignment sheet while scanning for a location tag.")
        }
        switch (spool, location) {
        case (nil, nil):
            if let last = assignments.last, last.printerSlot != nil {
                return String(localized: "Mounted \(last.spoolLabel) in \(last.locationName) · present the next spool", comment: "Status line after a spool was mounted in a printer slot. First %@ is the spool name, second %@ the slot name.")
            }
            return String(localized: "Present a spool tag, or choose a spool", comment: "Status line in the location assignment sheet before anything is chosen.")
        case (let spool?, nil):
            let label = spool.label
            return String(localized: "\(label) · now present a location tag", comment: "Status line in the location assignment sheet after a spool is chosen. %@ is the spool name.")
        case (nil, let location?):
            if let last = assignments.last {
                return String(localized: "Assigned \(last.spoolLabel) to \(last.locationName) · present the next spool", comment: "Status line after a spool was assigned to a location. First %@ is the spool name, second %@ the location name.")
            }
            let name = location.name
            return String(localized: "\(name) · present a spool tag, or choose a spool", comment: "Status line in the location assignment sheet once a location is chosen. %@ is the location name.")
        case (let spool?, let location?):
            let label = spool.label
            let name = location.name
            if location.printerSlot != nil {
                return String(localized: "Mounting \(label) in \(name)…", comment: "Status line while a spool is being mounted in a printer slot. First %@ is the spool name, second %@ the slot name.")
            }
            return String(localized: "Assigning \(label) to \(name)…", comment: "Status line while a spool is being assigned to a location. First %@ is the spool name, second %@ the location name.")
        }
    }

    @discardableResult
    static func reduce(_ state: inout LocationAssignmentState, _ event: Event) -> Effect {
        switch event {
        case .beganScanning(let target):
            state.scanning = target
            return .none

        case .cancelledScan:
            state.scanning = nil
            return .none

        case .gotSpool(let slot):
            state.scanning = nil
            state.spool = slot
            guard let location = state.location else { return .startLocationScan }
            return .commit(Assignment(
                spoolId: slot.id, spoolLabel: slot.label, locationName: location.name,
                printerSlot: location.printerSlot
            ))

        case .gotLocation(let slot):
            state.scanning = nil
            state.location = slot
            guard let spool = state.spool else { return .none }
            return .commit(Assignment(
                spoolId: spool.id, spoolLabel: spool.label, locationName: slot.name,
                printerSlot: slot.printerSlot
            ))

        case .clearedSpool:
            state.spool = nil
            return .none

        case .clearedLocation:
            state.location = nil
            return .none

        case .assignmentSucceeded:
            if let spool = state.spool, let location = state.location {
                state.assignments.append(Assignment(
                    spoolId: spool.id, spoolLabel: spool.label, locationName: location.name,
                    printerSlot: location.printerSlot
                ))
            }
            // The shelf stays. That is the whole point. A printer slot does
            // not: it now holds this spool, and a second one would replace it.
            state.spool = nil
            if state.location?.printerSlot != nil { state.location = nil }
            return .none

        case .assignmentFailed:
            // Both slots survive so the user can simply try again — clearing
            // them would make a transient server failure cost two scans.
            return .none
        }
    }
}
