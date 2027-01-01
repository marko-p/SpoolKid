//
//  PrinterRegistry.swift
//  SpoolKid
//
//  Purpose: The saved printers and which one is showing. Owns one PrinterService
//  for the selected printer: a switch disconnects the old service and builds a
//  fresh one, so nothing from the previous printer carries over. A rename or an
//  ACE change keeps the service; a new id or a new address builds one.
//

//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

import Combine
import Foundation
import os.log

@MainActor
final class PrinterRegistry: ObservableObject {
    private static let logger = Logger(subsystem: "com.markopraprotnik.SpoolKid", category: "PrinterRegistry")

    /// Why a printer was not saved, or that it was.
    nonisolated enum AddResult: Equatable {
        case added(UUID)
        case duplicateAddress
        case unusableAddress
        /// The selected printer is busy, so the change would abandon work in progress.
        case busy
        /// The list could not be stored; nothing changed.
        case notSaved
        /// No printer has this id.
        case notFound

        static let notSavedMessage = String(localized: "The printer could not be saved.", comment: "Printer settings: shown when the printer list could not be stored; nothing changed.")

        /// What a form says for this result; nil when there is nothing to say.
        var message: String? {
            switch self {
            case .added, .notFound:
                nil
            case .duplicateAddress:
                String(localized: "This printer is already saved.", comment: "Printer settings: shown when the address typed belongs to a printer already in the list.")
            case .unusableAddress:
                // The address field says why, under the field itself.
                nil
            case .busy:
                String(localized: "Finish the current printer operation first.", comment: "Printer settings: shown when a printer change is refused because a load, unload, dryer command or tag read or write is still running.")
            case .notSaved:
                Self.notSavedMessage
            }
        }
    }

    @Published private(set) var printers: [SavedPrinter]
    /// The service for the selected printer; a service with no printer when none is saved.
    @Published private(set) var service: PrinterService
    /// The BamBuddy service while a Bambu printer is selected, nil otherwise.
    /// Then `service` is a service with no printer.
    @Published private(set) var bambuddy: BamBuddyPrinterService?
    /// The Prusa Connect service while a Prusa printer is selected, nil otherwise.
    /// Then `service` is a service with no printer.
    @Published private(set) var prusaConnect: PrusaConnectPrinterService?

    private let defaults: UserDefaults
    private let keychain: PrinterKeychain
    private let makeService: @MainActor (SavedPrinter?) -> PrinterService
    private let makeBambuddy: @MainActor (SavedPrinter, String) -> BamBuddyPrinterService
    private let makeBambuddyClient: @MainActor (String, String) -> BamBuddyClient
    private let makePrusa: @MainActor (SavedPrinter, String) -> PrusaConnectPrinterService
    private let makePrusaClient: @MainActor (String, String) -> PrusaConnectClient
    private var selectedID: UUID?
    /// Forwards the few service values that screens read through the registry (`observeService`).
    private var serviceChanges: AnyCancellable?

