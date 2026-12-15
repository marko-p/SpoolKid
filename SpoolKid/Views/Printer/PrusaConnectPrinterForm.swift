//
//  PrusaConnectPrinterForm.swift
//  SpoolKid
//
//  Purpose: Add Printer and Edit Printer for a Prusa printer reached through
//  Prusa Connect Local. Connect checks the server, then signs in by app
//  pairing (the person approves SpoolKid in Prusa Connect's web app) or a
//  pasted operator key, then lists the printers to pick from.
//

//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

import SwiftUI

struct PrusaConnectPrinterForm: View {
    /// The Prusa printer being edited; nil when adding.
    let editedID: UUID?
    @EnvironmentObject private var registry: PrinterRegistry
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    private enum Step: Equatable {
        case address
        /// The server answered and wants a credential.
        case signIn
        case pairing(PCLPairing)
        case pick
    }

    @State private var nameDraft = ""
    @State private var addressDraft = ""
    @State private var keyDraft = ""
    @State private var step: Step = .address
    @State private var server: PrusaConnectConnect.Server?
    @State private var token = ""
    /// The address `token` was obtained for: another address never gets it.
    @State private var tokenAddress = ""
    @State private var found: [PCLDevice] = []
    @State private var pickedID: String?
    @State private var isWorking = false
    @State private var problem: String?
    @State private var pairingTask: Task<Void, Never>?
    /// Spoolman Connect on the connected Prusa Connect: nil when it is ready or wasn't read.
    @State private var connectSetup: SpoolmanConnectSetup?
    @State private var showsSetupGuide = false

    private var edited: SavedPrinter? { editedID.flatMap { id in registry.printers.first { $0.id == id } } }
    private var isAdding: Bool { editedID == nil }
    private var picked: PCLDevice? { found.first { $0.id == pickedID } }
    private var isPairing: Bool { if case .pairing = step { true } else { false } }
    private var typedKey: String { keyDraft.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        content
            .onChange(of: addressDraft) { reset() }
            .onChange(of: pickedID) { nameDraft = picked?.name ?? "" }
            .onAppear {
                if let edited, nameDraft.isEmpty, addressDraft.isEmpty {
                    nameDraft = edited.name
                    addressDraft = edited.address
                }
                // A second printer on the same Prusa Connect needs no new pairing.
                if isAdding, addressDraft.isEmpty, let last = registry.lastPrusaCredentials() {
                    addressDraft = last.address
                    token = last.token
                    tokenAddress = last.address
                }
            }
            .onDisappear { pairingTask?.cancel() }
    }

