//
//  AssignSpoolConfirmation.swift
//  SpoolKid
//
//  Purpose: The Assign Spool popup, a centred alert: "Assign to T2",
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
    /// `working` is true while it is sent, and `onAssigned` runs once the
    /// printer confirmed it.
    func assignSpoolConfirmation(_ pending: Binding<PendingAssignment?>, working: Binding<Bool>,
                                 onAssigned: @escaping () -> Void = {}) -> some View {
        modifier(AssignSpoolConfirmation(pending: pending, working: working, onAssigned: onAssigned))
    }
}

private struct AssignSpoolConfirmation: ViewModifier {
    @Binding var pending: PendingAssignment?
    @Binding var working: Bool
    let onAssigned: () -> Void
    @EnvironmentObject private var printer: PrinterService
    @EnvironmentObject private var store: SpoolDataStore
    @State private var problem: String?

    func body(content: Content) -> some View {
        content
            // A centred alert, not a confirmation dialog: iOS 26 opens the
            // dialog from the tapped button, where its glass sat on the
            // orange buttons and hid its own orange text (owner, 2026-12-16).
            .alert(
                title,
                isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } }),
                presenting: pending
            ) { pending in
                if let toolhead = toolhead(for: pending), let warning = warning(for: pending, toolhead: toolhead) {
                    Button("Assign to \(toolhead.name)") { assign(pending, to: toolhead, force: warning.needsForce) }
                }
                Button("Cancel", role: .cancel) {}
            } message: { pending in
                if let toolhead = toolhead(for: pending), let warning = warning(for: pending, toolhead: toolhead) {
                    Text([warning.line, trackingNote(for: pending, toolhead: toolhead)].compactMap { $0 }.joined(separator: "\n"))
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

    /// multiACE would have bound the spool to a bay but uses another Spoolman, or nothing tracks the spool.
    private func trackingNote(for pending: PendingAssignment, toolhead: ToolheadState) -> String? {
        let plan = MultiAceBind.plan(ace: printer.ace, toolhead: toolhead.index, spoolID: pending.spool.id, connectionTarget: store.connectionTarget)
        guard plan == .otherSpoolman else {
            return ToolheadAssignmentWarning.untrackedNote(
                capabilities: printer.capabilities, route: printer.usageRoute(connectionTarget: store.connectionTarget),
                bind: plan, isOnDeviceStorage: store.capabilities.isOnDeviceStorage
            )
        }
        return String(localized: "multiACE uses a different Spoolman, so the bay won't be bound.", comment: "Assign Spool popup, second line: the printer's multiACE is linked to a different Spoolman than the app's, so Assign sets the toolhead but won't bind the spool to the ACE bay.")
    }

    private func warning(for pending: PendingAssignment, toolhead: ToolheadState) -> (line: String, needsForce: Bool)? {
        ToolheadImportAssignment.warning(spool: pending.spool, tag: pending.tag, toolhead: toolhead, printer: printer, store: store)
    }

    private func assign(_ pending: PendingAssignment, to toolhead: ToolheadState, force: Bool) {
        working = true
        Task {
            let outcome = await ToolheadImportAssignment.assignConfirmed(pending.spool, toolhead: toolhead.index, force: force,
                                                                         printer: printer, store: store)
            working = false
            if outcome == .confirmed {
                onAssigned()
            } else {
                problem = outcome?.message ?? ToolheadWriteOutcome.notConfirmed.message
            }
        }
    }
}
