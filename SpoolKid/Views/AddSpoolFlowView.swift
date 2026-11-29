//
//  AddSpoolFlowView.swift
//  SpoolKid
//
//  Purpose: The Add Spool sheet. It opens on the filament search. Once a
//  filament is picked, the spool form replaces the search as the sheet's
//  root, so the form's own Cancel and Save close the whole sheet.
//

//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

import SwiftUI

struct AddSpoolFlowView: View {
    @ObservedObject var store: SpoolDataStore

    @Environment(\.dismiss) private var dismiss
    @State private var filamentID: Int?
    @State private var scanning = false
    @State private var newFilamentData: FilamentTagData?
    @State private var scanNote: String?
    /// What the scanner read, acted on once its cover has gone: a sheet asked for during the dismissal can be dropped.
    @State private var pendingOutput: UnifiedSmartScanOutput?

    var body: some View {
        NavigationStack {
            Group {
                if let filamentID {
                    SpoolFormView(store: store, initialFilamentId: filamentID)
                        .id("form-\(filamentID)")
                } else {
                    FilamentSelectionView(
                        selectedFilamentID: $filamentID, store: store, dismissesOnSelect: false,
                        onScanLabel: { scanNote = nil; scanning = true }, scanNote: $scanNote
                    )
                        .id("search")
                        .toolbar {
                            ToolbarItem(placement: .cancellationAction) {
                                Button("Cancel") { dismiss() }
                            }
                        }
                }
            }
        }
        .fullScreenCover(isPresented: $scanning, onDismiss: {
            if let output = pendingOutput {
                pendingOutput = nil
                route(output)
            }
        }) {
            UnifiedSmartScannerView(
                onOutput: { output, _ in
                    pendingOutput = output
                    scanning = false
                },
                onCancel: { scanning = false },
                onStatus: { _ in }
            )
            .edgesIgnoringSafeArea(.all)
        }
        .sheet(item: $newFilamentData) { data in
            NavigationStack {
                FilamentFormView(store: store, initialData: data, onSaveFilament: { created in
                    filamentID = created.id
                    newFilamentData = nil
                })
            }
        }
    }

    /// Runs what the scanner read through `AddSpoolLabelRoute`.
    private func route(_ output: UnifiedSmartScanOutput) {
        var tagData: FilamentTagData?
        var label: BackendLabel?
        var matchID: Int?
        switch output {
        case .qr(let payload):
            label = ScanResolutionService.backendLabel(fromQR: payload)
        case .ocr(let candidate):
            let data = ScanResolutionService.tagData(from: candidate)
            tagData = data
            if AddSpoolLabelRoute.canMatchExisting(candidate) {
                matchID = ScanResolutionService.findExistingFilament(
                    tagData: data, filaments: store.filaments
                )?.id
            }
        }
        switch AddSpoolLabelRoute.decide(
            ocrTagData: tagData, existingMatchID: matchID,
            backendLabel: label, activeBackend: store.capabilities.labelOrigin
        ) {
        case .selectFilament(let id): filamentID = id
        case .createFilament(let data): newFilamentData = data
        case .notAFilamentLabel:
            scanNote = String(localized: "That label isn't a filament label.", comment: "Note under Add Spool's filament search when a scanned label is not a filament label (a spool label, another server's label, a web address).")
        }
    }
}
