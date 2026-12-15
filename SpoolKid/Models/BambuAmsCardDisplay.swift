//
//  BambuAmsCardDisplay.swift
//  SpoolKid
//
//  Purpose: What the Bambu printer's AMS cards show, worked out from the
//  printer's status, BamBuddy's slot assignments and the Library: one card per
//  AMS unit, per AMS HT unit, then the external spool holder, each with its
//  slots. Pure, so the card views only draw it.
//

//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

import Foundation

nonisolated struct BambuSlotDisplay: Equatable, Identifiable {
    let slot: BambuSlot
    let material: String?
    /// The sub-brand, when it says more than the material.
    let detail: String?
    let colorHex: String?
    /// The Library spool's remaining weight, else BamBuddy's remain percent, else nil.
    let remaining: String?
    let isLoaded: Bool
    let isEmpty: Bool
    /// The Library spool BamBuddy has assigned to the slot.
    let assignedSpoolID: Int?

    var id: String { "\(slot.ams)-\(slot.tray)" }
}

nonisolated struct BambuAmsCardDisplay: Equatable, Identifiable {
    /// The fold id: "<serial> ams <unit>" or "<serial> external".
    let id: String
    let title: String
    /// The AMS unit's id; nil for the external spool holder.
    let unitID: Int?
    let humidity: String?
    let temperature: String?
    let canDry: Bool
    let drying: BambuDryer?
    let slots: [BambuSlotDisplay]

    /// Regular AMS units, then AMS HT units, then External.
    static func cards(status: BamBuddyStatus, serial: String, assignments: [BamBuddySlotAssignment], spools: [Spool]) -> [BambuAmsCardDisplay] {
        let loaded = status.loadedSlot
        func slotDisplay(_ slot: BambuSlot) -> BambuSlotDisplay {
            let tray = status.tray(at: slot)
            let assigned = assignments.first { $0.amsId == slot.ams && $0.trayId == slot.tray }?.spoolmanSpoolId
            let weight = assigned.flatMap { id in spools.first { $0.id == id } }?.remainingWeightText
            let remaining = weight ?? tray?.remainPercent.map { "\($0) %" }
            let isFilled = tray?.isLoaded == true
            return BambuSlotDisplay(
                slot: slot, material: tray?.material,
                detail: tray?.subBrand.flatMap { $0 == tray?.material ? nil : $0 },
                colorHex: tray?.colorHex, remaining: isFilled ? remaining : nil,
                isLoaded: loaded == slot, isEmpty: !isFilled, assignedSpoolID: assigned)
        }
        func card(_ unit: BamBuddyAmsUnit) -> BambuAmsCardDisplay {
            let title: String
            if unit.isHT {
                title = BambuSlot(ams: unit.id, tray: 0).name(in: status.units)
            } else {
                let number = (status.units.filter { !$0.isHT }.firstIndex { $0.id == unit.id } ?? unit.id) + 1
                title = String(localized: "AMS \(number)", comment: "Title of a Bambu printer's AMS unit card on the Printer tab. %lld is the unit's 1-based number. AMS is Bambu Lab's product name.")
            }
            return BambuAmsCardDisplay(
                id: "\(serial) ams \(unit.id)", title: title, unitID: unit.id,
                humidity: unit.humidity.map { "\($0) %" },
                temperature: unit.temperature.map { "\(Int($0.rounded()))°C" },
                canDry: status.supportsDrying && unit.canDry,
                drying: unit.dryer,
                slots: unit.trays.map { slotDisplay(BambuSlot(ams: unit.id, tray: $0.id)) })
        }
        let regular = status.units.filter { !$0.isHT }.map(card)
        let hts = status.units.filter(\.isHT).map(card)
        let external = BambuAmsCardDisplay(
            id: "\(serial) external", title: BambuSlot.external.name(in: status.units), unitID: nil,
            humidity: nil, temperature: nil, canDry: false, drying: nil,
            slots: [slotDisplay(.external)])
        return regular + hts + [external]
    }
}

/// Which slot-sheet actions a slot offers.
nonisolated enum BambuSlotActions {
    /// Remove Spool: only for a filled slot that BamBuddy has an assignment for.
    static func offersRemove(isFilled: Bool, hasAssignment: Bool) -> Bool { isFilled && hasAssignment }
}
