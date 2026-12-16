//
//  CardCustomizeView.swift
//  SpoolKid
//
//  Purpose: In-app show/hide for a screen's optional cards (fixed order),
//  Home's and the Printer tab's. Writes through to `CardLayoutStore`. The
//  screen's always-shown card is named in the footer, not listed.
//

//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

import SwiftUI

struct CardCustomizeView<Kind: CustomizableCard>: View {
    let store: CardLayoutStore<Kind>
    /// Which cards are always shown.
    let footer: Text
    let onDone: () -> Void

    @State private var visibility: [String: Bool] = [:]

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    ForEach(Kind.allCases) { kind in
                        Toggle(kind.title, isOn: Binding(
                            get: { visibility[kind.rawValue] ?? store.isVisible(kind) },
                            set: { newValue in
                                visibility[kind.rawValue] = newValue
                                store.setVisible(newValue, for: kind)
                            }
                        ))
                    }
                } footer: {
                    footer
                }
            }
            .navigationTitle("Customize")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { onDone() }
                }
            }
            .onAppear {
                for kind in Kind.allCases { visibility[kind.rawValue] = store.isVisible(kind) }
            }
        }
    }
}
