//
//  AssignAll.swift
//  SpoolKid
//
//  Purpose: Assign All on the Printer tab: every toolhead whose ACE bay
//  found a Library spool it doesn't hold yet (`AceSpoolOffer`) gets that
//  spool in one go, in toolhead order. A failure never stops the rest, and
//  every toolhead that didn't confirm is reported (owner, 2026-12-16).
//

//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

import Foundation

/// One toolhead and the spool its ACE bay found for it.
struct AssignAllItem {
    let toolhead: Int
    let spool: Spool
}

enum AssignAll {
    /// The offered toolheads, in toolhead order.
    static func items(toolheads: [ToolheadState], offer: (ToolheadState) -> Spool?) -> [AssignAllItem] {
        toolheads
            .sorted { $0.index < $1.index }
            .compactMap { head in offer(head).map { AssignAllItem(toolhead: head.index, spool: $0) } }
    }

    static func items(printer: PrinterService, store: SpoolDataStore) -> [AssignAllItem] {
        items(toolheads: printer.toolheads) { AceSpoolOffer.spool(for: $0, printer: printer, store: store) }
    }

    /// True only when assigning puts the spool's ID into the Spoolman the app uses.
    static func sendsSpoolmanID(printer: PrinterService, store: SpoolDataStore) -> Bool {
        printer.capabilities?.assignsSpoolID == true
            && printer.usageRoute(connectionTarget: store.connectionTarget) == .spoolman
            && PrinterService.sharesSpoolman(printerServer: printer.spoolmanServer, connectionTarget: store.connectionTarget)
    }

    /// Names Spoolman only when the spool IDs really go to it.
    static func stripText(count: Int, spoolman: Bool) -> String {
        spoolman
            ? String(localized: "Spoolman spools found for \(count) toolheads", comment: "Printer tab, strip above the toolheads with an Assign All button: the ACE bays read tags of Spoolman spools the toolheads they feed don't have yet. %lld is the number of toolheads.")
            : String(localized: "Library spools found for \(count) toolheads", comment: "Printer tab, strip above the toolheads with an Assign All button: the ACE bays read tags of Library spools the toolheads they feed don't have yet. %lld is the number of toolheads.")
    }

    /// "T1 ← spool" per item, each followed by its warning when it has one.
    static func confirmationLines(_ items: [AssignAllItem], warning: (AssignAllItem) -> String?) -> String {
        items.flatMap { item in
            ["T\(item.toolhead + 1) ← \(item.spool.listTitle)", warning(item)].compactMap { $0 }
        }
        .joined(separator: "\n")
    }

    /// Runs each item in order; returns those that didn't confirm, with why.
    static func run(_ items: [AssignAllItem], perform: (AssignAllItem) async -> ToolheadWriteOutcome?) async -> [(item: AssignAllItem, message: String)] {
        var failures: [(item: AssignAllItem, message: String)] = []
        for item in items {
            let outcome = await perform(item)
            if outcome != .confirmed {
                failures.append((item, outcome?.message ?? ToolheadWriteOutcome.notConfirmed.message ?? ""))
            }
        }
        return failures
    }
}
