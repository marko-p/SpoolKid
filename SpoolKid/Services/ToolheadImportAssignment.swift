//
//  ToolheadImportAssignment.swift
//  SpoolKid
//
//  Purpose: The one way a Library spool reaches a toolhead, for Assign Spool
//  and for a spool just added or linked from a printer tag. The spool id
//  goes where the printer counts usage: Moonraker's Spoolman takes it in the
//  command, FilaMan's Moonraker component through its own endpoint.
//

//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

import Foundation

enum ToolheadImportAssignment {
    enum Step: Equatable {
        case send(ToolheadAssignment, filamanSpoolID: Int?)
        /// A forced write replaces what the toolhead holds; the user confirms
        /// it first, always (`AssignSpoolConfirmation`).
        case confirmFirst
        /// Nothing is queued: the user assigns it after the print.
        case waitForPrint
    }

    static func step(spool: Spool, toolhead: ToolheadState, route: PrinterUsageRoute?, printing: Bool, assignsSpoolID: Bool) -> Step {
        if printing { return .waitForPrint }
        if PrinterCommands.needsForce(toolhead) { return .confirmFirst }
        return send(spool: spool, route: route, assignsSpoolID: assignsSpoolID)
    }

    /// What is sent, once any confirmation is behind it.
    static func send(spool: Spool, route: PrinterUsageRoute?, assignsSpoolID: Bool) -> Step {
        .send(
            ToolheadAssignment(spool: spool, sendsSpoolID: route == .spoolman && assignsSpoolID),
            filamanSpoolID: route == .filaman ? spool.id : nil
        )
    }

    static var tagNotLinkedText: String {
        String(localized: "The tag isn't linked to this spool.", comment: "Note after Add Spool from a toolhead's tag: the spool was saved but the tag link was not.")
    }

    /// Said after Add Spool when the spool saved but its tag didn't land on it.
    static func tagNote(linkedSpoolID: Int?, savedSpoolID: Int) -> String? {
        linkedSpoolID == savedSpoolID ? nil : tagNotLinkedText
    }

    /// The text after an import, nil when there is nothing to add (the
    /// spool is on the toolhead, or a confirmation is up). `tagNote` is what
    /// the link left to say; it is never dropped.
    static func message(saved: Bool, outcome: ToolheadWriteOutcome?, step: Step, toolhead: String, tagNote: String?) -> String? {
        guard saved else { return tagNote }
        var assignment: String?
        if step == .waitForPrint {
            assignment = String(localized: "Saved to the Library. Assign it to \(toolhead) once the print ends.", comment: "Note after Add Spool from a toolhead's tag, while a print runs. %@ is the toolhead's name, such as T2.")
        } else if let reason = outcome?.message, reason == bindFailedText {
            assignment = String(localized: "Saved to the Library and assigned to \(toolhead), but multiACE didn't bind the spool to the bay.", comment: "Note after Add Spool from a toolhead's tag under multiACE: the spool saved and the toolhead was set, but multiACE's spool table did not show it bound. %@ is the toolhead's name, such as T2.")
        } else if let reason = outcome?.message, reason == bindUnconfirmedText {
            assignment = String(localized: "Saved to the Library and assigned to \(toolhead), but multiACE hasn't shown the spool bound.", comment: "Note after Add Spool from a toolhead's tag under multiACE: the spool saved and the toolhead was set, but multiACE did not report whether it is bound. %@ is the toolhead's name, such as T2.")
        } else if let reason = outcome?.message {
            assignment = String(localized: "Saved to the Library, but not assigned to \(toolhead): \(reason)", comment: "Note after Add Spool from a toolhead's tag. First %@ is the toolhead's name, such as T2; second %@ is why the assignment failed.")
        }
        return SaveOutcome.combinedNote([tagNote, assignment])
    }

