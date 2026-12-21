//
//  MultiAceBind.swift
//  SpoolKid
//
//  Purpose: What Assign does to multiACE's spool table. Beside the toolhead
//  write, multiACE binds the Spoolman spool to the bay feeding that head (or
//  to the head itself for a manual or feeder head), so it counts usage there.
//  Pure: decides from the `ace` state; `PrinterService.bindMultiAce` sends it.
//

//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

import Foundation

nonisolated struct AceBayKeyWire: Equatable, Sendable {
    /// `aces[].idx`, 0-based: the `ACE=` value.
    let ace: Int
    /// 0-based: the `SLOT=` value.
    let slot: Int

    /// The `spool_binding` key, "<ace>_<slot>".
    var bindingKey: String { "\(ace)_\(slot)" }

    init(ace: Int, slot: Int) {
        self.ace = ace
        self.slot = slot
    }

    init?(bindingKey: String) {
        let parts = bindingKey.split(separator: "_")
        guard parts.count == 2, let ace = Int(parts[0]), let slot = Int(parts[1]) else { return nil }
        self.init(ace: ace, slot: slot)
    }
}

nonisolated enum MultiAceBindTarget: Equatable, Sendable {
    case bay(ace: Int, slot: Int)
    case head(Int)
}

nonisolated enum MultiAceBindPlan: Equatable, Sendable {
    /// Not multiACE, or multiACE keeps no Spoolman-linked table: Assign is the toolhead write alone.
    case none
    /// multiACE links a different Spoolman, so a bind would name a spool it can't match.
    case otherSpoolman
    /// `existingID`: multiACE's own id of the entry already linked to the spool, nil when there is none.
    /// `clearFirst`: another bay holding that entry, cleared before it binds here.
    case bind(target: MultiAceBindTarget, existingID: String?, clearFirst: AceBayKeyWire?)
}

nonisolated enum MultiAceBind {
    static func plan(ace: AceStatus, toolhead: Int, spoolID: Int, connectionTarget: String) -> MultiAceBindPlan {
        guard let multi = ace.multiAce, multi.spoolMode == "spoolman" else { return .none }
        guard let target = target(ace: ace, multi: multi, toolhead: toolhead) else { return .none }
        guard PrinterService.sharesSpoolman(printerServer: multi.spoolmanURL, connectionTarget: connectionTarget) else {
            return .otherSpoolman
        }
        let existing = multi.entryID(forSpoolmanID: spoolID)
        let targetKey: String? = if case .bay(let ace, let slot) = target { AceBayKeyWire(ace: ace, slot: slot).bindingKey } else { nil }
        let holder = existing.flatMap { id in
            multi.binding.filter { $0.value == id && $0.key != targetKey }.keys.sorted().compactMap(AceBayKeyWire.init(bindingKey:)).first
        }
        return .bind(target: target, existingID: existing, clearFirst: holder)
    }

    /// A manual or feeder head has no bay, so it binds by head; otherwise the bay that feeds the head.
    private static func target(ace: AceStatus, multi: MultiAceState, toolhead: Int) -> MultiAceBindTarget? {
        if multi.headManual.contains(toolhead) || multi.headFeeder.contains(toolhead) { return .head(toolhead) }
        guard let key = ace.feeder(of: toolhead),
              let unit = ace.units.first(where: { $0.object == key.unit }),
              let index = unit.multiAce?.index,
              let slot = unit.bays.first(where: { $0.lane == key.lane })?.slot else { return nil }
        return .bay(ace: index, slot: slot)
    }
}

extension MultiAceState {
    /// multiACE's own id for the entry linked to Spoolman spool `spoolID`. The lowest when several
    /// are, so a duplicate never makes the choice change between polls.
    nonisolated func entryID(forSpoolmanID spoolID: Int) -> String? {
        spools.values.filter { $0.spoolmanID == spoolID }.min { $0.id < $1.id }?.id
    }
}
