//
//  BambuBarState.swift
//  SpoolKid
//
//  Purpose: Which buttons of a Bambu printer's bottom bar (Refresh, Load, Unload, Scan Tag) can be used right now, and which slots Load may pick, plus the words of the Unload confirmation.
//

//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

import Foundation

nonisolated struct BambuBarState: Equatable {
    let refreshEnabled: Bool
    let loadEnabled: Bool
    let unloadEnabled: Bool
    let scanEnabled: Bool

    /// All off while the printer is offline or a command runs; Refresh, Load and Unload off while it prints;
    /// Load needs a filled slot that is not already loaded; Unload needs a loaded slot; Scan Tag is on once Mount's availability is known (an unavailable Mount is explained by its tap).
    static func make(status: BamBuddyStatus?, isOnline: Bool, isBusy: Bool, mountAvailability: MountAvailability) -> BambuBarState {
        guard let status, isOnline, !isBusy else {
            return BambuBarState(refreshEnabled: false, loadEnabled: false, unloadEnabled: false, scanEnabled: false)
        }
        let idle = !status.isPrinting
        return BambuBarState(
            refreshEnabled: idle,
            loadEnabled: idle && !pickableSlots(in: status).isEmpty,
            unloadEnabled: idle && status.loadedSlot != nil,
            scanEnabled: mountAvailability != .checking)
    }

    /// The slots Load may pick: every slot that holds filament (the external holder too) except the loaded one.
    static func pickableSlots(in status: BamBuddyStatus) -> Set<BambuSlot> {
        var slots = Set(status.rereadSlots())
        if status.external?.isLoaded == true { slots.insert(.external) }
        if let loaded = status.loadedSlot { slots.remove(loaded) }
        return slots
    }

    /// "Unload PLA Red?", or "Unload filament?" when the loaded slot cannot be described.
    static func unloadTitle(status: BamBuddyStatus) -> String {
        guard let loaded = status.loadedSlot, let what = BambuLoadText.describe(status.tray(at: loaded)) else {
            return String(localized: "Unload filament?", comment: "Bambu printer Unload confirmation title when the loaded filament cannot be described.")
        }
        return String(localized: "Unload \(what) from the printer?", comment: "Bambu printer Unload confirmation title. %@ is the loaded filament such as PLA Red.")
    }
}
