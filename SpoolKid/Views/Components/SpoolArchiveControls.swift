//
//  SpoolArchiveControls.swift
//  SpoolKid
//
//  Purpose: Archive, or for an archived spool Unarchive and Delete Spool
//  Permanently. Delete is offered only once a spool is archived (owner,
//  2026-11-03). Shared by the spool form and the Spool page; the caller runs
//  each write and reports its outcome.
//

//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

import SwiftUI

struct SpoolArchiveControls: View {
    let spool: Spool
    @ObservedObject var store: SpoolDataStore
    let confirmBeforeDelete: Bool
    /// Runs a write: its failure-alert title, the fallback failure text, and
    /// the write itself.
    let run: (_ failureTitle: String, _ fallback: String, _ write: @escaping () async -> Bool) -> Void

    var body: some View {
        Group { controls }.needsServer()
    }

    /// Names the spool's filament, else says "This spool".
    private var deleteMessage: String {
        switch (store.capabilities.storagePlace, spool.filament.name) {
        case (.onDevice, let name?):
            return String(localized: "\(name) will be permanently deleted from your library. This cannot be undone.", comment: "Confirmation dialog message for deleting a spool from the on-device Library. %@ is the spool's filament name.")
        case (.onDevice, nil):
            return String(localized: "This spool will be permanently deleted from your library. This cannot be undone.", comment: "Confirmation dialog message for deleting a spool from the on-device Library whose filament has no name.")
        case (.server(let storage), let name?):
            return String(localized: "\(name) will be permanently deleted from \(storage). This cannot be undone.", comment: "Confirmation dialog message for deleting a spool. First %@ is the spool's filament name, second %@ is the server backend name, such as Spoolman.")
        case (.server(let storage), nil):
            return String(localized: "This spool will be permanently deleted from \(storage). This cannot be undone.", comment: "Confirmation dialog message for deleting a spool whose filament has no name. %@ is the server backend name, such as Spoolman.")
        }
    }

    @ViewBuilder private var controls: some View {
        if spool.archived == true {
            Button {
                run(String(localized: "Could Not Unarchive Spool", comment: "Alert title when unarchiving a spool failed."),
                    String(localized: "The spool could not be unarchived.", comment: "Alert message when unarchiving a spool failed and the backend gave no reason.")) {
                    await store.setSpoolArchived(id: spool.id, archived: false)
                }
            } label: {
                Label("Unarchive Spool", systemImage: "arrow.uturn.up")
                    .frame(maxWidth: .infinity)
            }
            DestructiveFormButton(
                title: String(localized: "Delete Spool Permanently", comment: "Button on an archived spool's page and form that deletes the spool for good."),
                confirmTitle: String(localized: "Delete Spool?", comment: "Confirmation dialog title for deleting a spool."),
                confirmMessage: deleteMessage,
                confirmBeforeDelete: confirmBeforeDelete
            ) {
                run(String(localized: "Could Not Delete Spool", comment: "Alert title when deleting a spool failed."),
                    String(localized: "The spool could not be deleted.", comment: "Alert message when deleting a spool failed and the backend gave no reason.")) {
                    await store.deleteSpool(id: spool.id)
                }
            }
        } else {
            DestructiveFormButton(
                title: String(localized: "Archive Spool", comment: "Button on a spool's page and form that archives the spool."),
                confirmTitle: String(localized: "Archive Spool?", comment: "Confirmation dialog title for archiving a spool."),
                confirmMessage: String(localized: "It will be hidden from the spool list. You can show archived spools again from the list menu.", comment: "Confirmation dialog message for archiving a spool."),
                confirmBeforeDelete: confirmBeforeDelete
            ) {
                run(String(localized: "Could Not Archive Spool", comment: "Alert title when archiving a spool failed."),
                    String(localized: "The spool could not be archived.", comment: "Alert message when archiving a spool failed and the backend gave no reason.")) {
                    await store.setSpoolArchived(id: spool.id, archived: true)
                }
            }
        }
    }
}
