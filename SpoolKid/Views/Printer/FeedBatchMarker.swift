//
//  FeedBatchMarker.swift
//  SpoolKid
//
//  Purpose: The mark under a toolhead while the Printer tab picks toolheads
//  for a batch Load or Unload (tick circle) or runs one (its progress).
//

//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

import SwiftUI

struct FeedBatchMarker: View {
    let state: FeedBatchMarkerState
    /// Why a toolhead with a dash can't take part, shown under it.
    var reason: String? = nil
    /// Ticks or unticks; nil while a batch runs.
    let toggle: (() -> Void)?

    private var caption: String? {
        switch state {
        case .active(let label): label
        case .unavailable: reason
        default: nil
        }
    }

    var body: some View {
        VStack(spacing: 2) {
            Button { toggle?() } label: {
                mark
                    .font(.title2)
                    .frame(width: 32, height: 32)
                    // One-handed at the bench: the whole mark is the target.
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(toggle == nil || state == .unavailable)
            .accessibilityLabel(accessibilityText)
            .accessibilityAddTraits(state == .ticked ? .isSelected : [])
            // Outside the button, so a disabled mark doesn't dim why (live pass 2026-12-03).
            if let caption {
                Text(verbatim: caption)
                    .font(.caption2).foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .lineLimit(2).minimumScaleFactor(0.7)
                    .accessibilityHidden(true)
            }
        }
    }

    @ViewBuilder
    private var mark: some View {
        switch state {
        case .unavailable:
            Image(systemName: "minus").foregroundStyle(.tertiary)
        case .unticked:
            Image(systemName: "circle").foregroundStyle(.secondary)
        case .ticked, .done:
            Image(systemName: "checkmark.circle.fill").foregroundStyle(.white, .green)
        case .waiting:
            Image(systemName: "circle.dotted").foregroundStyle(.secondary)
        case .active:
            ProgressView()
        case .failed:
            Image(systemName: "exclamationmark.circle.fill").foregroundStyle(.white, .red)
        case .skipped:
            Image(systemName: "minus.circle").foregroundStyle(.secondary)
        }
    }

    private var accessibilityText: Text {
        switch state {
        case .unavailable:
            if let reason {
                Text("Can't take part: \(reason)", comment: "Printer tab, batch Load or Unload: VoiceOver for a toolhead that can't be ticked. The placeholder says why, such as Set filament first.")
            } else {
                Text("Can't take part", comment: "Printer tab, batch Load or Unload: VoiceOver for a toolhead that can't be ticked.")
            }
        case .skipped: Text("Skipped", comment: "Printer tab, batch Load or Unload: VoiceOver for a toolhead the batch ended before reaching (Cancel or a failure).")
        case .unticked: Text("Not selected", comment: "Printer tab, batch Load or Unload: VoiceOver for a toolhead that is not ticked.")
        case .ticked: Text("Selected", comment: "Printer tab, batch Load or Unload: VoiceOver for a ticked toolhead.")
        case .waiting: Text("Waiting", comment: "Printer tab, batch Load or Unload: VoiceOver for a toolhead whose turn has not come.")
        case .active(let label?): Text(verbatim: label)
        case .active(nil): Text("In progress", comment: "Printer tab, batch Load or Unload: VoiceOver for the toolhead under way.")
        case .done: Text(String(localized: "Done (batch step)", defaultValue: "Done", comment: "Printer tab, batch Load or Unload: VoiceOver for a toolhead that finished."))
        case .failed: Text(String(localized: "Failed (batch step)", defaultValue: "Failed", comment: "Printer tab, batch Load or Unload: VoiceOver for the toolhead whose step failed."))
        }
    }
}
