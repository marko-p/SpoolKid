//
//  PrinterSettingsView.swift
//  SpoolKid
//
//  Purpose: One printer's name and address: adds a new printer, or edits a
//  saved one (ACE options, sign-out, removal).
//

//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

import SwiftUI
import os.log

struct PrinterSettingsView: View {
    enum Mode: Hashable {
        case add
        case edit(UUID)
    }

    let mode: Mode
    @EnvironmentObject private var registry: PrinterRegistry
    @Environment(\.dismiss) private var dismiss
    @State private var nameDraft = ""
    @State private var addressDraft = ""
    @State private var problem: String?
    @State private var confirmsRemoval = false
    /// What Add Printer adds: a U1, another Klipper printer, a Bambu printer through BamBuddy, or a Prusa printer through Prusa Connect Local.
    @State private var addKind: PrinterModel = .snapmakerU1
    private static let logger = Logger(subsystem: "com.markopraprotnik.SpoolKid", category: "PrinterSettings")

    init(mode: Mode) {
        self.mode = mode
    }

    private var editedID: UUID? {
        if case .edit(let id) = mode { return id }
        return nil
    }

    /// The printer being edited; nil when adding, or when it was removed.
    private var edited: SavedPrinter? {
        editedID.flatMap { id in registry.printers.first { $0.id == id } }
    }

    /// The live service belongs to the selected printer only.
    private var isShowingSelected: Bool { editedID != nil && editedID == registry.selected?.id }

    /// Whether the form shows the BamBuddy fields: a Bambu printer being edited, or the add choice.
    private var isBambu: Bool { editedID == nil ? addKind == .bambuLab : edited?.bambuddy != nil }

    /// Whether the form shows the Prusa Connect fields.
    private var isPrusa: Bool { editedID == nil ? addKind == .prusa : edited?.prusaConnect != nil }

    var body: some View {
        Form {
            if mode == .add {
                Section {
                    Picker(selection: $addKind) {
                        Text(verbatim: "Snapmaker U1").tag(PrinterModel.snapmakerU1)
                        Text(verbatim: "Klipper").tag(PrinterModel.klipper)
                        Text(verbatim: "Bambu Lab").tag(PrinterModel.bambuLab)
                        Text(verbatim: "Prusa").tag(PrinterModel.prusa)
                    } label: {
                        Text("Printer", comment: "Add Printer: label of the picker that chooses between a Snapmaker U1, another Klipper printer, a Bambu Lab printer through BamBuddy and a Prusa printer.")
                    }
                    .pickerStyle(.menu)
                }
            }

            if isBambu {
                BamBuddyPrinterForm(editedID: editedID)
                if let problem {
                    Text(problem).font(.body).foregroundStyle(.red)
                }
            } else if isPrusa {
                PrusaConnectPrinterForm(editedID: editedID)
                if let problem {
                    Text(problem).font(.body).foregroundStyle(.red)
                }
            } else {
                moonrakerForm
            }

            if edited != nil {
                Section {
                    Button("Remove Printer", role: .destructive) { confirmsRemoval = true }
                } footer: {
                    Text("Removing the last printer hides the Printer tab.", comment: "Printer settings, footer under Remove Printer: removing the only saved printer hides the Printer tab.")
                }
            }
        }
        .navigationTitle(mode == .add
            ? String(localized: "Add Printer", comment: "Navigation title of the screen that adds a printer.")
            : String(localized: "Printer", comment: "Navigation title of the screen that edits a saved printer."))
        .confirmationDialog(
            String(localized: "Remove this printer?", comment: "Confirmation title before removing a saved printer."),
            isPresented: $confirmsRemoval, titleVisibility: .visible
        ) {
            Button("Remove Printer", role: .destructive) { remove() }
        }
        .onAppear {
            guard nameDraft.isEmpty, addressDraft.isEmpty, let edited else { return }
            nameDraft = edited.name
            addressDraft = edited.address
        }
        .onDisappear { if !isBambu && !isPrusa { keepRename() } }
        // The other form's message is not this one's.
        .onChange(of: addKind) { problem = nil }
    }

