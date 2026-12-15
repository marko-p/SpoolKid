//
//  PrusaHeadSheet.swift
//  SpoolKid
//
//  Purpose: One Prusa head's sheet, laid out like the U1 toolhead sheet:
//  what the printer reports, the spool Spoolman Connect has there (or at
//  each MMU slot), the action tiles (Clear, Load, Unload) and Assign Spool
//  as the one big button. Outcomes show here; the sheet can't be swiped
//  away while a command runs.
//

//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

import SwiftUI

struct PrusaHeadSheet: View {
    let headID: String
    @ObservedObject var service: PrusaConnectPrinterService
    @EnvironmentObject private var store: SpoolDataStore
    @Environment(\.dismiss) private var dismiss
    @State private var picking: PrusaTarget?
    @State private var pending: PendingPrusaAssign?
    @State private var clearing: PrusaTarget?
    @State private var confirmsLoad = false
    @State private var confirmsUnload = false
    @State private var working = false
    @State private var problem: String?
    @State private var notice: String?
    @State private var showsSetupGuide = false

    private var head: PrusaHead? { service.heads.first { $0.toolID == headID } }
    /// The head itself, or each slot of its MMU.
    private var targets: [PrusaTarget] { service.targets.filter { $0.head == head?.index } }
    private var isOnline: Bool { service.connection == .online }
    private var canAssign: Bool { service.availability == .available && !service.isPrinting && !service.isBusy && !working }
    private var isActiveHead: Bool { head?.isActive == true || service.heads.count == 1 }
    private var canFeed: Bool { isOnline && isActiveHead && !service.isPrinting && !service.isBusy && !working }

