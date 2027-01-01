//
//  KlipperAssignConfirmation.swift
//  SpoolKid
//
//  Purpose: The Assign popup for a Klipper printer's head or gate, the U1's
//  centred alert: "Assign to Gate 3", where the spool is now or what it
//  replaces, the button and Cancel. Every path raises it. Anything but a
//  confirmed change ends in an alert; one the printer never showed offers
//  Try Again.
//

//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

import SwiftUI

struct PendingKlipperAssign: Identifiable {
    let id = UUID()
    let spool: Spool
    let slot: KlipperSlotID
}

extension View {
    /// Asks before `pending`'s spool is assigned, then assigns it.
    func klipperAssignConfirmation(_ pending: Binding<PendingKlipperAssign?>) -> some View {
        modifier(KlipperAssignConfirmation(pending: pending))
    }
}

private struct KlipperAssignConfirmation: ViewModifier {
    @Binding var pending: PendingKlipperAssign?
    @EnvironmentObject private var printer: PrinterService
    @EnvironmentObject private var store: SpoolDataStore
    @State private var failed: (assign: PendingKlipperAssign, outcome: KlipperAssignOutcome)?

    func body(content: Content) -> some View {
        content
            .alert(
                title,
                isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } }),
                presenting: pending
            ) { pending in
                Button(title) { assign(pending) }
                Button("Cancel", role: .cancel) {}
            } message: { pending in
                Text(line(pending))
            }
            .alert(
                Text(failed?.outcome.alertTitle ?? ""),
                isPresented: Binding(get: { failed != nil }, set: { if !$0 { failed = nil } })
            ) {
                if let failed, failed.outcome == .notConfirmed {
                    Button("Try Again") { assign(failed.assign) }
                }
                Button("OK", role: .cancel) {}
            } message: {
                Text(failed?.outcome.message ?? "")
            }
    }

    private var title: String {
        guard let pending else { return "" }
        return String(localized: "Assign to \(KlipperSlot(id: pending.slot).name)", comment: "Assign Spool popup title and button. The placeholder is the toolhead such as T2.")
    }

    private func line(_ pending: PendingKlipperAssign) -> String {
        let targets = printer.klipperTargets
        guard let slot = targets.first(where: { $0.id == pending.slot }) else { return pending.spool.listTitle }
        return KlipperSlotText.assignLine(
            spool: pending.spool, slot: slot, targets: targets, spools: store.spools,
            sendsSpoolID: printer.sendsSpoolID(to: pending.slot, connectionTarget: store.connectionTarget)
        )
    }

    private func assign(_ pending: PendingKlipperAssign) {
        Task {
            let outcome = await printer.assign(pending.spool, to: pending.slot, connectionTarget: store.connectionTarget)
            if outcome != .confirmed { failed = (pending, outcome) }
        }
    }
}
