//
//  SlotTagResolution.swift
//  SpoolKid
//
//  Purpose: Which saved printer a scanned slot tag belongs to. The serial number is the identity; the slot's name on the tag is only a label. The hub and the Spool page both read this, and both say the same thing when the tag is for another printer or for none.
//

//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

import Foundation

nonisolated enum SlotTagResolution: Equatable, Sendable {
    /// The selected printer's slot.
    case selected(SavedPrinter)
    /// A saved printer that is not showing.
    case other(SavedPrinter)
    /// No saved printer has this serial.
    case unknown

    static func resolve(payload: SlotTagPayload, printers: [SavedPrinter], selectedID: UUID?) -> SlotTagResolution {
        let wanted = normalized(payload.serial)
        guard !wanted.isEmpty,
              let match = printers.first(where: { normalized($0.bambuddy?.serial) == wanted }) else { return .unknown }
        return match.id == selectedID ? .selected(match) : .other(match)
    }

    /// What to tell the user when the tag cannot be acted on here; nil for the selected printer.
    var message: String? {
        switch self {
        case .selected:
            nil
        case .other(let printer):
            String(localized: "This slot is on \(printer.name).", comment: "Shown after scanning a Bambu slot tag whose printer is saved but not the one showing. %@ is that printer's name.")
        case .unknown:
            String(localized: "This slot tag is for a printer that isn't in SpoolKid.", comment: "Shown after scanning a Bambu slot tag whose printer is not saved in the app.")
        }
    }

    private static func normalized(_ serial: String?) -> String {
        (serial ?? "").trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
    }
}

/// What a scanned slot tag does where a spool is already chosen (the guided session, the Spool page):
/// mount into the slot, or say why not.
nonisolated enum SlotScanDecision: Equatable, Sendable {
    case mount(SlotTagPayload)
    case refuse(String)

    /// `availability` is the selected printer's Mount availability; nil when there is no BamBuddy service to ask.
    static func decide(
        payload: SlotTagPayload, printers: [SavedPrinter], selectedID: UUID?, availability: MountAvailability?
    ) -> SlotScanDecision {
        let resolution = SlotTagResolution.resolve(payload: payload, printers: printers, selectedID: selectedID)
        guard case .selected = resolution else { return .refuse(resolution.message ?? "") }
        switch availability {
        case .available: return .mount(payload)
        case .unavailable(let reason): return .refuse(reason)
        case .checking, nil: return .refuse(MountAvailability.checkingNote)
        }
    }
}