    init(
        defaults: UserDefaults = .standard,
        keychain: PrinterKeychain = .live,
        makeService: @escaping @MainActor (SavedPrinter?) -> PrinterService = { PrinterService(printer: $0) },
        makeBambuddy: @escaping @MainActor (SavedPrinter, String) -> BamBuddyPrinterService = { printer, key in
            BamBuddyPrinterService(printer: printer, client: BamBuddyClient(address: printer.address, apiKey: key))
        },
        makeBambuddyClient: @escaping @MainActor (String, String) -> BamBuddyClient = { address, key in
            BamBuddyClient(address: address, apiKey: key)
        },
        makePrusa: @escaping @MainActor (SavedPrinter, String) -> PrusaConnectPrinterService = { printer, token in
            PrusaConnectPrinterService(printer: printer, client: PrusaConnectClient(address: printer.address, token: token))
        },
        makePrusaClient: @escaping @MainActor (String, String) -> PrusaConnectClient = { address, token in
            PrusaConnectClient(address: address, token: token)
        }
    ) {
        self.defaults = defaults
        self.keychain = keychain
        self.makeService = makeService
        self.makeBambuddyClient = makeBambuddyClient
        self.makeBambuddy = makeBambuddy
        self.makePrusa = makePrusa
        self.makePrusaClient = makePrusaClient
        _ = SavedPrinterStore.upgradeLegacy(defaults: defaults, keychain: keychain)
        let loaded = SavedPrinterStore.load(defaults)
        let stored = SavedPrinterStore.selectedID(defaults)
        let current = loaded.first { $0.id == stored } ?? loaded.first
        printers = loaded
        selectedID = current?.id
        service = makeService(current?.usesMoonraker == false ? nil : current)
        bambuddy = current?.bambuddy == nil ? nil : current.map { makeBambuddy($0, Self.storedKey(for: $0, keychain: keychain)) }
        prusaConnect = current?.prusaConnect == nil ? nil : current.map { makePrusa($0, Self.storedKey(for: $0, keychain: keychain, allowEmpty: true)) }
        SavedPrinterStore.setSelectedID(current?.id, in: defaults)
        observeService()
    }

    var selected: SavedPrinter? { printers.first { $0.id == selectedID } }

    var hasPrinters: Bool { !printers.isEmpty }

    /// Whether the selected printer is mid-operation: a U1 load, unload, dryer
    /// command or tag call, or a BamBuddy slot mount.
    private var isBusy: Bool { service.isBusy || bambuddy?.isBusy == true || prusaConnect?.isBusy == true }

    /// Saves a printer and selects it. Refused while the selected printer is busy.
    /// `model` is the user's choice; the printer corrects it when it connects (`correctModel`).
    func add(name: String, address: String, model: PrinterModel = .snapmakerU1) -> AddResult {
        if isBusy { return .busy }
        let address = address.trimmingCharacters(in: .whitespacesAndNewlines)
        if let refusal = refusal(for: address, serial: nil, excluding: nil) { return refusal }
        let printer = SavedPrinter(
            id: UUID(), name: resolvedName(name, model: model, excluding: nil), address: address,
            model: model, aceFirstSide: .left, aceFillOrder: .acrossFirst
        )
        printers.append(printer)
        guard persist() else {
            printers.removeLast()
            return .notSaved
        }
        select(printer.id)
        return .added(printer.id)
    }

    /// Checks a BamBuddy address and key for Add Printer: the printers it offers, or what to fix.
    func connectBambuddy(address: String, apiKey: String) async -> Result<[BamBuddyPrinterSummary], BamBuddyConnectFailure> {
        let address = address.trimmingCharacters(in: .whitespacesAndNewlines)
        let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        return await BamBuddyConnect.check(makeBambuddyClient(address, key))
    }

    /// Checks a saved Bambu printer against an address (and a new key, or its stored one when nil):
    /// the server must answer and still list the printer's serial. The stored key stays in here.
    func connectBambuddy(printerID: UUID, address: String, apiKey: String? = nil) async -> Result<[BamBuddyPrinterSummary], BamBuddyConnectFailure> {
        guard let printer = printers.first(where: { $0.id == printerID }), let link = printer.bambuddy else {
            return .failure(.printerGone)
        }
        let key = apiKey ?? Self.storedKey(for: printer, keychain: keychain)
        let result = await connectBambuddy(address: address, apiKey: key)
        guard case .success(let found) = result else { return result }
        return found.contains { $0.serialNumber == link.serial } ? result : .failure(.printerGone)
    }

