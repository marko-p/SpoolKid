//
//  TagActionSheet.swift
//  SpoolKid
//
//  Purpose: What Clone Tag and Empty This Tag ask when a U1 RFID reader can
//  do them too: what will happen, which reader does it, and the button.
//

//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

import SwiftUI

enum HubTagAction: String, Identifiable {
    case clone, empty

    var id: String { rawValue }
}

struct TagActionSheet: View {
    let action: HubTagAction
    /// Empty This Tag's explanation names who keeps the tag, so the hub words it.
    let message: String
    let purpose: TagReaderPurpose
    @Binding var reader: TagReader
    /// The action starts once the sheet is gone: a printer reader's progress
    /// and the system's NFC sheet both belong to the page under it.
    let onConfirm: () -> Void

    @EnvironmentObject private var printer: PrinterService
    @EnvironmentObject private var store: SpoolDataStore
    @Environment(\.readerAvailability) private var readers
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TagReaderPicker(selection: $reader, purpose: purpose)
                } footer: {
                    Text(message).font(.subheadline)
                }
                Section {
                    Button(role: action == .empty ? .destructive : nil) {
                        onConfirm()
                        dismiss()
                    } label: {
                        Text(buttonTitle)
                            .font(.headline)
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .disabled(!TagReaderOption.canStart(
                        selection: reader, purpose: purpose, printer: printer,
                        store: store, deviceReadsNFC: readers.deviceReadsNFC))
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", role: .cancel) { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private var title: LocalizedStringKey {
        switch action {
        case .clone: "Clone Tag"
        case .empty: "Empty This Tag?"
        }
    }

    private var buttonTitle: LocalizedStringKey {
        switch action {
        case .clone: "Clone Tag"
        case .empty: "Erase Tag"
        }
    }
}
