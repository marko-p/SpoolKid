//
//  AssignSpoolConfirmation.swift
//  SpoolKid
//
//  Purpose: The Assign Spool popup, in the style of Load's: "Assign to T2",
//  the one most important line (`ToolheadAssignmentWarning.line`), the button
//  and Cancel. The button sends the spool in the background; anything but a
//  confirmed write ends in a "Couldn't Assign" alert. Replaced the Assign
//  Spool screen (owner, 2026-12-06). Host it on the sheet or tab, never on a
//  section that can go mid-write: the alert is presented from it. `working`
//  is the host's: it is true while the write runs, so the host blocks a
//  second assignment.
//

//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

import SwiftUI

extension View {
    /// Asks before `pending`'s spool is sent to its toolhead, then sends it;
    /// `working` is true while it is sent.
    func assignSpoolConfirmation(_ pending: Binding<PendingAssignment?>, working: Binding<Bool>) -> some View {
        modifier(AssignSpoolConfirmation(pending: pending, working: working))
    }
}

private struct AssignSpoolConfirmation: ViewModifier {
    @Binding var pending: PendingAssignment?
    @Binding var working: Bool
    @EnvironmentObject private var printer: PrinterService
    @EnvironmentObject private var store: SpoolDataStore
    @State private var problem: String?

    func body(content: Content) -> some View {
        content
            .confirmationDialog(
                title,
                isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } }),
                titleVisibility: .visible,
                presenting: pending
            ) { pending in
                if let toolhead = toolhead(for: pending), let warning = warning(for: pending, toolhead: toolhead) {
                    Button("Assign to \(toolhead.name)") { assign(pending, to: toolhead, force: warning.needsForce) }
                }
            } message: { pending in
                if let toolhead = toolhead(for: pending), let warning = warning(for: pending, toolhead: toolhead) {
                    Text(warning.line)
                }
            }
            .alert(
                Text("Couldn't Assign", comment: "Alert title: a spool could not be assigned to a printer toolhead."),
                isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })
            ) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(problem ?? "")
            }
    }

    private var title: String {
        guard let pending, let toolhead = toolhead(for: pending) else { return "" }
        return String(localized: "Assign to \(toolhead.name)", comment: "Assign Spool popup title and button. The placeholder is the toolhead such as T2.")
    }

    private func toolhead(for pending: PendingAssignment) -> ToolheadState? {
        printer.toolheads.first { $0.index == pending.toolhead }
    }

    private var sharesSpoolman: Bool {
        PrinterService.sharesSpoolman(printerServer: printer.spoolmanServer, connectionTarget: store.connectionTarget)
    }

    private func warning(for pending: PendingAssignment, toolhead: ToolheadState) -> (line: String, needsForce: Bool)? {
        guard let capabilities = printer.capabilities else { return nil }
        return ToolheadAssignmentWarning.line(
            toolhead: toolhead, tag: pending.tag, capabilities: capabilities,
            spoolLinkResolves: sharesSpoolman && capabilities.assignsSpoolID && !pending.spool.cardUIDs.isEmpty,
            otherSpoolman: !sharesSpoolman && capabilities.assignsSpoolID
        )
    }

    private func assign(_ pending: PendingAssignment, to toolhead: ToolheadState, force: Bool) {
        // The popup's button is the confirmation, so a forced write is sent as is.
        let step = ToolheadImportAssignment.send(
            spool: pending.spool, route: printer.usageRoute(connectionTarget: store.connectionTarget),
            assignsSpoolID: printer.capabilities?.assignsSpoolID == true
        )
        working = true
        Task {
            let outcome = await ToolheadImportAssignment.perform(step, toolhead: toolhead.index, force: force, printer: printer)
            working = false
            if outcome != .confirmed {
                problem = outcome?.message ?? ToolheadWriteOutcome.notConfirmed.message
            }
        }
    }
}
