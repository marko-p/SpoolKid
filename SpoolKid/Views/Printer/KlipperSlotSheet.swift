//
//  KlipperSlotSheet.swift
//  SpoolKid
//
//  Purpose: One head or gate of a Klipper printer: its spool (which opens the
//  Spool page), what the printer reports, Clear, and Assign Spool as the one
//  big button. It can't be swiped away while a change is sent, because the
//  outcome's alert is raised from here.
//

//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

import SwiftUI

struct KlipperSlotSheet: View {
    let slotID: KlipperSlotID
    @EnvironmentObject private var printer: PrinterService
    @EnvironmentObject private var store: SpoolDataStore
    @Environment(\.dismiss) private var dismiss
    @State private var picking = false
    @State private var pending: PendingKlipperAssign?
    @State private var confirmsClear = false
    @State private var problem: String?

    /// A gate, else a head; a head that takes no spool itself (the gates do) is found among the heads.
    private var slot: KlipperSlot? { (printer.klipperTargets + printer.klipperHeads).first { $0.id == slotID } }
    private var isTarget: Bool { printer.klipperTargets.contains { $0.id == slotID } }
    private var refusal: KlipperAssignRefusal? { printer.assignRefusal(for: slotID, connectionTarget: store.connectionTarget) }

    var body: some View {
        NavigationStack {
            Form {
                if let slot {
                    spoolSection(slot)
                    // Before what the printer reports, so Assign shows at the sheet's half height.
                    if isTarget {
                        actions(slot)
                    } else {
                        Section {
                            Text("Spools are assigned in the multi-material unit.", comment: "Print head sheet on a Klipper printer with a multi-material unit, such as an ERCF or a Box Turtle: a spool is assigned to one of the unit's slots, not to the head.")
                                .foregroundStyle(.secondary)
                        }
                    }
                    if printer.klipperWriting {
                        HStack { ProgressView(); Text("Sending…", comment: "Prusa head sheet: a command or assignment is being sent.").foregroundStyle(.secondary) }
                    }
                    if let problem {
                        Text(problem).font(.body).foregroundStyle(.red)
                    }
                    printerSection(slot)
                }
            }
            .navigationTitle(KlipperSlot(id: slotID).name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }.disabled(printer.klipperWriting)
                }
            }
            .navigationDestination(isPresented: $picking) {
                SpoolSelectionView { spool in
                    picking = false
                    // After the picker has popped: a popup raised mid-pop is not shown.
                    Task {
                        try? await Task.sleep(for: .milliseconds(350))
                        problem = nil
                        pending = PendingKlipperAssign(spool: spool, slot: slotID)
                    }
                }
            }
            .klipperAssignConfirmation($pending)
            .confirmationDialog(
                Text("Clear \(KlipperSlot(id: slotID).name)?", comment: "Confirmation title before clearing one MMU slot's spool assignment on a Prusa printer. The placeholder is the slot, such as Head 1 · Slot 3."),
                isPresented: $confirmsClear, titleVisibility: .visible
            ) {
                Button("Clear", role: .destructive) { clear() }
            } message: {
                Text("The printer forgets which spool is here. Usage is no longer booked to it.", comment: "Confirmation message before clearing the spool of a head or gate on a Klipper printer.")
            }
        }
        .presentationDetents([.medium, .large])
        .interactiveDismissDisabled(printer.klipperWriting)
    }

    // MARK: - Sections

    private func spoolSection(_ slot: KlipperSlot) -> some View {
        let spool = printer.librarySpool(at: slot, in: store.spools, connectionTarget: store.connectionTarget)
        return Section {
            if let spool {
                NavigationLink {
                    SpoolPageLink(spoolID: spool.id)
                } label: {
                    HStack(spacing: 12) {
                        FilamentSwatch(colors: spool.filament.colors, size: 44)
                        VStack(alignment: .leading) {
                            Text(spool.listTitle)
                            if let left = spool.remainingWeightText {
                                Text("\(left) left", comment: "Prusa head sheet: the remaining weight of the assigned spool. %@ is the weight, such as 244 g.")
                                    .font(.subheadline).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                .frame(minHeight: 44)
            } else if let id = slot.spoolID {
                Text("Spool #\(id)", comment: "Prusa head sheet: the assigned spool, named by its Spoolman id because the Library doesn't list it. %lld is the id.")
                if let note = KlipperSlotText.missingNote(slot, spool: nil) {
                    Label(note, systemImage: "info.circle").foregroundStyle(.secondary)
                }
            } else {
                Text("No spool assigned", comment: "Prusa head sheet: Spoolman Connect has no spool at this head or slot.").foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private func printerSection(_ slot: KlipperSlot) -> some View {
        if slot.fill != .unknown || slot.material != nil || slot.filamentName != nil {
            Section("On the Printer") {
                if let name = slot.filamentName {
                    LabeledContent(String(localized: "Filament", comment: "Head or gate sheet on a Klipper printer: row label for the filament name the printer reports."), value: name)
                }
                if let material = slot.material {
                    LabeledContent(String(localized: "Material", comment: "Prusa head sheet: the material the printer reports for the head."), value: material)
                }
                LabeledContent(String(localized: "Status", comment: "Prusa head sheet: the head's state row."), value: KlipperSlotText.state(slot.fill))
            }
        }
    }

    @ViewBuilder
    private func actions(_ slot: KlipperSlot) -> some View {
        if slot.spoolID != nil {
            Section {
                ToolheadTileGrid(rows: [[ToolheadTile(
                    title: String(localized: "Clear", comment: "Toolhead sheet action tile: make the printer forget the toolhead's filament."),
                    systemImage: "trash", destructive: true,
                    isEnabled: printer.canChangeKlipperSlots
                ) { confirmsClear = true }]])
            }
            .listRowInsets(EdgeInsets())
            .listRowBackground(Color.clear)
        }
        Section {
            ToolheadBigButton(
                title: String(localized: "Assign Spool", comment: "Toolhead sheet big button: pick a Library spool for the toolhead."),
                systemImage: "arrow.left.arrow.right", prominent: true
            ) { picking = true }
            .disabled(refusal != nil || printer.klipperWriting)
        } footer: {
            if let refusal { Text(refusal.message).font(.body) }
        }
        .listRowInsets(EdgeInsets())
        .listRowBackground(Color.clear)
    }

    private func clear() {
        problem = nil
        Task { problem = await printer.clear(slotID).message }
    }
}
