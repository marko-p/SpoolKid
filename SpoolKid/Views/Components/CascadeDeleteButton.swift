//
//  CascadeDeleteButton.swift
//  SpoolKid
//
//  Purpose: The delete button for a vendor or filament form. Counts what
//  depends on the record before anything is deleted, and offers the cascade
//  rather than letting a backend refuse (or silently orphan) behind the user's
//  back.
//

//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

import SwiftUI

/// Replaces `DestructiveFormButton` for the two entities that can have
/// dependents. The step sequence is `DeleteConfirmationFlow`'s, the counting is
/// `SpoolDataStore.deletionImpact`'s, and this view only renders and routes (A2).
///
/// `DestructiveFormButton` stays for spools and locations, which have nothing
/// hanging off them.
struct CascadeDeleteButton: View {
    enum Record {
        case vendor(id: Int, name: String)
        case filament(id: Int, name: String)

        var name: String {
            switch self {
            case .vendor(_, let name), .filament(_, let name): name
            }
        }

        /// The button label and the confirmation action: "Delete Manufacturer" / "Delete Filament".
        var deleteTitle: String {
            switch self {
            case .vendor: String(localized: "Delete Manufacturer", comment: "Destructive button at the bottom of the manufacturer form, and the confirm action of its delete dialog.")
            case .filament: String(localized: "Delete Filament", comment: "Destructive button at the bottom of the filament form, and the confirm action of its delete dialog.")
            }
        }

        /// The first confirmation dialog's title.
        var confirmTitle: String {
            switch self {
            case .vendor: String(localized: "Delete Manufacturer?", comment: "Title of the delete confirmation dialog for a manufacturer.")
            case .filament: String(localized: "Delete Filament?", comment: "Title of the delete confirmation dialog for a filament.")
            }
        }

        /// Alert title when the delete failed.
        var failureTitle: String {
            switch self {
            case .vendor: String(localized: "Could Not Delete Manufacturer", comment: "Alert title when deleting a manufacturer failed.")
            case .filament: String(localized: "Could Not Delete Filament", comment: "Alert title when deleting a filament failed.")
            }
        }

        /// Fallback alert message when the delete failed and the server gave no reason.
        var failureFallback: String {
            switch self {
            case .vendor: String(localized: "The manufacturer could not be deleted.", comment: "Alert message when deleting a manufacturer failed without a more specific reason.")
            case .filament: String(localized: "The filament could not be deleted.", comment: "Alert message when deleting a filament failed without a more specific reason.")
            }
        }

        /// What a cascade takes: a vendor's filaments, a filament's spools.
        var dependentsTitle: String {
            switch self {
            case .vendor: String(localized: "Manufacturer Has Filaments", comment: "Title of the delete dialog shown when the manufacturer still has filaments that would be deleted with it.")
            case .filament: String(localized: "Filament Has Spools", comment: "Title of the delete dialog shown when the filament still has spools that would be deleted with it.")
            }
        }
    }

    let record: Record
    @ObservedObject var store: SpoolDataStore
    let confirmBeforeDelete: Bool
    /// Called after the record is actually gone — the form's `dismiss`.
    let onDeleted: () -> Void

    @State private var step: DeleteConfirmationFlow.Step?
    @State private var isWorking = false
    @State private var errorMessage: String?

    var body: some View {
        Button(role: .destructive) {
            begin()
        } label: {
            if isWorking {
                ProgressView().frame(maxWidth: .infinity)
            } else {
                Text(record.deleteTitle).frame(maxWidth: .infinity)
            }
        }
        .disabled(isWorking)
        .needsServer()
        .cascadeDeleteDialogs(
            step: $step,
            subject: record.name,
            confirmTitle: record.confirmTitle,
            confirmActionTitle: record.deleteTitle,
            dependentsTitle: record.dependentsTitle,
            storage: store.capabilities.storagePlace,
            confirmBeforeDelete: confirmBeforeDelete,
            perform: { cascade in Task { await perform(cascade: cascade) } }
        )
        .alert(
            Text(record.failureTitle),
            isPresented: Binding(
                get: { errorMessage != nil },
                set: { if !$0 { errorMessage = nil } }
            )
        ) {
            Button("OK", role: .cancel) { errorMessage = nil }
        } message: {
            Text(errorMessage ?? String(localized: "Unknown error", comment: "Fallback text in a failure alert when no error message is available."))
        }
    }

    // MARK: - Flow

    /// Counting comes first, always: the dialogs cannot be chosen before the
    /// dependents are known, and a count that could not be made deletes nothing.
    private func begin() {
        isWorking = true
        Task {
            let impact = await currentImpact()
            isWorking = false
            guard let impact else {
                errorMessage = store.errorMessage
                    ?? String(localized: "\(store.capabilities.displayName) could not be reached, so nothing was deleted.", comment: "Alert message when the delete could not start because the backend did not answer. %@ is the backend name.")
                return
            }
            let first = DeleteConfirmationFlow.start(impact: impact, confirmBeforeDelete: confirmBeforeDelete)
            if case .perform(let cascade) = first {
                await perform(cascade: cascade)
            } else {
                step = first
            }
        }
    }

    private func perform(cascade: Bool) async {
        isWorking = true
        let didDelete = await delete(cascade: cascade)
        isWorking = false
        let outcome = SaveOutcome.classify(
            didSave: didDelete,
            message: store.errorMessage,
            failureFallback: record.failureFallback
        )
        if outcome.didWrite { onDeleted() } else { errorMessage = outcome.failure }
    }

    private func currentImpact() async -> DeletionImpact? {
        switch record {
        case .vendor(let id, _): await store.deletionImpact(vendorIDs: [id])
        case .filament(let id, _): await store.deletionImpact(filamentIDs: [id])
        }
    }

    private func delete(cascade: Bool) async -> Bool {
        switch record {
        case .vendor(let id, _):
            cascade ? await store.deleteVendorCascading(id: id) : await store.deleteVendor(id: id)
        case .filament(let id, _):
            cascade ? await store.deleteFilamentCascading(id: id) : await store.deleteFilament(id: id)
        }
    }
}
