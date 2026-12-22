//
//  WriteFailuresView.swift
//  SpoolKid
//
//  Purpose: The tag writes that failed on this iPhone's reader, kept while
//  Help Improve SpoolKid is on: tap one to share it, swipe to delete it, or
//  delete them all.
//

//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

import SwiftUI

struct WriteFailuresView: View {
    @State private var failures: [DiagnosticCapture] = []
    @State private var sharing = DiagnosticCaptureSharing()
    @State private var confirmingClear = false

    var body: some View {
        List {
            Section {
                if failures.isEmpty {
                    Text("Nothing kept yet. When writing a tag fails, the failure is kept here automatically.")
                        .font(.body)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(failures) { capture in
                        DiagnosticCaptureRow(capture: capture, sharing: $sharing)
                    }
                    .onDelete { offsets in
                        for index in offsets { DiagnosticCaptureStore.remove(failures[index]) }
                        reload()
                    }
                }
                if let error = sharing.error {
                    Text(error)
                        .font(.body)
                        .foregroundStyle(.red)
                }
            } footer: {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Tap one to share it. While this is on, every tag write that fails is kept here, in any format — the system's error in full, the tag's type and serial number, and the bytes SpoolKid tried to write.")
                    Text("The most recent \(DiagnosticCaptureStore.capacity) are kept.", comment: "Failed Tag Writes, second footer line: how many failed writes are kept. %lld is that number; the catalog has plural forms.")
                }
                .font(.subheadline)
            }
            if !failures.isEmpty {
                Section {
                    Button("Delete All", role: .destructive) { confirmingClear = true }
                }
            }
        }
        .navigationTitle("Failed Tag Writes")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear(perform: reload)
        .diagnosticCaptureShareSheet($sharing)
        .confirmationDialog(
            Text("Delete all \(failures.count) failed tag writes?", comment: "Failed Tag Writes, title of the Delete All confirmation. %lld is how many are kept; the catalog has plural forms."),
            isPresented: $confirmingClear,
            titleVisibility: .visible
        ) {
            Button("Delete All", role: .destructive) {
                DiagnosticCaptureStore.clear(kind: .writeFailure)
                reload()
            }
            Button("Keep Them", role: .cancel) {}
        }
    }

    private func reload() {
        failures = DiagnosticCaptureStore.list(kind: .writeFailure)
    }
}
