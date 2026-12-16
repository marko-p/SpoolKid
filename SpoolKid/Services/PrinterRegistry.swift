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

    private let defaults: UserDefaults
    private let keychain: PrinterKeychain
    private let makeService: @MainActor (SavedPrinter?) -> PrinterService
    private var selectedID: UUID?
    /// Forwards the service's changes so a view observing the registry redraws with it.
    private var serviceChanges: AnyCancellable?

    init(
        defaults: UserDefaults = .standard,
        keychain: PrinterKeychain = .live,
        makeService: @escaping @MainActor (SavedPrinter?) -> PrinterService = { PrinterService(printer: $0) }
    ) {
        self.defaults = defaults
        self.keychain = keychain
        self.makeService = makeService
        _ = SavedPrinterStore.upgradeLegacy(defaults: defaults, keychain: keychain)
        let loaded = SavedPrinterStore.load(defaults)
        let stored = SavedPrinterStore.selectedID(defaults)
        let current = loaded.first { $0.id == stored } ?? loaded.first
        printers = loaded
        selectedID = current?.id
        service = makeService(current)
        SavedPrinterStore.setSelectedID(current?.id, in: defaults)
        observeService()
    }

    var selected: SavedPrinter? { printers.first { $0.id == selectedID } }

    var hasPrinters: Bool { !printers.isEmpty }

    /// Saves a printer and selects it. Refused while the selected printer is busy.
    func add(name: String, address: String) -> AddResult {
        if service.isBusy { return .busy }
        let address = address.trimmingCharacters(in: .whitespacesAndNewlines)
        if let refusal = refusal(for: address, excluding: nil) { return refusal }
        let printer = SavedPrinter(
            id: UUID(), name: resolvedName(name, excluding: nil), address: address,
            model: .snapmakerU1, aceFirstSide: .left, aceFillOrder: .acrossFirst
        )
        printers.append(printer)
        guard persist() else {
            printers.removeLast()
            return .notSaved
        }
        select(printer.id)
        return .added(printer.id)
    }

    /// Changes a printer's name and address. Rebuilds the service only when the
    /// selected printer's address changes. An address change of the selected
    /// printer is refused while it is busy; a rename or a change to another
    /// printer is allowed.
    func update(_ id: UUID, name: String, address: String) -> AddResult {
        guard let index = printers.firstIndex(where: { $0.id == id }) else { return .notFound }
        let address = address.trimmingCharacters(in: .whitespacesAndNewlines)
        if let refusal = refusal(for: address, excluding: id) { return refusal }
        let previous = printers[index]
        let rebuilds = id == selectedID && !sameAddress(previous.address, address)
        if rebuilds, service.isBusy { return .busy }
        printers[index].name = resolvedName(name, excluding: id)
        printers[index].address = address
        guard persist() else {
            printers[index] = previous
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
        guard !service.isBusy else { return false }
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
        if isSelected, service.isBusy { return false }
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

    /// The first free default name: "Snapmaker U1", then "Snapmaker U1 2", "… 3".
    nonisolated static func defaultName(taken: [String]) -> String {
        let base = "Snapmaker U1"
        guard taken.contains(base) else { return base }
        var number = 2
        while taken.contains("\(base) \(number)") { number += 1 }
        return "\(base) \(number)"
    }

    // MARK: - Private

    /// The refusal for an address, nil when it can be saved. `id` is the printer being edited.
    private func refusal(for address: String, excluding id: UUID?) -> AddResult? {
        guard ServerAddress.isUsable(address) else { return .unusableAddress }
        let key = ServerAddress.identity(of: address)
        let duplicate = printers.contains { $0.id != id && ServerAddress.identity(of: $0.address) == key }
        return duplicate ? .duplicateAddress : nil
    }

    private func sameAddress(_ a: String, _ b: String) -> Bool {
        ServerAddress.identity(of: a) == ServerAddress.identity(of: b)
    }

    private func resolvedName(_ name: String, excluding id: UUID?) -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.isEmpty else { return trimmed }
        return Self.defaultName(taken: printers.filter { $0.id != id }.map(\.name))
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

    /// Closes the old service and builds one for the selected printer.
    private func rebuildService() {
        service.close()
        service = makeService(selected)
        observeService()
    }

    private func observeService() {
        serviceChanges = service.objectWillChange.sink { [weak self] _ in
            self?.objectWillChange.send()
        }
    }
}