    @ViewBuilder
    private var content: some View {
        Section {
            if !isAdding || step != .pick {
                TextField("Name (optional)", text: $nameDraft)
            }
            ServerAddressField(placeholder: "http://192.168.1.50:8080", text: $addressDraft)
                .disabled(isWorking || isPairing)
            if isAdding && step == .address {
                Button {
                    Task { await connect() }
                } label: {
                    if isWorking {
                        HStack { ProgressView(); Text("Connecting…", comment: "Add Printer, BamBuddy form: the Connect button while the check runs.") }
                    } else {
                        Text("Connect", comment: "Add Printer, Prusa form: button that checks the Prusa Connect address.")
                    }
                }
                .disabled(isWorking || !ServerAddress.isUsable(addressDraft))
                problemText
            }
        } footer: {
            Text("SpoolKid reaches Prusa printers through Prusa Connect Local. Spool assignments live in its Spoolman Connect extension.",
                 comment: "Add Printer, Prusa form footer. Prusa Connect Local and Spoolman Connect are product names; keep them.")
        }

        if step == .signIn || (!isAdding && step == .address) {
            signInSection
        }

        if case .pairing(let pairing) = step {
            pairingSection(pairing)
        }

        if isAdding && step == .pick {
            Section {
                if found.count > 1 {
                    Picker(selection: $pickedID) {
                        Text("Choose…", comment: "Add Printer, BamBuddy form: placeholder of the printer picker before one is chosen.").tag(String?.none)
                        ForEach(found) { Text($0.name).tag(Optional($0.id)) }
                    } label: {
                        Text("Printer", comment: "Add Printer, Prusa form: picker of the printers Prusa Connect lists.")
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
                if let connectSetup {
                    Label {
                        Text(connectSetup.reason)
                    } icon: {
                        Image(systemName: "puzzlepiece.extension").foregroundStyle(.orange)
                    }
                    Button {
                        showsSetupGuide = true
                    } label: {
                        Text("How to Set Up", comment: "Button that opens the Spoolman Connect setup guide.")
                    }
                }
            } footer: {
                if connectSetup != nil {
                    Text("You can save now: Load, Unload and the camera work without Spoolman Connect.",
                         comment: "Add Printer, Prusa form: footer when Spoolman Connect isn't set up on Prusa Connect. Spoolman Connect is a product name.")
                }
            }
            .sheet(isPresented: $showsSetupGuide) {
                SpoolmanConnectGuideView(problem: connectSetup, prusaConnectAddress: addressDraft) {
                    await readConnectSetup()
                }
            }
        }

        if !isAdding {
            Section {
                Button {
                    Task { await saveEdit() }
                } label: {
                    if isWorking {
                        HStack { ProgressView(); Text("Checking…", comment: "Edit Printer, BamBuddy form: the Save button while a typed API key is checked.") }
                    } else {
                        Text("Save", comment: "Edit Printer, BamBuddy form: button that saves the changes.")
                    }
                }
                .disabled(isWorking || !ServerAddress.isUsable(addressDraft))
                if step == .address { problemText }
            }
        }
    }

    // MARK: - Sign-in

    private var signInSection: some View {
        Section {
            Button {
                Task { await startPairing() }
            } label: {
                Label {
                    Text(isAdding
                         ? String(localized: "Pair with Prusa Connect", comment: "Add Printer, Prusa form: button that asks Prusa Connect Local for a pairing code to approve in its web app.")
                         : String(localized: "Pair Again", comment: "Edit Printer, Prusa form: button that pairs SpoolKid with Prusa Connect Local again, replacing the stored sign-in."))
                } icon: {
                    Image(systemName: "link")
                }
            }
            .disabled(isWorking || !ServerAddress.isUsable(addressDraft))
            SecureField(text: $keyDraft) {
                Text("Or paste an operator key", comment: "Add Printer, Prusa form: placeholder of the field for an API key made in Prusa Connect Local, the fallback to pairing.")
            }
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            if !typedKey.isEmpty {
                Button {
                    Task { await useKey() }
                } label: {
                    Text("Use Key", comment: "Add Printer, Prusa form: button that checks the pasted Prusa Connect key.")
                }
                .disabled(isWorking)
            }
            if step == .signIn { problemText }
        } header: {
            Text("Sign In", comment: "Add Printer, Prusa form: section header for pairing with Prusa Connect Local.")
        } footer: {
            Text("Pairing asks for operate access. You approve it in Prusa Connect's web app; the sign-in lasts 90 days.",
                 comment: "Add Printer, Prusa form, footer under Pair with Prusa Connect.")
        }
    }

    private func pairingSection(_ pairing: PCLPairing) -> some View {
        Section {
            VStack(spacing: 8) {
                Text("Approve SpoolKid in Prusa Connect with this code:", comment: "Add Printer, Prusa form: above the pairing code the person checks in Prusa Connect's web app.")
                    .font(.subheadline)
                    .multilineTextAlignment(.center)
                Text(verbatim: pairing.userCode)
                    .font(.system(.largeTitle, design: .monospaced).weight(.semibold))
                    .textSelection(.enabled)
                    .accessibilityLabel(Text(verbatim: pairing.userCode.map(String.init).joined(separator: " ")))
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
            Button {
                if let url = URL(string: pairing.verificationURIComplete ?? pairing.verificationURI) { openURL(url) }
            } label: {
                Label {
                    Text("Open Prusa Connect", comment: "Add Printer, Prusa form: button that opens Prusa Connect's pairing page in the browser.")
                } icon: {
                    Image(systemName: "safari")
                }
            }
            HStack {
                ProgressView()
                Text("Waiting for approval…", comment: "Add Printer, Prusa form: SpoolKid polls Prusa Connect until the pairing is approved.")
                    .foregroundStyle(.secondary)
            }
            Button(role: .cancel) {
                pairingTask?.cancel()
                step = isAdding ? .signIn : .address
            } label: {
                Text("Cancel")
            }
        }
    }

    @ViewBuilder
    private var problemText: some View {
        if let problem {
            Text(problem).font(.body).foregroundStyle(.red)
        }
    }

    // MARK: - Steps

    /// A changed address is not what Connect checked: Connect is the action again.
    private func reset() {
        pairingTask?.cancel()
        if !isAdding { step = .address }
        guard isAdding, step != .address else { return }
        step = .address
        found = []
        pickedID = nil
        server = nil
        problem = nil
        connectSetup = nil
    }

    private func connect() async {
        problem = nil
        isWorking = true
        defer { isWorking = false }
        let address = addressDraft
        let checked = await PrusaConnectConnect.server(registry.prusaClient(address: address, token: ""))
        guard address == addressDraft else { return }
        switch checked {
        case .failure(let failure):
            problem = failure.message
        case .success(let found):
            server = found
            if !sameAddress(tokenAddress, address) { token = "" }
            if found.isOpen {
                token = ""
                await listPrinters()
            } else if !token.isEmpty {
                // The last Prusa printer's sign-in, when it was for this server.
                await listPrinters(fallBackToSignIn: true)
            } else {
                step = .signIn
            }
        }
    }

    private func listPrinters(fallBackToSignIn: Bool = false) async {
        switch await PrusaConnectConnect.printers(registry.prusaClient(address: addressDraft, token: token)) {
        case .success(let devices):
            found = devices
            pickedID = devices.count == 1 ? devices.first?.id : nil
            nameDraft = picked?.name ?? nameDraft
            step = .pick
            await readConnectSetup()
        case .failure(.signInNeeded) where fallBackToSignIn:
            token = ""
            step = .signIn
        case .failure(let failure):
            problem = failure.message
            if failure == .signInNeeded { step = .signIn }
        }
    }

    /// Only the extension: the printer isn't saved yet, so its rows and spools aren't checked here.
    private func readConnectSetup() async {
        let sinks = try? await registry.prusaClient(address: addressDraft, token: token).sinks()
        connectSetup = sinks.flatMap(SpoolmanConnectSetup.problem(sinks:))
    }

    private func startPairing() async {
        problem = nil
        isWorking = true
        defer { isWorking = false }
        let client = registry.prusaClient(address: addressDraft, token: "")
        let pairing: PCLPairing
        do { pairing = try await client.startPairing() } catch {
            problem = ((error as? PrusaConnectError) ?? .unreachable).message
            return
        }
        step = .pairing(pairing)
        if let url = URL(string: pairing.verificationURIComplete ?? pairing.verificationURI) { openURL(url) }
        pairingTask?.cancel()
        pairingTask = Task {
            guard let result = await PrusaConnectConnect.waitForToken(client, pairing: pairing) else { return }
            guard case .pairing(pairing) = step else { return }
            switch result {
            case .success(let newToken):
                await signedIn(with: newToken)
            case .failure(let failure):
                problem = failure.message
                step = isAdding ? .signIn : .address
            }
        }
    }

    private func useKey() async {
        problem = nil
        isWorking = true
        defer { isWorking = false }
        await signedIn(with: typedKey)
    }

    /// A new token: adding lists the printers with it; editing stores it for this printer.
    private func signedIn(with newToken: String) async {
        if isAdding {
            token = newToken
            tokenAddress = addressDraft
            if server == nil { server = try? await PrusaConnectConnect.server(registry.prusaClient(address: addressDraft, token: "")).get() }
            await listPrinters()
            if step == .pick { keyDraft = "" } else { step = .signIn }
            return
        }
        guard let edited else { return }
        switch await PrusaConnectConnect.printers(registry.prusaClient(address: addressDraft, token: newToken)) {
        case .failure(let failure):
            problem = failure.message
            step = .address
        case .success:
            keyDraft = ""
            step = .address
            if !sameAddress(edited.address, addressDraft) {
                await saveEdit(token: newToken)
            } else if !registry.setPrusaToken(edited.id, token: newToken) {
                problem = PrinterRegistry.AddResult.notSavedMessage
            }
        }
    }

    private func save() {
        guard let picked else { return }
        problem = nil
        let result = registry.addPrusa(name: nameDraft, address: addressDraft, token: token, device: picked, instanceID: server?.instanceID)
        if case .added = result { dismiss() } else { problem = result.message }
    }

    /// A changed address is checked with the stored (or the new) sign-in, and the printer is found again by serial.
    private func saveEdit(token newToken: String? = nil) async {
        guard let edited, let link = edited.prusaConnect else { return }
        problem = nil
        var relink: PrusaConnectLink?
        if !sameAddress(edited.address, addressDraft) || newToken != nil {
            isWorking = true
            defer { isWorking = false }
            let address = addressDraft
            let client = newToken.map { registry.prusaClient(address: address, token: $0) }
                ?? registry.prusaClient(printerID: edited.id, address: address)
            guard let client else { return }
            let checked = await PrusaConnectConnect.server(client)
            guard address == addressDraft else { return }
            guard case .success(let server) = checked else {
                if case .failure(let failure) = checked { problem = failure.message }
                return
            }
            switch await PrusaConnectConnect.printers(client) {
            case .failure(let failure):
                problem = failure.message
                return
            case .success(let devices):
                let match: (PCLDevice) -> Bool = link.serial.isEmpty ? { $0.id == link.deviceID } : { $0.serial == link.serial }
                guard let device = devices.first(where: match) else {
                    problem = PrusaConnectError.notFound.message
                    return
                }
                relink = PrusaConnectLink(deviceID: device.id, serial: link.serial, modelName: device.model ?? link.modelName, instanceID: server.instanceID)
            }
        }
        let result = registry.update(edited.id, name: nameDraft, address: addressDraft, prusaRelink: relink)
        guard case .added = result else {
            problem = result.message
            return
        }
        if let newToken, !registry.setPrusaToken(edited.id, token: newToken) {
            problem = PrinterRegistry.AddResult.notSavedMessage
            return
        }
        dismiss()
    }

    private func sameAddress(_ a: String, _ b: String) -> Bool {
        ServerAddress.identity(of: a) == ServerAddress.identity(of: b)
    }
}
