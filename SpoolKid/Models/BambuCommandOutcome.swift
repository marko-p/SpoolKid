//
//  BambuCommandOutcome.swift
//  SpoolKid
//
//  Purpose: What a command to a Bambu printer through BamBuddy (Load, Unload,
//  re-read an RFID tag, drying, unassign a spool) reports. BamBuddy answers 200
//  to a command even when nothing reached the printer, so `.confirmed` is only
//  ever declared from the printer's own status read back afterwards; a command
//  with nothing to read back is `.sent`, never `.confirmed`.
//

//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

import Foundation

/// The command a printer service is running; the printer must not be switched away meanwhile.
nonisolated enum BambuCommand: Equatable {
    case load(BambuSlot)
    case unload
    case reread
    case drying(unitID: Int)
    case removing(BambuSlot)
}

nonisolated enum BambuCommandOutcome: Equatable {
    /// The printer's status shows the command took effect.
    case confirmed
    /// The command went out and the printer gives no signal that it finished.
    case sent
    /// The command went out but the printer's status never showed it take effect.
    case notConfirmed
    case printerOffline
    case refused(String)

    var alertTitle: String {
        switch self {
        case .confirmed:
            String(localized: "Done", comment: "Alert title: a command to a Bambu printer took effect and the printer confirmed it.")
        case .sent:
            String(localized: "Sent", comment: "Alert title: a command to a Bambu printer was sent; the printer gives no confirmation for this kind of command.")
        case .notConfirmed:
            String(localized: "Sent, Not Confirmed", comment: "Alert title: a command to a Bambu printer was sent but the printer's status never showed it take effect.")
        case .printerOffline, .refused:
            String(localized: "Couldn't Send", comment: "Alert title: a command to a Bambu printer was not sent (the printer is offline or BamBuddy refused).")
        }
    }

    /// The line under the title; nil when the command was confirmed.
    var alertMessage: String? {
        switch self {
        case .confirmed:
            nil
        case .sent:
            String(localized: "The printer doesn't confirm this. Check the slot on the printer.",
                   comment: "Why a Bambu printer command is only 'sent': the printer gives no confirmation for it, for example re-reading an RFID tag.")
        case .notConfirmed:
            String(localized: "The printer didn't show the change. Check the printer.",
                   comment: "Why a Bambu printer command is 'not confirmed': it was sent but the printer's status never showed it take effect.")
        case .printerOffline:
            String(localized: "The printer is offline.",
                   comment: "Why Mounting a spool into a Bambu printer slot failed: BamBuddy reports the printer is not connected.")
        case .refused(let text):
            text
        }
    }
}