    var body: some View {
        NavigationStack {
            Form {
                if let head {
                    printerSection(head)
                    ForEach(targets) { target in spoolSection(target) }
                    Section {
                        ToolheadTileGrid(rows: [tiles(head)])
                    } footer: {
                        if let reason = feedReason { Text(reason).font(.body) }
                    }
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)

                    if targets.count == 1, let target = targets.first {
                        Section {
                            ToolheadBigButton(
                                title: String(localized: "Assign Spool", comment: "Toolhead sheet big button: pick a Library spool for the toolhead."),
                                systemImage: "arrow.left.arrow.right", prominent: true
                            ) { picking = target }
                            .disabled(!canAssign)
                        } footer: {
                            if let reason = assignReason { Text(reason).font(.body) }
                        }
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                    } else if let reason = assignReason {
                        Section { Text(reason).font(.body).foregroundStyle(.secondary) }
                    }
                    if service.setupProblem != nil {
                        Section {
                            Button {
                                showsSetupGuide = true
                            } label: {
                                Text("How to Set Up", comment: "Button that opens the Spoolman Connect setup guide.")
                            }
                        }
                    }

                    if working {
                        HStack { ProgressView(); Text("Sending…", comment: "Prusa head sheet: a command or assignment is being sent.").foregroundStyle(.secondary) }
                    }
                    if let notice {
                        Label(notice, systemImage: "checkmark.circle").font(.body).foregroundStyle(.secondary)
                    }
                    if let problem {
                        Text(problem).font(.body).foregroundStyle(.red)
                    }
                }
            }
            .navigationTitle(head?.name ?? "")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }.disabled(working || service.isBusy)
                }
            }
            .sheet(isPresented: $showsSetupGuide) {
                SpoolmanConnectGuideView(
                    problem: service.setupProblem, prusaConnectAddress: service.printer.address,
                    checkAgain: { await service.ensureAssignReady(spools: store.spools) })
            }
            .navigationDestination(item: $picking) { target in
                SpoolSelectionView { spool in
                    picking = nil
                    // After the picker has popped: a popup raised mid-pop is not shown.
                    Task {
                        try? await Task.sleep(for: .milliseconds(350))
                        pending = PendingPrusaAssign(spool: spool, target: target)
                    }
                }
            }
            .prusaAssignConfirmation($pending, service: service) { _, outcome in
                if outcome == .confirmed { notice = nil; problem = nil }
            }
            .confirmationDialog(
                clearing.map { target in
                    targets.count == 1
                        ? Text("Clear this toolhead?")
                        : Text("Clear \(target.name)?", comment: "Confirmation title before clearing one MMU slot's spool assignment on a Prusa printer. The placeholder is the slot, such as Head 1 · Slot 3.")
                } ?? Text(verbatim: ""),
                isPresented: Binding(get: { clearing != nil }, set: { if !$0 { clearing = nil } }),
                titleVisibility: .visible, presenting: clearing
            ) { target in
                Button("Clear", role: .destructive) {
                    run { await service.clear(target.toolID) }
                }
            } message: { _ in
                Text("Spoolman Connect forgets which spool is here. Usage is no longer booked to it.",
                     comment: "Confirmation message before clearing a Prusa head's spool assignment in the Spoolman Connect extension.")
            }
            .confirmationDialog(loadTitle, isPresented: $confirmsLoad, titleVisibility: .visible) {
                Button("Load") { feed { await service.load(material: loadMaterial) } }
            } message: {
                Text("The printer loads filament into its active head.", comment: "Confirmation message before Load on a Prusa printer: Prusa Connect's Load acts on the head the printer has active.")
            }
            .confirmationDialog(
                Text("Unload \(head?.name ?? "")?", comment: "Confirmation title before Unload on a Prusa printer. The placeholder is the head, such as Head 1."),
                isPresented: $confirmsUnload, titleVisibility: .visible
            ) {
                Button("Unload") { feed { await service.unload() } }
            }
        }
        .presentationDetents([.medium, .large])
        // An Assign from the popup runs in the service: its failure alert lives in this sheet.
        .interactiveDismissDisabled(working || service.isBusy)
    }

    // MARK: - Sections

    private func printerSection(_ head: PrusaHead) -> some View {
        Section("On the Printer") {
            if let material = head.material {
                LabeledContent(String(localized: "Material", comment: "Prusa head sheet: the material the printer reports for the head."), value: material)
            } else {
                Text("Nothing set").foregroundStyle(.secondary)
            }
            if let diameter = head.nozzleDiameter {
                LabeledContent(String(localized: "Nozzle", comment: "Prusa head sheet: the head's nozzle diameter."), value: "\(diameter.formatted()) mm")
            }
            if let temperature = head.nozzleTemp {
                LabeledContent(String(localized: "Temperature", comment: "Prusa head sheet: the nozzle temperature now."),
                               value: head.nozzleTarget.map { $0 > 0 ? "\(temperature) / \($0) °C" : "\(temperature) °C" } ?? "\(temperature) °C")
            }
            if head.isActive {
                LabeledContent(String(localized: "Status", comment: "Prusa head sheet: the head's state row."),
                               value: ToolheadDisplay.Activity.active.label)
            }
        }
    }

    private func spoolSection(_ target: PrusaTarget) -> some View {
        let id = service.assignedSpoolID(target.toolID)
        let spool = id.flatMap { id in store.spools.first { $0.id == id } }
        let material = PrusaHeads.material(at: target.toolID, in: service.heads)
        let notes = PrusaHeadNotes.notes(assigned: spool, assignedID: id, printerMaterial: material)
        return Section {
            if let spool {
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
            } else if let id {
                Text("Spool #\(id)", comment: "Prusa head sheet: the assigned spool, named by its Spoolman id because the Library doesn't list it. %lld is the id.")
            } else {
                Text("No spool assigned", comment: "Prusa head sheet: Spoolman Connect has no spool at this head or slot.").foregroundStyle(.secondary)
            }
            ForEach(notes, id: \.self) { note in
                Label(note, systemImage: "info.circle").foregroundStyle(.secondary)
            }
            if targets.count > 1 {
                Button {
                    picking = target
                } label: {
                    Text("Assign Spool…", comment: "Prusa head sheet, MMU slot row: pick a Library spool for this slot.")
                }
                .disabled(!canAssign)
            }
        } header: {
            Text(target.slot == nil
                 ? String(localized: "In Spoolman Connect", comment: "Prusa head sheet: section header for the spool the Spoolman Connect extension has at the head.")
                 : target.name)
        }
    }

    private func tiles(_ head: PrusaHead) -> [ToolheadTile] {
        var row: [ToolheadTile] = []
        if let assigned = targets.first(where: { service.assignedSpoolID($0.toolID) != nil }) {
            row.append(ToolheadTile(
                title: String(localized: "Clear", comment: "Toolhead sheet action tile: make the printer forget the toolhead's filament."),
                systemImage: "trash", destructive: true, isEnabled: canAssign
            ) { clearing = targets.count == 1 ? targets.first : assigned })
        }
        row.append(ToolheadTile(title: String(localized: "Load", comment: "Bambu printer bottom bar icon button: pick a slot to load."),
                                systemImage: "arrow.down.to.line", isEnabled: canFeed) { confirmsLoad = true })
        row.append(ToolheadTile(title: String(localized: "Unload", comment: "Bambu printer bottom bar icon button: unload the loaded filament."),
                                systemImage: "arrow.up.to.line", isEnabled: canFeed) { confirmsUnload = true })
        return row
    }

    // MARK: - Reasons and actions

    private var assignReason: String? {
        if case .unavailable(let reason) = service.availability { return reason }
        if service.isPrinting { return PrusaAssignAvailability.printingReason }
        return nil
    }

    private var feedReason: String? {
        guard isOnline else { return PrusaCommandOutcome.printerOffline.message }
        if service.isPrinting { return String(localized: "Toolheads can't be changed during a print.", comment: "Toolhead sheet, footer under the action grid while a print runs.") }
        if !isActiveHead {
            return String(localized: "Pick this head on the printer first: Load and Unload act on the active head.",
                          comment: "Prusa head sheet, footer: Load and Unload are off on a head the printer doesn't have active.")
        }
        return nil
    }

    private var loadMaterial: String? {
        let target = targets.first { service.assignedSpoolID($0.toolID) != nil } ?? targets.first
        let spool = target.flatMap { service.assignedSpoolID($0.toolID) }.flatMap { id in store.spools.first { $0.id == id } }
        return PrusaLoadText.material(assigned: spool, printer: head?.material)
    }

    private var loadTitle: Text {
        if let material = loadMaterial {
            Text("Load \(material) into \(head?.name ?? "")?", comment: "Confirmation title before Load on a Prusa printer. First placeholder is the material sent, such as PLA; second the head, such as Head 1.")
        } else {
            Text("Load into \(head?.name ?? "")?", comment: "Confirmation title before Load on a Prusa printer when no material is known. The placeholder is the head, such as Head 1.")
        }
    }

    private func run(_ action: @escaping () async -> PrusaAssignOutcome) {
        working = true
        problem = nil
        notice = nil
        Task {
            let outcome = await action()
            working = false
            if let message = outcome.message { problem = message }
        }
    }

    private func feed(_ action: @escaping () async -> PrusaCommandOutcome) {
        working = true
        problem = nil
        notice = nil
        Task {
            let outcome = await action()
            working = false
            if let message = outcome.message {
                problem = message
            } else {
                notice = PrusaFeedText.sent
            }
        }
    }
}

nonisolated enum PrusaFeedText {
    static var sent: String {
        String(localized: "Sent to the printer. Follow it on the printer's screen.",
               comment: "Prusa printer: Load or Unload was taken by Prusa Connect; the printer reports no result back, so its screen shows how it goes.")
    }
}
