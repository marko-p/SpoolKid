//
//  SavedPrinterStore.swift
//  SpoolKid
//
//  Purpose: Persists the printers the user saved, which one is showing, and
//  moves the pre-list single printer into the list once. Pure: takes the
//  `UserDefaults` and the Keychain as parameters so it can be tested without
//  either the app's real store.
//

//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

import Foundation
import os.log

/// The Keychain operations the upgrade needs, injectable for tests.
nonisolated struct PrinterKeychain: Sendable {
    var read: @Sendable (String) -> String?
    /// `(account, value)`. True only when the value is stored.
    var save: @Sendable (String, String) -> Bool
    var delete: @Sendable (String) -> Bool

    static let live = PrinterKeychain(
        read: { KeychainStore.read(account: $0) },
        save: { KeychainStore.save($1, account: $0) },
        delete: { KeychainStore.delete(account: $0) }
    )
}

nonisolated enum SavedPrinterStore {
    private static let logger = Logger(subsystem: "com.markopraprotnik.SpoolKid", category: "SavedPrinterStore")

    static func load(_ defaults: UserDefaults) -> [SavedPrinter] {
        guard let data = defaults.data(forKey: AppConfig.savedPrintersKey),
              let printers = try? JSONDecoder().decode([SavedPrinter].self, from: data) else { return [] }
        return printers
    }

    /// False when the printers could not be encoded, so nothing was stored.
    @discardableResult
    static func save(_ printers: [SavedPrinter], to defaults: UserDefaults) -> Bool {
        guard let data = try? JSONEncoder().encode(printers) else { return false }
        defaults.set(data, forKey: AppConfig.savedPrintersKey)
        return true
    }

    static func selectedID(_ defaults: UserDefaults) -> UUID? {
        defaults.string(forKey: AppConfig.selectedPrinterKey).flatMap(UUID.init(uuidString:))
    }

    static func setSelectedID(_ id: UUID?, in defaults: UserDefaults) {
        if let id {
            defaults.set(id.uuidString, forKey: AppConfig.selectedPrinterKey)
        } else {
            defaults.removeObject(forKey: AppConfig.selectedPrinterKey)
        }
    }

    /// Moves the pre-2026-12 single printer into the list once. Returns true when it moved one.
    ///
    /// What a failure leaves behind:
    /// - A failed Keychain copy returns false before anything is saved. The
    ///   legacy address, name, watch and credential all stay, and the next
    ///   launch retries.
    /// - A failed watch write or list write returns false after removing what
    ///   this attempt wrote: the copied credential under the new id, and the
    ///   new id's watch entry if one was written. The legacy values stay in
    ///   place, so the next launch retries cleanly with no trace of the failed
    ///   attempt.
    /// - A failed delete of the legacy Keychain account is logged and does not
    ///   fail the upgrade: the printer has moved, and the stale copy is still
    ///   covered by Reset All Data.
    ///
    /// The legacy Keychain account is deleted only when a read returned a value
    /// AND that value was saved under the new account. A nil read is ambiguous
    /// (absent or unreadable), so the legacy account is then left untouched.
    static func upgradeLegacy(defaults: UserDefaults, keychain: PrinterKeychain) -> Bool {
        guard load(defaults).isEmpty else { return false }
        let address = defaults.string(forKey: AppConfig.legacyPrinterAddressKey) ?? ""
        guard !address.isEmpty else { return false }

        let savedName = defaults.string(forKey: AppConfig.legacyPrinterNameKey) ?? ""
        let printer = SavedPrinter(
            id: UUID(),
            name: savedName.isEmpty ? PrinterProfile.snapmakerU1.name : savedName,
            address: address,
            model: .snapmakerU1,
            aceFirstSide: AceSide(rawValue: defaults.string(forKey: AppConfig.legacyAceFirstSideKey) ?? "") ?? .left,
            aceFillOrder: AceFillOrder(rawValue: defaults.string(forKey: AppConfig.legacyAceFillOrderKey) ?? "") ?? .acrossFirst
        )

        let legacyAccount = KeychainStore.legacyPrinterCredentialsAccount
        let newAccount = KeychainStore.printerCredentialsAccount(for: printer.id)
        var copiedCredentials = false
        if let credentials = keychain.read(legacyAccount) {
            guard keychain.save(newAccount, credentials) else { return false }
            copiedCredentials = true
        }

        // The legacy watch is kept only if it was for this address.
        // Undoes this attempt's writes when a later step fails, so the legacy
        // values are the only trace and the next launch retries cleanly.
        func abandon(watchWritten: Bool) -> Bool {
            if copiedCredentials, !keychain.delete(newAccount) {
                logger.error("Could not delete the copied printer credential after abandoning the upgrade; Reset All Data will remove it.")
            }
            if watchWritten { ToolheadAssignmentWatch.remove(printerID: printer.id, from: defaults) }
            return false
        }

        let watch = legacyWatch(address: address, defaults: defaults)
        var watchWritten = false
        if !watch.assignments.isEmpty {
            guard watch.save(printerID: printer.id, to: defaults) else { return abandon(watchWritten: false) }
            watchWritten = true
        }

        guard save([printer], to: defaults) else { return abandon(watchWritten: watchWritten) }
        setSelectedID(printer.id, in: defaults)

        if copiedCredentials, !keychain.delete(legacyAccount) {
            logger.error("Could not delete the legacy printer credential after copying it; Reset All Data will remove it.")
        }
        for key in [AppConfig.legacyPrinterAddressKey, AppConfig.legacyPrinterNameKey, AppConfig.legacyPrinterAssignmentWatchKey,
                    AppConfig.legacyAceFirstSideKey, AppConfig.legacyAceFillOrderKey] {
            defaults.removeObject(forKey: key)
        }
        return true
    }

    /// The single-printer watch from before the list, only if it was for `address`.
    private static func legacyWatch(address: String, defaults: UserDefaults) -> ToolheadAssignmentWatch {
        guard let data = defaults.data(forKey: AppConfig.legacyPrinterAssignmentWatchKey),
              let stored = try? JSONDecoder().decode(ToolheadAssignmentWatch.self, from: data),
              stored.address == address else { return ToolheadAssignmentWatch(address: address) }
        return stored
    }
}
