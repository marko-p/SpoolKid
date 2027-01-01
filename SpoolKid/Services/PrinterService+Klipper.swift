//
//  PrinterService+Klipper.swift
//  SpoolKid
//
//  Purpose: Assign and Clear on a Klipper printer that isn't a U1: what goes to
//  its heads or gates (`KlipperAssign`), and waiting for it to show.
//

//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

import Foundation

extension PrinterService {
    /// What the head row shows.
    var klipperHeads: [KlipperSlot] { klipper.heads(activeSpoolID: activeSpoolID) }
    /// Where a spool can be assigned: the gates, else the heads.
    var klipperTargets: [KlipperSlot] { klipper.targets(activeSpoolID: activeSpoolID) }

    private func sharesSpoolman(_ connectionTarget: String) -> Bool {
        usageRoute(connectionTarget: connectionTarget) == .spoolman
    }

    /// The Library spool at `slot`. Another Spoolman's number names no spool here.
    func librarySpool(at slot: KlipperSlot, in spools: [Spool], connectionTarget: String) -> Spool? {
        guard sharesSpoolman(connectionTarget) else { return nil }
        return slot.spoolID.flatMap { id in spools.first { $0.id == id } }
    }

    /// Why nothing can be changed now, at any place. A paused print allows it:
    /// a spool swapped after a runout is assigned then.
    private var klipperRefusal: KlipperAssignRefusal? {
        guard connection == .online else { return .offline }
        if case .printing = activity { return .printing }
        return nil
    }

    /// Whether Clear can be used now.
    var canChangeKlipperSlots: Bool { klipperRefusal == nil && !klipperWriting }

    /// Why Assign is off at `id`; nil when it can be used.
    func assignRefusal(for id: KlipperSlotID, connectionTarget: String) -> KlipperAssignRefusal? {
        if let klipperRefusal { return klipperRefusal }
        let plan = plan(KlipperFilament(spoolID: 0), to: id, connectionTarget: connectionTarget)
        return if case .refused(let reason) = plan { reason } else { nil }
    }

    /// Whether `id` will be told which spool it is, so its use can be tracked.
    func sendsSpoolID(to id: KlipperSlotID, connectionTarget: String) -> Bool {
        KlipperAssign.sendsSpoolID(to: id, state: klipper, sharesSpoolman: sharesSpoolman(connectionTarget))
    }

    private func plan(_ filament: KlipperFilament, to id: KlipperSlotID, connectionTarget: String) -> KlipperAssignPlan {
        KlipperAssign.plan(filament, to: id, state: klipper, sharesSpoolman: sharesSpoolman(connectionTarget), hasSpoolman: spoolmanServer != nil)
    }

    func assign(_ spool: Spool, to id: KlipperSlotID, connectionTarget: String) async -> KlipperAssignOutcome {
        if let klipperRefusal { return .refused(klipperRefusal.message) }
        let filament = KlipperFilament(spool: spool)
        let byID = sendsSpoolID(to: id, connectionTarget: connectionTarget)
        switch plan(filament, to: id, connectionTarget: connectionTarget) {
        case .refused(let reason): return .refused(reason.message)
        case .steps(let steps):
            // AFC drops a spool with no filament left, a moment after it showed it.
            let reads = if case .lane = id { 4 } else { 1 }
            return await perform(steps, holdingFor: reads) { KlipperAssign.isShown(filament, at: id, slots: $0, bySpoolID: byID) }
        }
    }

    func clear(_ id: KlipperSlotID) async -> KlipperAssignOutcome {
        if let klipperRefusal { return .refused(klipperRefusal.message) }
        return await perform(KlipperAssign.clearPlan(id, state: klipper)) { slots in
            slots.first { $0.id == id }?.spoolID == nil
        }
    }

    /// Sends the steps in order, stopping at the first the printer refuses, then
    /// waits up to about six seconds until its state shows the result, in
    /// `reads` readings in a row. Pull mode's gates go through Spoolman first, so they take longer.
    private func perform(_ steps: [KlipperAssignStep], holdingFor reads: Int = 1, until shown: ([KlipperSlot]) -> Bool) async -> KlipperAssignOutcome {
        guard !klipperWriting else { return .refused(Self.busyMessage) }
        klipperWriting = true
        defer { klipperWriting = false }
        let started = Date()
        do {
            for step in steps {
                switch step {
                case .gcode(let script):
                    guard let transport else { throw MoonrakerError.notConnected }
                    _ = try await transport.call("printer.gcode.script", params: ["script": script])
                case .activeSpool(let id):
                    try await setActiveSpool(id)
                    guard activeSpoolID == id else { return .notConfirmed }
                }
            }
        } catch {
            return .refused(error.localizedDescription)
        }
        if reads == 1, shown(klipperTargets) { return .confirmed }
        var held = 0
        for _ in 0..<20 {
            await rereadKlipper()
            held = shown(klipperTargets) ? held + 1 : 0
            if held == reads { return .confirmed }
            if held > 0 { continue }
            // Happy Hare reports some mistakes on the console and lets the command succeed.
            if let line = console.last(where: { $0.isError && $0.date >= started }) { return .refused(line.text) }
        }
        return .notConfirmed
    }
}
