//
//  LocationFormView.swift
//  SpoolKid
//
//  Purpose: Form for renaming an existing location in Spoolman.
//

//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

import SwiftUI

struct LocationFormView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.serverLink) private var serverLink

    @ObservedObject var store: SpoolDataStore
    let currentLocation: String
    var onRenamed: ((String) -> Void)? = nil

    @AppStorage(AppConfig.confirmBeforeDeleteKey) private var confirmBeforeDelete = true
    @State private var newLocationName: String = ""
    @State private var isSaving = false
    @State private var errorMessage: String?
    @State private var deleteErrorMessage: String?

    private var deleteMessage: String {
        switch store.capabilities.storagePlace {
        case .onDevice:
            String(localized: "Delete location confirmation (library)", defaultValue: "\(currentLocation) will be permanently deleted from your library.", comment: "Confirmation message for deleting a location from the on-device Library. %@ is the location name.")
        case .server(let name):
            String(localized: "Delete location confirmation (server)", defaultValue: "\(currentLocation) will be permanently deleted from \(name).", comment: "Confirmation message for deleting a location from a server. First %@ is the location name, second %@ the backend name, such as Spoolman.")
        }
    }

    var body: some View {
        Form {
            ServerDownFormNote()
            Section {
                Text(currentLocation)
            } header: {
                Text("Current", comment: "Section header in the rename-location form above the location's current name.")
            }

            Section {
                TextField("New location name", text: $newLocationName)
            } header: {
                Text("Rename", comment: "Section header in the rename-location form above the new-name field.")
            }

            Section {
                DestructiveFormButton(
                    title: String(localized: "Delete Location", comment: "Destructive button at the bottom of the rename-location form."),
                    confirmTitle: String(localized: "Delete Location?", comment: "Title of the confirmation dialog for deleting a location."),
                    confirmMessage: deleteMessage,
                    confirmBeforeDelete: confirmBeforeDelete
                ) {
                    Task {
                        let deleted = await store.deleteLocation(currentLocation)
                        let outcome = SaveOutcome.classify(
                            didSave: deleted,
                            message: store.errorMessage,
                            failureFallback: String(localized: "The location could not be deleted.", comment: "Error shown when deleting a location failed and the backend gave no reason.")
                        )
                        if outcome.didWrite { dismiss() } else { deleteErrorMessage = outcome.failure }
                    }
                }
            }
            .needsServer()
        }
        .readableContentWidth()
        .keyboardDoneBar()
        .selectsTextOnFocus()
        .navigationTitle("Rename Location")
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancel") { dismiss() }
            }

            ToolbarItem(placement: .confirmationAction) {
                Button("Save") {
                    saveRename()
                }
                .disabled(isSaveDisabled)
                .needsServer()
            }
        }
        .alert(
            "Could Not Rename Location",
            isPresented: Binding(
                get: { errorMessage != nil },
                set: { if !$0 { errorMessage = nil } }
            )
        ) {
            Button("OK", role: .cancel) { errorMessage = nil }
        } message: {
            Text(errorMessage ?? String(localized: "Unknown error", comment: "Alert message when saving failed and no reason is known."))
        }
        .alert(
            "Could Not Delete Location",
            isPresented: Binding(
                get: { deleteErrorMessage != nil },
                set: { if !$0 { deleteErrorMessage = nil } }
            )
        ) {
            Button("OK", role: .cancel) { deleteErrorMessage = nil }
        } message: {
            Text(deleteErrorMessage ?? String(localized: "Unknown error", comment: "Alert message when saving failed and no reason is known."))
        }
        .onAppear {
            newLocationName = currentLocation
        }
    }

    private var isSaveDisabled: Bool {
        let trimmed = newLocationName.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty || trimmed == currentLocation || isSaving
    }

    private func saveRename() {
        let trimmed = newLocationName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != currentLocation else { return }

        Task {
            isSaving = true
            defer { isSaving = false }

            let written = await serverLink.outcome {
                await store.renameLocation(currentName: currentLocation, newName: trimmed)
            }

            if case .saved = written {
                onRenamed?(trimmed)
                dismiss()
                return
            }

            errorMessage = SaveNote.failure(written, otherwise: store.errorMessage ?? String(localized: "The location could not be renamed.", comment: "Error shown when renaming a location failed and the backend gave no reason."))
        }
    }
}
