//
//  DiagnosticsHubView.swift
//  SpoolKid
//
//  Purpose: One place for everything a test user can capture and contribute.
//  Reached from the bug button, which only exists while the single
//  "Help Improve SpoolKid" switch is on.
//
//  Each entry is a feature being actively worked on. When one ships, its row
//  leaves — this screen is not an archive of past experiments.
//

//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

import SwiftUI

struct DiagnosticsHubView: View {

    /// Held only to hand to the Tag Explorer, which needs a live NFC session.
    /// `NFCManager` is passed by parameter throughout the app rather than
    /// placed in the environment; this screen is on that path.
    @ObservedObject var nfcManager: NFCManager

    @State private var captures: [DiagnosticCapture] = []
    @State private var writeFailureCount = 0
    @State private var sharing = DiagnosticCaptureSharing()
    @State private var confirmingClear = false

    /// Spelled out because the synthesized memberwise initializer would inherit
    /// the `private` of the stored properties below and stop the tabs from
    /// constructing this view.
    init(nfcManager: NFCManager) {
        _nfcManager = ObservedObject(wrappedValue: nfcManager)
    }

    var body: some View {
        List {
            Section {
                Text(Self.assurance)
                    .font(.body)
                Link(destination: Self.issuesURL) {
                    Label("Open an issue on GitHub", systemImage: "ladybug")
                }
            } footer: {
                Text(Self.whereToSend)
                    .font(.subheadline)
            }

            labelScanSection

            Section {
                NavigationLink {
                    BLEScaleExplorerView()
                } label: {
                    Label {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Bluetooth Scale")
                            Text("Find a scale and record what it sends, with photos of its display.")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                    } icon: {
                        Image(systemName: "scalemass")
                    }
                }
            } header: {
                Text("Weighing")
            } footer: {
                Text("SpoolKid reads AiLink-family scales already — set one up in Settings → Bluetooth Scale. This is for the ones it cannot read: a capture from yours is what makes those possible.")
                    .font(.subheadline)
            }

            Section {
                NavigationLink {
                    TD1SCaptureView()
                } label: {
                    Label {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("TD1S")
                            Text("Record what a Biqu TD1S sends over USB while it scans.")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                    } icon: {
                        Image(systemName: "eyedropper")
                    }
                }
            } header: {
                Text("Color & TD")
            } footer: {
                Text("SpoolKid reads the TD1S already — use the eyedropper on the filament form. A capture helps when a reading comes out wrong or not at all.", comment: "Help Improve SpoolKid, footer of the TD1S row. TD1S is a product name; the eyedropper is a button.")
                    .font(.subheadline)
            }

            Section {
                NavigationLink {
                    TagDumpExplorerView(nfcManager: nfcManager)
                } label: {
                    Label {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Tag Explorer")
                            Text("Read a whole tag, including the parts SpoolKid does not understand.")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                    } icon: {
                        Image(systemName: "wave.3.right")
                    }
                }
                NavigationLink {
                    WriteFailuresView()
                } label: {
                    Label {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Failed Tag Writes")
                            Text("Kept automatically when writing a tag fails.", comment: "Help Improve SpoolKid, second line of the Failed Tag Writes row.")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                    } icon: {
                        Image(systemName: "exclamationmark.triangle")
                    }
                }
                .badge(writeFailureCount)
            } header: {
                Text("Tags")
            } footer: {
                Text("Anycubic ACE tags are the ones we know least about — nobody has looked past the part SpoolKid decodes. A dump from a factory spool is what changes that.")
                    .font(.subheadline)
            }

            Section {
                Text("Turn all of this off again in the iOS Settings app, under SpoolKid → Help Improve SpoolKid. Switching it off stops new captures; it does not delete the ones already here.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
        .navigationTitle("Help Improve SpoolKid")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            captures = DiagnosticCaptureStore.list(kind: .labelScan)
            writeFailureCount = DiagnosticCaptureStore.list(kind: .writeFailure).count
        }
        .diagnosticCaptureShareSheet($sharing)
        .confirmationDialog(
            "Delete all \(captures.count) kept label scans?",
            isPresented: $confirmingClear,
            titleVisibility: .visible
        ) {
            Button("Delete All", role: .destructive) {
                // Label scans only. Tag dumps live in the same folder and are
                // far harder to re-take, so they are not swept up by a button
                // whose title says "label scans".
                DiagnosticCaptureStore.clear(kind: .labelScan)
                captures = []
            }
            Button("Keep Them", role: .cancel) {}
        }
    }

    // MARK: - Label scans

    @ViewBuilder
    private var labelScanSection: some View {
        Section {
            if captures.isEmpty {
                Text("Nothing kept yet. Scan a filament label and finish the review screen — the scan is kept here automatically.")
                    .font(.body)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(captures) { capture in
                    DiagnosticCaptureRow(capture: capture, sharing: $sharing)
                }
                .onDelete { offsets in
                    for index in offsets { DiagnosticCaptureStore.remove(captures[index]) }
                    captures = DiagnosticCaptureStore.list(kind: .labelScan)
                }
                Button("Delete All", role: .destructive) { confirmingClear = true }
            }
            if let error = sharing.error {
                Text(error)
                    .font(.body)
                    .foregroundStyle(.red)
            }
        } header: {
            Text("Filament Label Scans")
        } footer: {
            // Says plainly that scans are being kept. The review screen no
            // longer mentions it (owner, 2026-09-06 — it belongs here, not in
            // the middle of adding a spool), so this is where a tester learns
            // what is on their phone and how to get rid of it.
            Text("Tap a scan to share it; packaging one takes a few seconds. While this is on, every label scan you finish reviewing is kept here — the photo, what was read from it, and the corrections you made. The corrections are the most useful part. The most recent \(DiagnosticCaptureStore.capacity) captures are kept in all — label scans and tag dumps share that budget — and the oldest drop off first.")
                .font(.subheadline)
        }
    }

    // MARK: - Copy

    /// Stated first, before anything is offered. A screen that collects things
    /// has to answer "where does this go?" before it asks for anything, and
    /// the honest answer here is short: nowhere, unless the user sends it.
    nonisolated static var assurance: String {
        String(localized: "Nothing here is sent automatically and nothing is uploaded. Each capture ends at a Share sheet you drive — you choose what leaves the phone, and when.", comment: "Help Improve SpoolKid, first paragraph: the privacy assurance for test captures.")
    }

    nonisolated static var whereToSend: String {
        String(localized: "To send one: open an issue on the SpoolKid GitHub repository and attach the file the Share sheet gives you. Say what the scale or label actually read, and what SpoolKid made of it.", comment: "Help Improve SpoolKid, footer: how to send a capture. GitHub is a product name.")
    }

    nonisolated static let issuesURL = URL(string: "https://github.com/marko-p/SpoolKid/issues/new")!
}
