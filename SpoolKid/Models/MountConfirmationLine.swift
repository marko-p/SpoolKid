//
//  MountConfirmationLine.swift
//  SpoolKid
//
//  Purpose: The one line of the Mount popup. A spool already assigned to another slot of this printer moves; a loaded slot is replaced; an empty one needs no warning.
//

//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

import Foundation

nonisolated enum MountConfirmationLine {
    static func line(spoolID: Int, slot: BambuSlot, status: BamBuddyStatus?,
                     assignments: [BamBuddySlotAssignment], printerID: Int) -> String? {
        let units = status?.units ?? []
        if let other = assignments.first(where: {
            $0.printerId == printerID && $0.spoolmanSpoolId == spoolID && BambuSlot(ams: $0.amsId, tray: $0.trayId) != slot
        }) {
            let name = BambuSlot(ams: other.amsId, tray: other.trayId).name(in: units)
            return String(localized: "Now in \(name); it moves here.",
                          comment: "Mount popup line: the spool is already assigned to another slot of this printer. %@ is that slot's name, for example AMS 1 · Slot 2.")
        }
        if let material = status?.tray(at: slot)?.material {
            return String(localized: "Holds \(material) now; it will be replaced.",
                          comment: "Mount popup line: the chosen slot already holds filament. %@ is its material, for example PLA.")
        }
        return nil
    }
}