    /// Saves a Bambu printer found on a BamBuddy server and selects it. The API key
    /// goes to the Keychain first: if it cannot be stored, nothing is added.
    func addBambuddy(name: String, address: String, apiKey: String, printer found: BamBuddyPrinterSummary) -> AddResult {
        if isBusy { return .busy }
        let address = address.trimmingCharacters(in: .whitespacesAndNewlines)
        if let refusal = refusal(for: address, serial: found.serialNumber, excluding: nil) { return refusal }
        let printer = SavedPrinter(
            id: UUID(), name: resolvedName(name, fallback: found.name.isEmpty ? Self.bambuFallbackName : found.name, excluding: nil),
            address: address,
            model: .bambuLab, aceFirstSide: .left, aceFillOrder: .acrossFirst,
            bambuddy: BambuddyLink(printerID: found.id, serial: found.serialNumber, modelName: found.model)
        )
        guard storeKey(apiKey, for: printer) else { return .notSaved }
        printers.append(printer)
        guard persist() else {
            printers.removeLast()
            _ = keychain.delete(KeychainStore.printerCredentialsAccount(for: printer.id))
            return .notSaved
        }
        select(printer.id)
        return .added(printer.id)
    }

    /// The address and API key of the last Bambu printer saved (list order is the order added),
    /// for Add Printer to pre-fill. Nil when no Bambu printer is saved or its key is missing.
    func lastBambuddyCredentials() -> (address: String, apiKey: String)? {
        guard let printer = printers.last(where: { $0.bambuddy != nil }) else { return nil }
        let key = Self.storedKey(for: printer, keychain: keychain)
        return key.isEmpty ? nil : (printer.address, key)
    }

    /// Replaces a Bambu printer's API key. False for a printer that is not a
    /// BamBuddy one, or when the key could not be stored. The selected printer's
    /// service is rebuilt with the new key.
    @discardableResult
    func setBambuddyKey(_ id: UUID, apiKey: String) -> Bool {
        guard let printer = printers.first(where: { $0.id == id }), printer.bambuddy != nil else { return false }
        guard storeKey(apiKey, for: printer) else { return false }
        if id == selectedID, !isBusy { rebuildService() }
        return true
    }

