//
//  UpdateLocationTagRow.swift
//  SpoolKid
//
//  Purpose: The offer to write a location tag again when it was written before
//  location tags carried the link that lets iOS open Assign Spools.
//

//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

import SwiftUI

struct UpdateLocationTagRow: View {
    var isDisabled = false
    let onUpdate: () -> Void

    var body: some View {
        VStack(spacing: 8) {
            Text("Update this tag, and your iPhone can open Assign Spools from it even when SpoolKid is closed.", comment: "Explains the Update Tag button, shown for a location tag written by an older version of SpoolKid. Assign Spools is a screen name.")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Button(action: onUpdate) {
                Text("Update Tag", comment: "Button that writes the scanned location tag again, so that touching it opens SpoolKid.")
            }
            .buttonStyle(.bordered)
            .disabled(isDisabled)
        }
        .frame(maxWidth: .infinity)
    }
}