    /// Sends a `.send` step. Under multiACE the spool is bound in its table
    /// first (multiACE pushes a bound spool's identity to the head itself, so
    /// binding last could overwrite the write), then the toolhead is set; the
    /// outcome names whichever half failed. The FilaMan component hears of the
    /// spool only once the toolhead shows the filament; either failure is the outcome.
    static func perform(_ step: Step, toolhead: Int, force: Bool, printer: PrinterService,
                        spool: Spool? = nil, connectionTarget: String = "") async -> ToolheadWriteOutcome? {
        guard case .send(let assignment, let filamanSpoolID) = step else { return nil }
        var bind: ToolheadWriteOutcome?
        if let spool {
            let plan = MultiAceBind.plan(ace: printer.ace, toolhead: toolhead, spoolID: spool.id, connectionTarget: connectionTarget)
            bind = await printer.bindMultiAce(spool, toolhead: toolhead, plan: plan)
        }
        var outcome = await printer.assign(assignment, toolhead: toolhead, force: force)
        if outcome == .confirmed, let filamanSpoolID {
            outcome = await printer.assignFilaManSpool(filamanSpoolID, toolhead: toolhead)
        }
        return combined(bind: bind, toolhead: outcome)
    }

    static var bindFailedText: String {
        String(localized: "The toolhead is set, but multiACE didn't bind the spool to the bay.", comment: "Printer error: Assign set the toolhead, but the printer's multiACE did not show the spool bound to the ACE bay that feeds it.")
    }

    static var bindUnconfirmedText: String {
        String(localized: "The toolhead is set, but multiACE hasn't shown the spool bound.", comment: "Printer error: Assign set the toolhead, but the printer's multiACE did not report whether the spool is bound to the ACE bay or head.")
    }

    /// The result of a bind and a toolhead write, each half named when it failed.
    /// Both failing is the toolhead's own message; nothing is rolled back.
    static func combined(bind: ToolheadWriteOutcome?, toolhead: ToolheadWriteOutcome) -> ToolheadWriteOutcome {
        guard let bind else { return toolhead }
        switch (bind, toolhead) {
        case (.confirmed, .confirmed):
            return .confirmed
        case (.confirmed, .notConfirmed):
            // The bind landed and the toolhead may have: not a failure, and not shown either.
            return .notConfirmed
        case (.confirmed, .failed(let reason)):
            return .failed(String(localized: "multiACE bound the spool. \(reason)", comment: "Printer error: Assign bound the spool in multiACE, then setting the toolhead failed. %@ is why the toolhead failed, a sentence."))
        case (.failed, .notConfirmed):
            // Both halves are named: the bind failed, and the toolhead isn't shown set.
            let bindText = bind.message ?? bindFailedText
            return .failed(String(localized: "\(bindText) The printer also hasn't shown the toolhead set. Check the toolhead.", comment: "Printer error: Assign's multiACE bind failed and the printer did not show the toolhead set either. %@ is the bind failure, a sentence."))
        case (.notConfirmed, .confirmed):
            return .failed(bindUnconfirmedText)
        case (_, .confirmed):
            return .failed(bindFailedText)
        default:
            return toolhead
        }
    }
}

// MARK: Confirmed assignment (the Assign popup and Assign All)

extension ToolheadImportAssignment {
    /// The popup's line for sending `spool` to `toolhead`, and whether the
    /// write needs `FORCE=1`; nil when the printer's capabilities are unknown.
    static func warning(spool: Spool, tag: ToolheadAssignmentWarning.SpoolTag, toolhead: ToolheadState,
                        printer: PrinterService, store: SpoolDataStore) -> (line: String, needsForce: Bool)? {
        guard let capabilities = printer.capabilities else { return nil }
        let sharesSpoolman = PrinterService.sharesSpoolman(printerServer: printer.spoolmanServer, connectionTarget: store.connectionTarget)
        return ToolheadAssignmentWarning.line(
            toolhead: toolhead, tag: tag, capabilities: capabilities,
            // SpoolLink's rule; under Bespok3d the tag's own data wins by default.
            spoolLinkResolves: sharesSpoolman && capabilities.assignsSpoolID && !capabilities.linksSpoolByTool && !spool.cardUIDs.isEmpty,
            otherSpoolman: !sharesSpoolman && capabilities.assignsSpoolID
        )
    }

    /// Sends `spool` to `toolhead` once the user confirmed it, so a forced
    /// write goes as is.
    static func assignConfirmed(_ spool: Spool, toolhead: Int, force: Bool,
                                printer: PrinterService, store: SpoolDataStore) async -> ToolheadWriteOutcome? {
        let step = send(spool: spool, route: printer.usageRoute(connectionTarget: store.connectionTarget),
                        assignsSpoolID: printer.capabilities?.assignsSpoolID == true)
        return await perform(step, toolhead: toolhead, force: force, printer: printer,
                             spool: spool, connectionTarget: store.connectionTarget)
    }
}