    @ViewBuilder
    private var moonrakerForm: some View {
        let printer = registry.service
        Group {
            Section {
                TextField("Name (optional)", text: $nameDraft)
                    .onSubmit { if let result = saveName() { problem = result.message } }
                ServerAddressField(placeholder: "http://192.168.1.50", text: $addressDraft)
                Button("Connect") { connect() }
                    .disabled(!ServerAddress.isUsable(addressDraft))
            } footer: {
                if (edited?.model ?? addKind) == .klipper {
                    Text("Enter the address of your printer's Mainsail, Fluidd or Moonraker. SpoolKid shows which spool is in each print head, or in each slot of a Happy Hare or AFC unit, and can assign one.", comment: "Printer settings, footer under the address of a Klipper printer. Mainsail, Fluidd, Moonraker, Happy Hare, AFC and SpoolKid are product names; keep them.")
                } else {
                    Text("SpoolKid shows what is in each toolhead and can put a Library spool into one. It works over your local network, with no pairing.")
                }
            }

            if let problem {
                Text(problem).font(.body).foregroundStyle(.red)
            }

            if isShowingSelected {
                if printer.model != .klipper, let row = printer.tagPlugin.settingsRow(connection: printer.connection) {
                    Section { Text(row) }
                }
                aceSection(units: printer.ace.units.count)
                if printer.isSignedIn {
                    Button("Sign Out", role: .destructive) { Task { await printer.signOut() } }
                }
                if case .offline(let reason) = printer.connection {
                    Text(reason).font(.body).foregroundStyle(.red)
                }
            }
        }
    }

    /// A changed name is saved when the form closes, even without Connect. The
    /// address is kept as it is, so nothing reconnects. A refusal is logged: the
    /// form is gone by then.
    private func keepRename() {
        guard let result = saveName() else { return }
        if case .added = result { return }
        Self.logger.error("Could not keep a printer's renamed name: \(String(describing: result), privacy: .public)")
    }

    /// Saves a changed name with the address as it is. Nil when the name did not change.
    private func saveName() -> PrinterRegistry.AddResult? {
        guard let edited else { return nil }
        let name = nameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard name != edited.name else { return nil }
        return registry.update(edited.id, name: name, address: edited.address)
    }

    @ViewBuilder
    private func aceSection(units: Int) -> some View {
        if units > 0, let edited {
            Section {
                Picker(selection: Binding(
                    get: { edited.aceFirstSide },
                    set: { setAce(firstSide: $0, fillOrder: edited.aceFillOrder) }
                )) {
                    Text("On the Left", comment: "Printer Settings, ACE 2 Pro section, First Unit picker option: the first unit sits left of the printer.")
                        .tag(AceSide.left)
                    Text("On the Right", comment: "Printer Settings, ACE 2 Pro section, First Unit picker option: the first unit sits right of the printer.")
                        .tag(AceSide.right)
                } label: {
                    Text("First Unit", comment: "Printer Settings, ACE 2 Pro section: picker for which side of the info card the first ACE unit is shown on (wide screens).")
                }
                if units >= 2 {
                    Picker(selection: Binding(
                        get: { edited.aceFillOrder },
                        set: { setAce(firstSide: edited.aceFirstSide, fillOrder: $0) }
                    )) {
                        Text("Across First", comment: "Printer Settings, ACE 2 Pro section, Fill Order option: unit 2 sits on the other side, units 3 and 4 below units 1 and 2.")
                            .tag(AceFillOrder.acrossFirst)
                        Text("Down First", comment: "Printer Settings, ACE 2 Pro section, Fill Order option: unit 2 sits below unit 1 on the same side, units 3 and 4 on the other side.")
                            .tag(AceFillOrder.downFirst)
                    } label: {
                        Text("Fill Order", comment: "Printer Settings, ACE 2 Pro section: picker for how units 2 to 4 are placed beside the printer (wide screens).")
                    }
                }
            } header: {
                Text(verbatim: "ACE 2 Pro")
            } footer: {
                Text("These apply on wide screens, where the units sit beside the printer.", comment: "Printer Settings, ACE 2 Pro section footer: the two choices above only matter on an iPad or an open iPhone Duo.")
            }
        }
    }

    private func setAce(firstSide: AceSide, fillOrder: AceFillOrder) {
        guard let id = editedID else { return }
        problem = registry.setAce(id, firstSide: firstSide, fillOrder: fillOrder) ? nil : PrinterRegistry.AddResult.notSavedMessage
    }

    private func connect() {
        problem = nil
        let result: PrinterRegistry.AddResult
        switch mode {
        case .add: result = registry.add(name: nameDraft, address: addressDraft, model: addKind)
        case .edit(let id): result = registry.update(id, name: nameDraft, address: addressDraft)
        }
        switch result {
        case .added(let id):
            // An added printer is selected, and the Printer tab connects a new service; an edit retries here.
            if case .edit = mode, id == registry.selected?.id { Task { await registry.service.connect() } }
            if mode == .add { dismiss() }
        case .notFound:
            dismiss()
        default:
            problem = result.message
        }
    }

    private func remove() {
        guard let id = editedID else { return }
        if registry.remove(id) {
            dismiss()
        } else {
            problem = String(localized: "The printer could not be removed.", comment: "Printer settings: shown when removing a saved printer failed; the printer stays listed.")
        }
    }
}
