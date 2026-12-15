//
//  BambuSlotSheet.swift
//  SpoolKid
//
//  Purpose: The sheet a tap on a Bambu printer slot opens: what the slot holds, then Mount a Spool, Load, Re-read Tag, Write Slot Tag and Remove Spool. Commands go to the service; their outcomes are shown here, in the sheet, which outlives the command.
//

//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//


import SwiftUI

struct BambuSlotSheet: View {
    let slot: BambuSlot
    @ObservedObject var service: BamBuddyPrinterService
    /// Write Slot Tag is offered only where this device writes NFC and the printer has a serial.
    let canWriteTag: Bool
    /// Mount and Write Slot Tag leave this sheet first; the tab runs them once it has closed.
    let onMount: (BambuSlot) -> Void
    let onWriteTag: (BambuSlot) -> Void

    @EnvironmentObject private var store: SpoolDataStore
    @Environment(\.dismiss) private var dismiss
    @State private var confirmsLoad = false
    @State private var confirmsRemove = false
    @State private var outcome: BambuCommandOutcome?
    /// A command of this sheet runs now; another's (a bar command, a Mount) never locks it.
    @State private var working = false

    private var status: BamBuddyStatus? { service.status }
    private var tray: BamBuddyTray? { status?.tray(at: slot) }
    private var isFilled: Bool { tray?.isLoaded == true }
    private var hasAssignment: Bool { service.assignments.contains { $0.amsId == slot.ams && $0.trayId == slot.tray } }
    private var isOnline: Bool { service.connection == .online && status?.connected == true }
    private var isPrinting: Bool { status?.isPrinting == true }
    private var isLoadedNow: Bool { status?.loadedSlot == slot }
    /// Nothing else may start while this sheet's own command runs.
    private var canCommand: Bool { isOnline && !working }

    var body: some View {
        NavigationStack {
            List {
                Section { holdsRow }
                Section {
                    mountButton
                    if isFilled { loadButton }
                    if isFilled && !slot.isExternal { rereadButton }
                    if canWriteTag { writeTagButton }
                    if BambuSlotActions.offersRemove(isFilled: isFilled, hasAssignment: hasAssignment) { removeButton }
                }
            }
            .navigationTitle(status.map { slot.name(in: $0.units) } ?? "")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    if working { ProgressView() } else { Button("Done") { dismiss() } }
                }
            }
            .confirmationDialog(loadTitle, isPresented: $confirmsLoad, titleVisibility: .visible) {
                Button("Load") { run { await service.load(slot) } }
            } message: {
                if let line = loadFirstLine { Text(verbatim: line) }
            }
            .confirmationDialog(
                Text("Remove Spool from This Slot?", comment: "Confirmation title on a Bambu printer slot: forget which spool is in it."),
                isPresented: $confirmsRemove, titleVisibility: .visible
            ) {
                Button("Remove", role: .destructive) { run { await service.removeAssignment(slot) } }
            } message: {
                Text("BamBuddy forgets which spool is in this slot. The printer keeps the slot's filament settings.", comment: "Confirmation message when removing a spool's record from a Bambu printer slot: only BamBuddy's record goes, not the printer's tray settings.")
            }
            .alert(outcome?.alertTitle ?? "", isPresented: Binding(get: { outcome != nil }, set: { if !$0 { outcome = nil } }), presenting: outcome) { _ in
                Button("OK", role: .cancel) {}
            } message: { shown in
                if let message = shown.alertMessage { Text(verbatim: message) }
            }
        }
        .presentationDetents([.medium, .large])
        // A swipe-away mid-command would lose the outcome alert, which lives in this sheet.
        .interactiveDismissDisabled(working)
    }

    private var loadTitle: String { status.map { BambuLoadText.confirmTitle(slot: slot, status: $0) } ?? "" }
    private var loadFirstLine: String? { status.flatMap { BambuLoadText.unloadFirstLine(status: $0, loading: slot) } }

    /// Runs a command; its outcome is shown once, here, whatever the cards behind did meanwhile.
    private func run(_ command: @escaping () async -> BambuCommandOutcome) {
        guard canCommand else { return }
        working = true
        Task {
            let result = await command()
            working = false
            // A confirmed command needs no alert: the card behind shows it.
            if result != .confirmed { outcome = result }
        }
    }

    private var holdsRow: some View {
        HStack(spacing: 12) {
            AceBaySwatch(colors: FilamentColors(hexes: tray?.colorHex.map { [$0] } ?? []), hasFilament: isFilled, needsAttention: false)
            VStack(alignment: .leading, spacing: 2) {
                if isFilled {
                    Text(verbatim: [tray?.material, tray?.subBrand].compactMap { $0 }.joined(separator: " ")).font(.headline)
                    if isLoadedNow {
                        Text("Loaded", comment: "Printer tab, toolhead card: filament is at the toolhead.").font(.subheadline).foregroundStyle(.secondary)
                    }
                } else {
                    Text("Empty").font(.headline).foregroundStyle(.secondary)
                }
            }
        }
    }

    private var mountButton: some View {
        Button {
            onMount(slot)
            dismiss()
        } label: {
            Text("Mount a Spool…", comment: "Menu item of a Bambu printer slot: opens the guided session to mount a spool into it.")
            if case .unavailable(let reason) = service.mountAvailability { Text(verbatim: reason) }
        }
        .disabled(service.mountAvailability != .available || service.isBusy || working || !isOnline)
    }

    private var loadButton: some View {
        Button { confirmsLoad = true } label: { Text("Load") }
            .disabled(!canCommand || isPrinting || isLoadedNow)
    }

    private var rereadButton: some View {
        Button { run { await service.rereadTag(slot) } } label: {
            Text("Re-read Tag", comment: "Button on a Bambu printer slot's sheet: the printer reads the slot's RFID tag again.")
        }
        .disabled(!canCommand || isPrinting)
    }

    private var writeTagButton: some View {
        Button {
            onWriteTag(slot)
            dismiss()
        } label: {
            Text("Write Slot Tag", comment: "Menu item of a Bambu printer slot: writes an NFC tag that names the slot, to stick on the AMS.")
        }
        // Both leave the sheet, which would lose its own running outcome.
        .disabled(service.isBusy || working)
    }

    private var removeButton: some View {
        Button(role: .destructive) { confirmsRemove = true } label: {
            Text("Remove Spool", comment: "Button on a Bambu printer slot's sheet: removes BamBuddy's record of the spool in the slot.")
        }
        .disabled(!canCommand)
    }
}

extension BambuSlot: Identifiable {
    var id: String { "\(ams)-\(tray)" }
}
