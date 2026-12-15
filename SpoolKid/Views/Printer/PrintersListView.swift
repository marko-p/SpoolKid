//
//  PrintersListView.swift
//  SpoolKid
//
//  Purpose: The saved printers: tap to edit, swipe to remove, Add Printer.
//  Switching the shown printer is the Printer tab's menu, not this list.
//

//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

import SwiftUI

struct PrintersListView: View {
    /// The printer model's name: a brand, not translated.
    private let printerModel = "Snapmaker U1"
    @EnvironmentObject private var registry: PrinterRegistry
    @State private var showsAdd = false
    @State private var toRemove: SavedPrinter?
    @State private var removeFailed = false

    var body: some View {
        List {
            ForEach(registry.printers) { printer in
                NavigationLink {
                    PrinterSettingsView(mode: .edit(printer.id))
                } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(printer.name)
                            Text(printer.bambuddy != nil
                                ? String(localized: "Bambu Lab · BamBuddy", comment: "Saved printers list, subtitle of a Bambu printer reached through BamBuddy. Bambu Lab and BamBuddy are names; keep them.")
                                : printer.prusaConnect != nil
                                ? "Prusa · Prusa Connect"
                                : printer.address)
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        if printer.id == registry.selected?.id {
                            Image(systemName: "checkmark")
                                .foregroundStyle(Color.accentColor)
                                .accessibilityLabel(Text("Selected", comment: "Accessibility label on the checkmark beside the printer that is showing."))
                        }
                    }
                    .frame(minHeight: 44)
                }
                .swipeActions {
                    Button(role: .destructive) { toRemove = printer } label: {
                        Text("Remove", comment: "Swipe action on a saved printer: remove it.")
                    }
                }
            }
        }
        .overlay {
            if registry.printers.isEmpty {
                ContentUnavailableView {
                    Label {
                        Text("No Printers", comment: "Empty state of the saved printers list: no printer is saved yet.")
                    } icon: {
                        Image(systemName: "printer")
                    }
                } description: {
                    Text("Add a \(printerModel) to see its toolheads on the Printer tab.", comment: "Empty state of the saved printers list: what adding a printer gives. The placeholder is the printer model's name, Snapmaker U1; keep it as it is in every language.")
                } actions: {
                    Button { showsAdd = true } label: {
                        Text("Add Printer")
                    }
                    .buttonStyle(.borderedProminent)
                }
            }
        }
        .navigationTitle(Text("Printers", comment: "Navigation title of the list of saved printers."))
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button { showsAdd = true } label: {
                    Label { Text("Add Printer") } icon: { Image(systemName: "plus") }
                }
            }
        }
        .navigationDestination(isPresented: $showsAdd) { PrinterSettingsView(mode: .add) }
        .confirmationDialog(
            String(localized: "Remove this printer?", comment: "Confirmation title before removing a saved printer."),
            isPresented: Binding(get: { toRemove != nil }, set: { if !$0 { toRemove = nil } }),
            titleVisibility: .visible
        ) {
            Button("Remove Printer", role: .destructive) {
                if let printer = toRemove, !registry.remove(printer.id) { removeFailed = true }
                toRemove = nil
            }
        }
        .alert(
            String(localized: "The printer could not be removed.", comment: "Printer settings: shown when removing a saved printer failed; the printer stays listed."),
            isPresented: $removeFailed
        ) {
            Button("OK", role: .cancel) {}
        }
    }
}
