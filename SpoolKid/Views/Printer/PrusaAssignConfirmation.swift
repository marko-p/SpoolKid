//
//  PrusaAssignConfirmation.swift
//  SpoolKid
//
//  Purpose: The Assign popup for a Prusa head or MMU slot, in the U1 Assign
//  style: "Assign to Head 2", one line, the button. Every path (the head
//  sheet, Scan Tag, the Spool page) raises it; none skips it. A failure is
//  told in an alert; one the record never confirmed offers Try Again.
//

//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

import SwiftUI

struct PendingPrusaAssign: Identifiable, Equatable {
    let spool: Spool
    let target: PrusaTarget
    var id: String { "\(spool.id)-\(target.toolID)" }

    static func == (lhs: Self, rhs: Self) -> Bool { lhs.id == rhs.id }
}

extension View {
    /// Asks before `pending`'s spool is assigned, then assigns it. `onFinished` hears every outcome.
    func prusaAssignConfirmation(
        _ pending: Binding<PendingPrusaAssign?>, service: PrusaConnectPrinterService?,
        onFinished: @escaping (PendingPrusaAssign, PrusaAssignOutcome) -> Void = { _, _ in }
    ) -> some View {
        modifier(PrusaAssignConfirmation(pending: pending, service: service, onFinished: onFinished))
    }
}

private struct PrusaAssignConfirmation: ViewModifier {
    @Binding var pending: PendingPrusaAssign?
    let service: PrusaConnectPrinterService?
    let onFinished: (PendingPrusaAssign, PrusaAssignOutcome) -> Void
    @EnvironmentObject private var store: SpoolDataStore
    @State private var failed: (assign: PendingPrusaAssign, outcome: PrusaAssignOutcome)?
    /// Assigns whose spool was held at another head when they started.
    @State private var movedFrom: [String: Bool] = [:]

    func body(content: Content) -> some View {
        content
            .confirmationDialog(
                title(pending),
                isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } }),
                titleVisibility: .visible,
                presenting: pending
            ) { pending in
                Button(title(pending)) { assign(pending) }
            } message: { pending in
                Text(line(pending))
            }
            .alert(
                Text(failed?.outcome.alertTitle ?? ""),
                isPresented: Binding(get: { failed != nil }, set: { if !$0 { failed = nil } })
            ) {
                if let failed, failed.outcome == .notConfirmed || failed.outcome == .changedMeanwhile {
                    Button("Try Again") { assign(failed.assign) }
                    Button("OK", role: .cancel) {}
                } else {
                    Button("OK", role: .cancel) {}
                }
            } message: {
                Text(failureMessage)
            }
    }

    private func title(_ pending: PendingPrusaAssign?) -> String {
        guard let pending else { return "" }
        return String(localized: "Assign to \(pending.target.name)", comment: "Assign Spool popup title and button. The placeholder is the toolhead such as T2.")
    }

    /// A failed move may already have cleared the spool where it was: say so.
    private var failureMessage: String {
        guard let failed else { return "" }
        let message = failed.outcome.message ?? ""
        guard let service, failed.outcome != .notSameSpoolman,
              PrusaPositions.tool(holding: failed.assign.spool.id, device: service.deviceID, in: service.positions, except: nil) == nil,
              movedFrom[failed.assign.id] == true else { return message }
        let note = String(localized: "The spool is no longer assigned anywhere on this printer.",
                          comment: "Added to a failed Assign on a Prusa printer: the spool was cleared from its old head before the new write failed.")
        return message.isEmpty ? note : message + "\n\n" + note
    }

    private func line(_ pending: PendingPrusaAssign) -> String {
        guard let service else { return pending.spool.listTitle }
        let heldBy = PrusaPositions.tool(holding: pending.spool.id, device: service.deviceID, in: service.positions, except: pending.target.toolID)
            .flatMap { tool in service.targets.first { $0.toolID == tool } }
        let currentID = service.assignedSpoolID(pending.target.toolID)
        let current = currentID.flatMap { id in store.spools.first { $0.id == id } }
        return PrusaAssignLine.line(spool: pending.spool, target: pending.target, heldBy: heldBy, current: current, currentID: currentID)
    }

    private func assign(_ pending: PendingPrusaAssign) {
        guard let service else { return }
        movedFrom[pending.id] = PrusaPositions.tool(holding: pending.spool.id, device: service.deviceID, in: service.positions, except: pending.target.toolID) != nil
        Task {
            let outcome = await service.assign(pending.spool, to: pending.target.toolID)
            if outcome != .confirmed { failed = (pending, outcome) }
            onFinished(pending, outcome)
        }
    }
}
