//
//  BambuLoadText.swift
//  SpoolKid
//
//  Purpose: The words around loading a Bambu slot: the confirmation title and
//  the line that says another slot is unloaded first. Shared by the slot sheet
//  and the Printer tab's Load button.
//

//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

import Foundation

nonisolated enum BambuLoadText {
    /// "Load PLA Red from AMS 1 · Slot 3?"
    static func confirmTitle(slot: BambuSlot, status: BamBuddyStatus) -> String {
        let what = describe(status.tray(at: slot)) ?? String(localized: "filament", comment: "Bambu Load confirmation, in 'Load filament from AMS 1 · Slot 3?', when the slot's filament is not described.")
        let name = slot.name(in: status.units)
        return String(localized: "Load \(what) from \(name)?", comment: "Bambu Load confirmation title. First %@ is the filament such as PLA Red, second is the slot such as AMS 1 · Slot 3.")
    }

    /// "PLA Black is unloaded first." while another slot is loaded; nil when nothing else is.
    static func unloadFirstLine(status: BamBuddyStatus, loading slot: BambuSlot) -> String? {
        guard let loaded = status.loadedSlot, loaded != slot else { return nil }
        guard let what = describe(status.tray(at: loaded)) else {
            return String(localized: "The loaded filament is unloaded first.", comment: "Bambu Load confirmation: another slot's filament, which cannot be described, is unloaded before this one is loaded.")
        }
        return String(localized: "\(what) is unloaded first.", comment: "Bambu Load confirmation: the filament that is loaded now, such as PLA Black, is unloaded before this one is loaded. %@ is that filament.")
    }

    /// "PLA Red": the material and the color family, or the sub-brand when the color is not known.
    static func describe(_ tray: BamBuddyTray?) -> String? {
        guard let tray else { return nil }
        let color = tray.colorHex.flatMap { ColorFamily.of(hex: String($0.prefix(6))) }?.label
        let parts = [tray.material, color ?? tray.subBrand].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }
}
