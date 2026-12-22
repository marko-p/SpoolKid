//
//  DiagnosticCaptureRow.swift
//  SpoolKid
//
//  Purpose: A kept capture's row, tapped to share it, and the Share sheet the
//  row's page presents. Used by Help Improve SpoolKid's label scans and by
//  Failed Tag Writes.
//

//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

import SwiftUI

/// One page's sharing: held by the page as `@State`, read by its rows.
struct DiagnosticCaptureSharing {
    var url: URL?
    /// The capture being prepared for sharing. Held until the Share sheet is
    /// DISMISSED, not until the zip finishes: what a tester waits on is
    /// `UIActivityViewController` presenting itself, not the archive
    /// (owner device pass, 2026-09-07).
    var packagingID: DiagnosticCapture.ID?
    var error: String?
}

struct DiagnosticCaptureRow: View {
    let capture: DiagnosticCapture
    @Binding var sharing: DiagnosticCaptureSharing

    var body: some View {
        Button(action: share) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(capture.summary)
                        .font(.body)
                    Text(capture.capturedAt.formatted(date: .abbreviated, time: .shortened))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if sharing.packagingID == capture.id {
                    ProgressView()
                } else {
                    Image(systemName: "square.and.arrow.up")
                        .foregroundStyle(.tint)
                }
            }
        }
        .foregroundStyle(.primary)
        // Every OTHER row is disabled while one is preparing. The spinning
        // row itself stays enabled so its `ProgressView` renders and animates
        // undimmed; `share` guards against the second tap.
        .disabled(sharing.packagingID != nil && sharing.packagingID != capture.id)
    }

    private func share() {
        guard sharing.packagingID == nil else { return }
        sharing.packagingID = capture.id
        sharing.error = nil
        // Off the main actor: zipping a capture with its label photo blocks
        // for long enough that the screen looks frozen (owner device pass,
        // 2026-09-07).
        Task {
            do {
                sharing.url = try await DiagnosticCaptureStore.packaged(capture)
            } catch {
                sharing.error = String(localized: "That capture could not be packaged: \(error.localizedDescription)", comment: "TD1S Capture error when preparing a capture to share. %@ is the system's explanation.")
                sharing.packagingID = nil
            }
        }
    }
}

extension View {
    func diagnosticCaptureShareSheet(_ sharing: Binding<DiagnosticCaptureSharing>) -> some View {
        sheet(isPresented: Binding(
            get: { sharing.wrappedValue.url != nil },
            set: {
                if !$0 {
                    sharing.wrappedValue.url = nil
                    // The row stops spinning here, not when the zip ends:
                    // the sheet being up is the end of the wait.
                    sharing.wrappedValue.packagingID = nil
                }
            }
        )) {
            if let url = sharing.wrappedValue.url { ActivityShareSheet(url: url) }
        }
    }
}
