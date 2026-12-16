//
//  SlotMount.swift
//  SpoolKid
//
//  Purpose: Mount — putting a spool into a Bambu printer slot through
//  BamBuddy (issue #1). BamBuddy records the spool in the slot and configures
//  the printer. Spoolman's own location field is left alone, as BamBuddy
//  leaves it: the slot assignment lives in BamBuddy.
//
//  Called wherever a printer slot tag can be scanned or a slot picked: the
//  guided scan session (which the Printer tab and the scan hub open) and the
//  Spool page's location scan.
//

//
// Copyright (c) 2026 Greg Stephens. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

import Foundation

@MainActor
enum SlotMount {
    /// Why a spool cannot be mounted right now, or nil when it can: BamBuddy
    /// has to be the printer, and the library Spoolman (BamBuddy assigns
    /// Spoolman spool ids, which no other backend's ids are).
    static func unavailableReason(store: SpoolDataStore, defaults: UserDefaults = .standard) -> String? {
        if store.capabilities.kind != .spoolman {
            return String(localized: "Mount needs Spoolman as SpoolKid's library, because BamBuddy assigns Spoolman spools.", comment: "Warning in BamBuddy settings when SpoolKid's library is not Spoolman.")
        }
        if !BamBuddyService.isActive(defaults: defaults) {
            return String(localized: "This tag is a printer slot. To mount spools, choose BamBuddy as the printer in Settings.", comment: "Notice after scanning a printer slot tag while BamBuddy is not set up as the printer.")
        }
        return nil
    }

    static func mount(
        spoolId: Int, slot: BambuSlot, slotName: String, store: SpoolDataStore,
        bamBuddy: BamBuddyService? = nil
    ) async -> Result {
        if let reason = unavailableReason(store: store) {
            return Result(outcome: .failed(reason), slotName: slotName)
        }
        let spool = store.spools.first { $0.id == spoolId }
        let filament = spool?.filament
        let outcome = await (bamBuddy ?? .shared).mount(
            spoolId: spoolId, registered: spool?.registered, at: slot,
            expectedMaterial: filament?.material, expectedColorHex: filament?.colorHex)
        return Result(outcome: outcome, slotName: slotName)
    }

    struct Result: Equatable {
        let outcome: BamBuddyMountOutcome
        let slotName: String

        var didMount: Bool {
            if case .failed = outcome { return false }
            return true
        }

        /// Something the user must act on or know about. Nil when it worked.
        var problem: String? {
            switch outcome {
            case .confirmed:
                return nil
            case .savedPrinterOffline:
                return String(localized: "BamBuddy saved the spool in \(slotName), but the printer is offline. BamBuddy sets up the slot when the printer reconnects.", comment: "Notice after mounting a spool while the printer was not connected to BamBuddy. %@ is the slot name, like AMS 1 · Slot 2.")
            case .savedNotConfirmed:
                return String(localized: "BamBuddy saved the spool in \(slotName), but the printer has not confirmed it yet. Check the slot on the printer.", comment: "Notice after mounting a spool when the printer did not report the new filament in time. %@ is the slot name.")
            case .failed(let reason):
                return String(localized: "The spool was not mounted in \(slotName): \(reason)", comment: "Notice when a spool could not be mounted in a printer slot. First %@ is the slot name, second the reason.")
            }
        }

        /// A short line for the guided session's status.
        var summary: String {
            switch outcome {
            case .confirmed:
                return String(localized: "Mounted in \(slotName). The printer confirmed it.", comment: "Status after BamBuddy mounted a spool and the printer confirmed it. %@ is the slot name.")
            case .savedPrinterOffline, .savedNotConfirmed:
                return String(localized: "Saved in BamBuddy for \(slotName); waiting for the printer.", comment: "Status after BamBuddy saved a mount the printer has not confirmed yet. %@ is the slot name.")
            case .failed:
                return String(localized: "BamBuddy did not mount it.", comment: "Status after BamBuddy refused to mount a spool.")
            }
        }
    }
}
