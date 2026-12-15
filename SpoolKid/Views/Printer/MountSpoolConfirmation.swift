//
//  MountSpoolConfirmation.swift
//  SpoolKid
//
//  Purpose: The Mount popup for a Bambu printer slot, in the style of the U1's Assign popup: "Mount in AMS 1 · Slot 3", one line, Mount and Cancel. Mount runs in the background; anything but a confirmed read-back ends in an alert, and a failed read-back offers Try Again. Host it on the sheet or tab, never on a section that can go mid-write: the alert is presented from it.
//

//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

import SwiftUI

struct PendingMount: Identifiable, Equatable {
    let spool: Spool
    let slot: BambuSlot
    var id: String { "\(spool.id)-\(slot.ams)-\(slot.tray)" }

    static func == (lhs: PendingMount, rhs: PendingMount) -> Bool { lhs.id == rhs.id }
}

extension View {
    /// Asks before `pending`'s spool is mounted into its slot, then mounts it. `onFinished` gets the mount and every outcome, so a guided session can tell a confirmed mount from the rest; `onCancelled` hears of a popup closed without mounting. One shape for every caller: with no service nothing is ever pending.
    func mountSpoolConfirmation(
        _ pending: Binding<PendingMount?>, service: BamBuddyPrinterService?,
        onCancelled: @escaping () -> Void = {},
        onFinished: @escaping (PendingMount, MountOutcome) -> Void = { _, _ in }
    ) -> some View {
        modifier(MountSpoolConfirmation(pending: pending, service: service, onCancelled: onCancelled, onFinished: onFinished))
    }
}

private struct MountSpoolConfirmation: ViewModifier {
    @Binding var pending: PendingMount?
    let service: BamBuddyPrinterService?
    let onCancelled: () -> Void
    let onFinished: (PendingMount, MountOutcome) -> Void
    /// The failed mount the alert is about; kept so Try Again can send it again.
    @State private var failed: (mount: PendingMount, outcome: MountOutcome)?
    /// The mount the popup's Mount button started, so its closing is not read as a cancel.
    @State private var started: String?

    func body(content: Content) -> some View {
        content
            .confirmationDialog(
                title(for: pending),
                isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } }),
                titleVisibility: .visible,
                presenting: pending
            ) { pending in
                Button("Mount") {
                    started = pending.id
                    mount(pending)
                }
            } message: { pending in
                if let line = line(for: pending) { Text(line) }
            }
            .onChange(of: pending) { old, new in
                guard let old, new == nil else { return }
                if started == old.id { started = nil } else { onCancelled() }
            }
            .alert(
                Text(failed?.outcome.alertTitle ?? ""),
                isPresented: Binding(get: { failed != nil }, set: { if !$0 { failed = nil } })
            ) {
                if let failed, failed.outcome == .notConfirmed {
                    Button("Try Again") { mount(failed.mount) }
                    Button("OK", role: .cancel) {}
                } else {
                    Button("OK", role: .cancel) {}
                }
            } message: {
                Text(failed?.outcome.message ?? "")
            }
    }

    private func title(for pending: PendingMount?) -> String {
        guard let pending else { return "" }
        let name = pending.slot.name(in: service?.status?.units ?? [])
        return String(localized: "Mount in \(name)", comment: "Mount popup title. %@ is the printer slot, for example AMS 1 · Slot 3.")
    }

    private func line(for pending: PendingMount) -> String? {
        guard let service else { return nil }
        return MountConfirmationLine.line(
            spoolID: pending.spool.id, slot: pending.slot, status: service.status,
            assignments: service.assignments, printerID: service.printer.bambuddy?.printerID ?? 0
        )
    }

    private func mount(_ mount: PendingMount) {
        guard let service else { return }
        Task {
            let outcome = await service.mount(spool: mount.spool, into: mount.slot)
            if outcome != .confirmed { failed = (mount, outcome) }
            onFinished(mount, outcome)
        }
    }
}
