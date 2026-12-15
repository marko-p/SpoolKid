//
//  BamBuddyPrinterForm.swift
//  SpoolKid
//
//  Purpose: The form sections for a Bambu printer reached through BamBuddy, inside
//  Printer Settings. Adding: address and API key, Connect, pick the printer, Save.
//  Editing: name, address and a new key; a typed key is checked before it is kept.
//

//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

import SwiftUI

struct BamBuddyPrinterForm: View {
    /// The Bambu printer being edited; nil when adding.
    let editedID: UUID?
    @EnvironmentObject private var registry: PrinterRegistry
    @Environment(\.dismiss) private var dismiss
    @State private var nameDraft = ""
    @State private var addressDraft = ""
    @State private var keyDraft = ""
    @State private var found: [BamBuddyPrinterSummary] = []
    @State private var pickedID: Int?
    @State private var isConnecting = false
    @State private var problem: String?

    private var edited: SavedPrinter? {
        editedID.flatMap { id in registry.printers.first { $0.id == id } }
    }

    private var picked: BamBuddyPrinterSummary? { found.first { $0.id == pickedID } }
    private var isAdding: Bool { editedID == nil }
    private var typedKey: String { keyDraft.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var keyPrompt: Text {
        isAdding
            ? Text("API Key")
            : Text("Leave empty to keep the current key", comment: "Edit Printer, BamBuddy form: placeholder of the API key field; an empty key keeps the one already saved.")
    }

    var body: some View {
        content
            .onChange(of: addressDraft) { resetFound() }
            .onChange(of: keyDraft) { resetFound() }
            .onChange(of: pickedID) { nameDraft = picked?.name ?? "" }
            .onAppear {
                if let edited, nameDraft.isEmpty, addressDraft.isEmpty {
                    nameDraft = edited.name
                    addressDraft = edited.address
                }
                // A second BamBuddy printer needs no retyping: the last Bambu printer's address and key.
                if isAdding, addressDraft.isEmpty, keyDraft.isEmpty, let last = registry.lastBambuddyCredentials() {
                    addressDraft = last.address
                    keyDraft = last.apiKey
                }
            }
    }

    @ViewBuilder
    private var content: some View {
        Section {
            if !isAdding || found.isEmpty {
                TextField("Name (optional)", text: $nameDraft)
            }
            ServerAddressField(placeholder: "http://192.168.1.50:8000", text: $addressDraft)
            SecureField("API Key", text: $keyDraft, prompt: keyPrompt)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            if isAdding && found.isEmpty {
                Button {
                    Task { await connect() }
                } label: {
                    if isConnecting {
                        HStack { ProgressView(); Text("Connecting…", comment: "Add Printer, BamBuddy form: the Connect button while the check runs.") }
                    } else {
                        Text("Connect", comment: "Add Printer, BamBuddy form: button that checks the address and API key.")
                    }
                }
                .disabled(isConnecting || !ServerAddress.isUsable(addressDraft) || typedKey.isEmpty)
                // Right under the button: below the footer it hides behind the keyboard.
                if found.isEmpty { problemText }
            }
        } footer: {
            Text("Create a key in BamBuddy → Settings → API Keys with status, inventory and printer control access.",
                 comment: "Add Printer, BamBuddy form footer: how to make the API key SpoolKid needs.")
        }

        if isAdding && !found.isEmpty {
            Section {
                if found.count > 1 {
                    Picker(selection: $pickedID) {
                        Text("Choose…", comment: "Add Printer, BamBuddy form: placeholder of the printer picker before one is chosen.").tag(Int?.none)
                        ForEach(found) { Text($0.name).tag(Optional($0.id)) }
                    } label: {
                        Text("Printer", comment: "Add Printer, BamBuddy form: picker of the printers BamBuddy lists.")
                    }
                }
                TextField(picked?.name ?? "", text: $nameDraft)
                Button {
                    save()
                } label: {
                    Text("Save", comment: "Add Printer, BamBuddy form: button that saves the picked Bambu printer.")
                }
                .disabled(picked == nil)
                problemText
            }
        }

        if !isAdding {
            Section {
                Button {
                    Task { await saveEdit() }
                } label: {
                    if isConnecting {
                        HStack { ProgressView(); Text("Checking…", comment: "Edit Printer, BamBuddy form: the Save button while a typed API key is checked.") }
                    } else {
                        Text("Save", comment: "Edit Printer, BamBuddy form: button that saves the changes.")
                    }
                }
                .disabled(isConnecting || !ServerAddress.isUsable(addressDraft))
                problemText
            }
        }
    }

    @ViewBuilder
    private var problemText: some View {
        if let problem {
            Text(problem).font(.body).foregroundStyle(.red)
        }
    }

    /// A changed address or key is not what Connect checked: Connect is the action again.
    private func resetFound() {
        guard !found.isEmpty else { return }
        found = []
        pickedID = nil
    }

    private func connect() async {
        problem = nil
        isConnecting = true
        defer { isConnecting = false }
        // The fields stay editable while Connect runs: a reply for an older address or key is not for these.
        let (address, key) = (addressDraft, keyDraft)
        let result = await registry.connectBambuddy(address: address, apiKey: key)
        guard address == addressDraft, key == keyDraft else { return }
        switch result {
        case .success(let printers):
            found = printers
            pickedID = printers.count == 1 ? printers.first?.id : nil
        case .failure(let failure):
            problem = failure.message
        }
    }

    private func save() {
        guard let picked else { return }
        problem = nil
        let result = registry.addBambuddy(name: nameDraft, address: addressDraft, apiKey: typedKey, printer: picked)
        if case .added = result { dismiss() } else { problem = result.message }
    }

    /// A typed key is checked first. The address is saved, then the key, and any failed step is shown.
    private func saveEdit() async {
        guard let edited else { return }
        problem = nil
        let addressChanged = ServerAddress.identity(of: addressDraft) != ServerAddress.identity(of: edited.address)
        var relinked: BamBuddyPrinterSummary?
        if !typedKey.isEmpty || addressChanged {
            isConnecting = true
            defer { isConnecting = false }
            let (address, key) = (addressDraft, typedKey)
            let check = await registry.connectBambuddy(
                printerID: edited.id, address: address, apiKey: key.isEmpty ? nil : key)
            // Editing continued while the check ran: it checked something else, so nothing is saved.
            guard address == addressDraft, key == typedKey else { return }
            switch check {
            case .failure(let failure):
                problem = failure.message
                return
            case .success(let listed):
                // This server's own id for the printer, found by serial.
                relinked = listed.first { $0.serialNumber == edited.bambuddy?.serial }
            }
        }
        let result = registry.update(edited.id, name: nameDraft, address: addressDraft, relinkedTo: relinked)
        guard case .added = result else {
            problem = result.message
            return
        }
        if !typedKey.isEmpty, !registry.setBambuddyKey(edited.id, apiKey: typedKey) {
            problem = PrinterRegistry.AddResult.notSavedMessage
            return
        }
        dismiss()
    }
}