    /// A client for Add Printer's Prusa Connect checks; `token` may be empty (pairing, health, or an open server).
    func prusaClient(address: String, token: String) -> PrusaConnectClient {
        makePrusaClient(address.trimmingCharacters(in: .whitespacesAndNewlines), token.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    /// A saved Prusa printer's client with its stored token, for Edit Printer's checks; nil for another kind.
    func prusaClient(printerID: UUID, address: String) -> PrusaConnectClient? {
        guard let printer = printers.first(where: { $0.id == printerID }), printer.prusaConnect != nil else { return nil }
        return prusaClient(address: address, token: Self.storedKey(for: printer, keychain: keychain, allowEmpty: true))
    }

    /// Saves a Prusa printer found on a Prusa Connect Local server and selects it. The token
    /// goes to the Keychain first (an open server needs none, and none is stored then).
    func addPrusa(name: String, address: String, token: String, device: PCLDevice, instanceID: String?) -> AddResult {
        if isBusy { return .busy }
        let address = address.trimmingCharacters(in: .whitespacesAndNewlines)
        let link = PrusaConnectLink(deviceID: device.id, serial: device.serial ?? "", modelName: device.model, instanceID: instanceID)
        if let refusal = refusal(for: address, serial: nil, prusa: link, excluding: nil) { return refusal }
        let printer = SavedPrinter(
            id: UUID(), name: resolvedName(name, fallback: device.name.isEmpty ? Self.prusaFallbackName : device.name, excluding: nil),
            address: address,
            model: .prusa, aceFirstSide: .left, aceFillOrder: .acrossFirst,
            prusaConnect: link
        )
        guard storeKey(token, for: printer) else { return .notSaved }
        printers.append(printer)
        guard persist() else {
            printers.removeLast()
            _ = keychain.delete(KeychainStore.printerCredentialsAccount(for: printer.id))
            return .notSaved
        }
        select(printer.id)
        return .added(printer.id)
    }

    /// The address and token of the last Prusa printer saved, for Add Printer to pre-fill. Nil when none is saved.
    func lastPrusaCredentials() -> (address: String, token: String)? {
        guard let printer = printers.last(where: { $0.prusaConnect != nil }) else { return nil }
        return (printer.address, Self.storedKey(for: printer, keychain: keychain, allowEmpty: true))
    }

    /// Replaces a Prusa printer's token (after pairing again). False for another kind or when it
    /// could not be stored. The selected printer's service is rebuilt with it.
    @discardableResult
    func setPrusaToken(_ id: UUID, token: String) -> Bool {
        guard let printer = printers.first(where: { $0.id == id }), printer.prusaConnect != nil else { return false }
        guard storeKey(token, for: printer) else { return false }
        if id == selectedID, !isBusy { rebuildService() }
        return true
    }

    /// Changes a printer's name and address. Rebuilds the service only when the
    /// selected printer's address or BamBuddy link changes. An address change of
    /// the selected printer is refused while it is busy; a rename or a change to
    /// another printer is allowed.
    ///
    /// `relinkedTo` is the summary the (new) BamBuddy server listed for this printer's serial: another
    /// server numbers its printers its own way, so the link takes that server's id (and model), never
    /// the old one. A summary with another serial is ignored.
    ///
    /// `prusaRelink` is the Prusa printer as the (new) PCL server lists it, found by serial: another
    /// install mints its own device id.
    func update(_ id: UUID, name: String, address: String, relinkedTo summary: BamBuddyPrinterSummary? = nil,
                prusaRelink: PrusaConnectLink? = nil) -> AddResult {
        guard let index = printers.firstIndex(where: { $0.id == id }) else { return .notFound }
        let address = address.trimmingCharacters(in: .whitespacesAndNewlines)
        let previous = printers[index]
        var newPrusa = previous.prusaConnect
        if let link = previous.prusaConnect, let prusaRelink, prusaRelink.serial == link.serial { newPrusa = prusaRelink }
        if let refusal = refusal(for: address, serial: previous.bambuddy?.serial, prusa: newPrusa, excluding: id) { return refusal }
        var newLink = previous.bambuddy
        if let link = previous.bambuddy, let summary, summary.serialNumber == link.serial {
            newLink = BambuddyLink(printerID: summary.id, serial: link.serial, modelName: summary.model ?? link.modelName)
        }
        let rebuilds = id == selectedID
            && (!sameAddress(previous.address, address) || newLink != previous.bambuddy || newPrusa != previous.prusaConnect)
        if rebuilds, isBusy { return .busy }
        printers[index].name = resolvedName(name, model: previous.model, fallback: previous.usesMoonraker ? nil : previous.name, excluding: id)
        printers[index].address = address
        printers[index].bambuddy = newLink
        printers[index].prusaConnect = newPrusa
        // The key is scoped to the address: carry it over before the list changes.
        var oldCredentials: String?
        if !previous.usesMoonraker, !sameAddress(previous.address, address) {
            let account = KeychainStore.printerCredentialsAccount(for: id)
            oldCredentials = keychain.read(account)
            let key = PrinterCredentials.decode(oldCredentials, address: previous.address)?.apiKey ?? ""
            guard storeKey(key, for: printers[index]) else {
                printers[index] = previous
                return .notSaved
            }
        }
        guard persist() else {
            printers[index] = previous
            if let oldCredentials { _ = keychain.save(KeychainStore.printerCredentialsAccount(for: id), oldCredentials) }
            return .notSaved
        }
        if rebuilds { rebuildService() }
        return .added(id)
    }

    /// Stores the ACE settings for a printer. The service is not rebuilt. False when
    /// the list could not be stored; the change is then rolled back.
    @discardableResult
    func setAce(_ id: UUID, firstSide: AceSide, fillOrder: AceFillOrder) -> Bool {
        guard let index = printers.firstIndex(where: { $0.id == id }) else { return false }
        let previous = printers[index]
        printers[index].aceFirstSide = firstSide
        printers[index].aceFillOrder = fillOrder
        guard persist() else {
            printers[index] = previous
            return false
        }
        return true
    }

    /// Stores the camera card's choice for a printer. The service is not rebuilt.
    /// False when the list could not be stored; the change is then rolled back.
    @discardableResult
    func setCamera(_ id: UUID, cameraID: String) -> Bool {
        guard let index = printers.firstIndex(where: { $0.id == id }) else { return false }
        let previous = printers[index]
        printers[index].cameraID = cameraID
        guard persist() else {
            printers[index] = previous
            return false
        }
        return true
    }

    /// Shows another printer. False while the current service is busy, or for an unknown id.
    @discardableResult
    func select(_ id: UUID) -> Bool {
        guard printers.contains(where: { $0.id == id }) else { return false }
        if id == selectedID { return true }
        guard !isBusy else { return false }
        selectedID = id
        SavedPrinterStore.setSelectedID(id, in: defaults)
        rebuildService()
        return true
    }

    /// Forgets a printer, with its Keychain account and its tag watch. If it was
    /// showing, the first remaining printer is selected. Refused while the selected
    /// printer is busy. Returns false, and changes nothing that is still needed, when
    /// the credential or watch cannot be deleted or the list cannot be stored.
    @discardableResult
    func remove(_ id: UUID) -> Bool {
        guard let index = printers.firstIndex(where: { $0.id == id }) else { return false }
        let isSelected = id == selectedID
        if isSelected, isBusy { return false }
        // Credential first: if it cannot be deleted the printer stays listed and can be retried.
        guard keychain.delete(KeychainStore.printerCredentialsAccount(for: id)) else {
            Self.logger.error("Could not delete a printer's credential; the printer was kept.")
            return false
        }
        guard ToolheadAssignmentWatch.remove(printerID: id, from: defaults) else {
            Self.logger.error("Could not remove a printer's tag watch; the printer was kept.")
            return false
        }
        let removed = printers.remove(at: index)
        guard persist() else {
            printers.insert(removed, at: index)
            return false
        }
        if isSelected {
            selectedID = printers.first?.id
            SavedPrinterStore.setSelectedID(selectedID, in: defaults)
            rebuildService()
        }
        return true
    }

    /// The name a Bambu printer gets when neither the user nor BamBuddy supplied one.
    nonisolated static let bambuFallbackName = "Bambu Lab"

    /// The name a Prusa printer gets when neither the user nor Prusa Connect supplied one.
    nonisolated static let prusaFallbackName = "Prusa"

    /// The first free default name: "Snapmaker U1", then "Snapmaker U1 2", "… 3".
    nonisolated static func defaultName(for model: PrinterModel = .snapmakerU1, taken: [String]) -> String {
        let base = model.profile.name
        guard taken.contains(base) else { return base }
        var number = 2
        while taken.contains("\(base) \(number)") { number += 1 }
        return "\(base) \(number)"
    }

    /// Saves what the printer itself says it is, whatever was picked when it was
    /// added. A name that is still the old model's default becomes the new one's.
    func correctModel(_ id: UUID, to model: PrinterModel) {
        guard let index = printers.firstIndex(where: { $0.id == id }), printers[index].model != model else { return }
        let previous = printers[index]
        var corrected = previous
        corrected.model = model
        let others = printers.filter { $0.id != id }.map(\.name)
        if previous.name == Self.defaultName(for: previous.model, taken: others) {
            corrected.name = Self.defaultName(for: model, taken: others)
        }
        printers[index] = corrected
        if !persist() { printers[index] = previous }
    }

    // MARK: - Private

    /// The refusal for an address, nil when it can be saved. `id` is the printer being edited.
    /// A printer is a duplicate when address and BamBuddy serial both match (nil for a U1),
    /// so several Bambu printers can share one BamBuddy address.
    ///
    /// A Prusa printer is a duplicate of one with the same PCL install and device id, whatever the
    /// address it was typed with; several Prusa printers share one PCL address.
    private func refusal(for address: String, serial: String?, prusa: PrusaConnectLink? = nil, excluding id: UUID?) -> AddResult? {
        guard ServerAddress.isUsable(address) else { return .unusableAddress }
        let key = ServerAddress.identity(of: address)
        let duplicate = printers.contains { other in
            guard other.id != id else { return false }
            if let prusa {
                guard let link = other.prusaConnect else { return false }
                let sameServer = (prusa.instanceID != nil && link.instanceID == prusa.instanceID)
                    || ServerAddress.identity(of: other.address) == key
                return sameServer && link.deviceID == prusa.deviceID
            }
            return other.prusaConnect == nil && ServerAddress.identity(of: other.address) == key && other.bambuddy?.serial == serial
        }
        return duplicate ? .duplicateAddress : nil
    }

    private func sameAddress(_ a: String, _ b: String) -> Bool {
        ServerAddress.identity(of: a) == ServerAddress.identity(of: b)
    }

    private func resolvedName(_ name: String, model: PrinterModel = .snapmakerU1, fallback: String? = nil, excluding id: UUID?) -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.isEmpty else { return trimmed }
        if let fallback, !fallback.isEmpty { return fallback }
        return Self.defaultName(for: model, taken: printers.filter { $0.id != id }.map(\.name))
    }

    /// False when the list could not be stored. Callers roll back their in-memory change.
    @discardableResult
    private func persist() -> Bool {
        guard SavedPrinterStore.save(printers, to: defaults) else {
            Self.logger.error("Could not store the saved printers.")
            return false
        }
        return true
    }

    @discardableResult
    private func storeKey(_ apiKey: String, for printer: SavedPrinter) -> Bool {
        guard let json = PrinterCredentials(address: printer.address, apiKey: apiKey).encoded,
              keychain.save(KeychainStore.printerCredentialsAccount(for: printer.id), json) else {
            Self.logger.error("Could not store a printer's API key or token.")
            return false
        }
        return true
    }

    /// `allowEmpty`: a Prusa printer on an open PCL server has no token, which is not an error.
    private static func storedKey(for printer: SavedPrinter, keychain: PrinterKeychain, allowEmpty: Bool = false) -> String {
        let json = keychain.read(KeychainStore.printerCredentialsAccount(for: printer.id))
        guard let key = PrinterCredentials.decode(json, address: printer.address)?.apiKey else {
            if !allowEmpty { logger.error("A Bambu printer has no stored API key for its address.") }
            return ""
        }
        return key
    }

    /// Closes the old services and builds the ones for the selected printer: a
    /// BamBuddy service for a Bambu printer (and a printer-less U1 service), else a U1 service.
    private func rebuildService() {
        service.close()
        bambuddy?.close()
        prusaConnect?.close()
        let current = selected
        if let current, current.bambuddy != nil {
            service = makeService(nil)
            bambuddy = makeBambuddy(current, Self.storedKey(for: current, keychain: keychain))
            prusaConnect = nil
        } else if let current, current.prusaConnect != nil {
            service = makeService(nil)
            bambuddy = nil
            prusaConnect = makePrusa(current, Self.storedKey(for: current, keychain: keychain, allowEmpty: true))
        } else {
            service = makeService(current)
            bambuddy = nil
            prusaConnect = nil
        }
        observeService()
    }

    /// Forwards only what screens read through the registry, never a whole
    /// service: `ContentView` observes the registry, and each of its redraws
    /// makes every open menu in the app fade out and in. A screen that shows
    /// anything else observes the service itself.
    private func observeService() {
        if let id = service.printer?.id {
            service.onModelDetected = { [weak self] in self?.correctModel(id, to: $0) }
        }
        var changes = [
            service.$connection.dropFirst().map { _ in }.eraseToAnyPublisher(),
            service.$tagPlugin.dropFirst().map { _ in }.eraseToAnyPublisher(),
        ]
        if let bambuddy {
            // The Spool page stays open while a Mount runs.
            changes.append(bambuddy.$isMounting.dropFirst().map { _ in }.eraseToAnyPublisher())
        }
        serviceChanges = Publishers.MergeMany(changes).sink { [weak self] in
            self?.objectWillChange.send()
        }
    }
}
