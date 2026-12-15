//
//  MountReadBack.swift
//  SpoolKid
//
//  Purpose: What Mount reports and how it decides the printer really took the
//  spool. BamBuddy answers 200 to an assignment even when nothing reached the
//  printer, so success is only ever declared from the printer's own status read
//  back afterwards.
//

//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

import Foundation

nonisolated enum MountOutcome: Equatable {
    case confirmed
    case notConfirmed
    case printerOffline
    case notSameSpoolman
    case refused(String)

    /// The title of the alert that reports this outcome: only a missing read-back is "couldn't confirm".
    var alertTitle: String {
        switch self {
        case .notConfirmed:
            String(localized: "Couldn't Confirm", comment: "Alert title: a Bambu printer did not confirm that a mounted spool is in its slot.")
        default:
            String(localized: "Couldn't Mount", comment: "Alert title: a spool could not be mounted into a Bambu printer slot (the printer is offline, BamBuddy refused, or its Spoolman is not SpoolKid's).")
        }
    }

    /// A one-line note for where no alert can wait (the user left the screen): what happened to the mount.
    func notice(spool: String, slot: String) -> String {
        switch self {
        case .confirmed:
            String(localized: "\(spool) is mounted in \(slot).", comment: "Note after a spool was mounted into a Bambu printer slot and the printer confirmed it. First %@ is the spool name, second the slot, for example AMS 1 · Slot 3.")
        default:
            String(localized: "\(spool) was not mounted in \(slot). \(message ?? "")", comment: "Note after mounting a spool into a Bambu printer slot did not complete. First %@ is the spool name, second the slot, third the reason.")
        }
    }

    /// The user-facing reason Mount did not complete; nil when it did.
    var message: String? {
        switch self {
        case .confirmed:
            return nil
        case .notConfirmed:
            return String(localized: "The printer didn't confirm the spool.",
                          comment: "Why Mounting a spool into a Bambu printer slot failed: BamBuddy took the assignment but the printer's status never showed the spool in that slot.")
        case .printerOffline:
            return String(localized: "The printer is offline.",
                          comment: "Why Mounting a spool into a Bambu printer slot failed: BamBuddy reports the printer is not connected.")
        case .notSameSpoolman:
            return String(localized: "BamBuddy's Spoolman isn't SpoolKid's.",
                          comment: "Why Mount is unavailable for a Bambu printer: BamBuddy reads a different Spoolman than the one SpoolKid uses.")
        case .refused(let text):
            return text
        }
    }
}

nonisolated enum MountReadBack {
    /// True only when the printer is connected, the slot reports the spool's material and RGB
    /// (alpha ignored), and BamBuddy records this spool in this slot. A missing material or
    /// color never matches.
    static func isConfirmed(status: BamBuddyStatus, slot: BambuSlot, spool: BamBuddySpool,
                            assignments: [BamBuddySlotAssignment], spoolID: Int, printerID: Int) -> Bool {
        guard status.connected, let tray = status.tray(at: slot) else { return false }
        guard let material = spool.material, let trayMaterial = tray.material,
              material.caseInsensitiveCompare(trayMaterial) == .orderedSame else { return false }
        guard let wanted = rgb(spool.rgba), let shown = rgb(tray.colorHex), wanted == shown else { return false }
        return assignments.contains {
            $0.printerId == printerID && $0.amsId == slot.ams && $0.trayId == slot.tray && $0.spoolmanSpoolId == spoolID
        }
    }

    /// The first six hex digits, lowercased; nil when there are fewer.
    private static func rgb(_ hex: String?) -> String? {
        guard let hex else { return nil }
        let digits = hex.trimmingCharacters(in: CharacterSet(charactersIn: "#")).lowercased()
        return digits.count >= 6 ? String(digits.prefix(6)) : nil
    }
}
