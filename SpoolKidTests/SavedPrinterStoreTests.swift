//
//  SavedPrinterStoreTests.swift
//  SpoolKidTests
//

import Foundation
import Testing
@testable import SpoolKid

/// An in-memory `PrinterKeychain` backed by a plain dictionary.
private final class MemoryKeychain: @unchecked Sendable {
    var items: [String: String] = [:]
    /// When true, `save` reports failure and stores nothing.
    var saveFails = false
    /// When true, `read` returns nil even though the item is stored (an unreadable item).
    var readFails = false

    var keychain: PrinterKeychain {
        PrinterKeychain(
            read: { self.readFails ? nil : self.items[$0] },
            save: { account, value in
                guard !self.saveFails else { return false }
                self.items[account] = value
                return true
            },
            delete: { self.items[$0] = nil; return true }
        )
    }
}

struct SavedPrinterStoreTests {
    private func freshDefaults() -> UserDefaults {
        UserDefaults(suiteName: UUID().uuidString)!
    }

    /// A stored watch, decoded from JSON so the test does not need a spool.
    private func assignment(vendor: String = "Prusament") throws -> ToolheadAssignment {
        let json = """
        {"vendor":"\(vendor)","material":"PLA","subtype":"Basic","colorHexes":["FF0000"],"alpha":255}
        """
        return try JSONDecoder().decode(ToolheadAssignment.self, from: Data(json.utf8))
    }

    private func printer(name: String, address: String) -> SavedPrinter {
        SavedPrinter(id: UUID(), name: name, address: address, model: .snapmakerU1,
                     aceFirstSide: .left, aceFillOrder: .acrossFirst)
    }

    // MARK: - Round trip

    @Test func roundTripsPrintersAndSelection() {
        let defaults = freshDefaults()
        let first = printer(name: "Workshop", address: "http://10.0.0.5")
        var second = printer(name: "Garage", address: "http://10.0.0.6")
        second.aceFirstSide = .right
        second.aceFillOrder = .downFirst

        SavedPrinterStore.save([first, second], to: defaults)
        SavedPrinterStore.setSelectedID(second.id, in: defaults)

        #expect(SavedPrinterStore.load(defaults) == [first, second])
        #expect(SavedPrinterStore.selectedID(defaults) == second.id)
    }

    // MARK: - Legacy upgrade

    @Test func upgradeMovesLegacyPrinter() throws {
        let defaults = freshDefaults()
        let box = MemoryKeychain()
        let legacyCredentials = #"{"token":"abc"}"#
        let legacyWatch = ToolheadAssignmentWatch(
            address: "http://10.0.0.5",
            assignments: [0: try assignment()]
        )

        defaults.set("http://10.0.0.5", forKey: AppConfig.legacyPrinterAddressKey)
        defaults.set("Workshop", forKey: AppConfig.legacyPrinterNameKey)
        defaults.set("right", forKey: AppConfig.legacyAceFirstSideKey)
        defaults.set("downFirst", forKey: AppConfig.legacyAceFillOrderKey)
        defaults.set(try JSONEncoder().encode(legacyWatch), forKey: AppConfig.legacyPrinterAssignmentWatchKey)
        box.items[KeychainStore.legacyPrinterCredentialsAccount] = legacyCredentials

        #expect(SavedPrinterStore.upgradeLegacy(defaults: defaults, keychain: box.keychain) == true)

        let printers = SavedPrinterStore.load(defaults)
        #expect(printers.count == 1)
        let moved = try #require(printers.first)
        #expect(moved.name == "Workshop")
        #expect(moved.address == "http://10.0.0.5")
        #expect(moved.model == .snapmakerU1)
        #expect(moved.aceFirstSide == .right)
        #expect(moved.aceFillOrder == .downFirst)
        #expect(SavedPrinterStore.selectedID(defaults) == moved.id)

        let perPrinterAccount = KeychainStore.printerCredentialsAccount(for: moved.id)
        #expect(box.items[perPrinterAccount] == legacyCredentials)
        #expect(box.items[KeychainStore.legacyPrinterCredentialsAccount] == nil)

        let watch = ToolheadAssignmentWatch.load(printerID: moved.id, address: "http://10.0.0.5", defaults: defaults)
        #expect(watch.assignments == legacyWatch.assignments)

        #expect(defaults.object(forKey: AppConfig.legacyPrinterAddressKey) == nil)
        #expect(defaults.object(forKey: AppConfig.legacyPrinterNameKey) == nil)
        #expect(defaults.object(forKey: AppConfig.legacyPrinterAssignmentWatchKey) == nil)
        #expect(defaults.object(forKey: AppConfig.legacyAceFirstSideKey) == nil)
        #expect(defaults.object(forKey: AppConfig.legacyAceFillOrderKey) == nil)
    }

    @Test func upgradeDefaultsNameAndAce() {
        let defaults = freshDefaults()
        defaults.set("http://10.0.0.5", forKey: AppConfig.legacyPrinterAddressKey)

        #expect(SavedPrinterStore.upgradeLegacy(defaults: defaults, keychain: MemoryKeychain().keychain) == true)

        let moved = SavedPrinterStore.load(defaults).first
        #expect(moved?.name == "Snapmaker U1")
        #expect(moved?.aceFirstSide == .left)
        #expect(moved?.aceFillOrder == .acrossFirst)
    }

    @Test func upgradeRunsOnce() {
        let defaults = freshDefaults()
        let box = MemoryKeychain()
        defaults.set("http://10.0.0.5", forKey: AppConfig.legacyPrinterAddressKey)

        #expect(SavedPrinterStore.upgradeLegacy(defaults: defaults, keychain: box.keychain) == true)
        #expect(SavedPrinterStore.upgradeLegacy(defaults: defaults, keychain: box.keychain) == false)
        #expect(SavedPrinterStore.load(defaults).count == 1)
    }

    @Test func upgradeWithNoLegacyPrinterDoesNothing() {
        let defaults = freshDefaults()

        #expect(SavedPrinterStore.upgradeLegacy(defaults: defaults, keychain: MemoryKeychain().keychain) == false)
        #expect(SavedPrinterStore.load(defaults).isEmpty)
        #expect(SavedPrinterStore.selectedID(defaults) == nil)
    }

    @Test func failedKeychainCopyKeepsLegacyData() {
        let defaults = freshDefaults()
        let box = MemoryKeychain()
        box.items[KeychainStore.legacyPrinterCredentialsAccount] = #"{"token":"abc"}"#
        box.saveFails = true
        defaults.set("http://10.0.0.5", forKey: AppConfig.legacyPrinterAddressKey)

        #expect(SavedPrinterStore.upgradeLegacy(defaults: defaults, keychain: box.keychain) == false)

        #expect(defaults.string(forKey: AppConfig.legacyPrinterAddressKey) == "http://10.0.0.5")
        #expect(box.items[KeychainStore.legacyPrinterCredentialsAccount] == #"{"token":"abc"}"#)
        #expect(SavedPrinterStore.load(defaults).isEmpty)
    }

    @Test func unreadableLegacyCredentialIsNotDeleted() {
        let defaults = freshDefaults()
        let box = MemoryKeychain()
        box.items[KeychainStore.legacyPrinterCredentialsAccount] = #"{"token":"abc"}"#
        box.readFails = true
        defaults.set("http://10.0.0.5", forKey: AppConfig.legacyPrinterAddressKey)

        #expect(SavedPrinterStore.upgradeLegacy(defaults: defaults, keychain: box.keychain) == true)

        #expect(box.items[KeychainStore.legacyPrinterCredentialsAccount] == #"{"token":"abc"}"#)
        #expect(SavedPrinterStore.load(defaults).count == 1)
    }

    // MARK: - Per-printer watches

    @Test func watchesAreKeptPerPrinter() throws {
        let defaults = freshDefaults()
        let idA = UUID()
        let idB = UUID()
        let addressA = "http://10.0.0.5"
        let addressB = "http://10.0.0.6"

        var watchA = ToolheadAssignmentWatch(address: addressA)
        watchA.assignments = [0: try assignment(vendor: "Prusament")]
        var watchB = ToolheadAssignmentWatch(address: addressB)
        watchB.assignments = [1: try assignment(vendor: "Polymaker")]
        watchA.save(printerID: idA, to: defaults)
        watchB.save(printerID: idB, to: defaults)

        #expect(ToolheadAssignmentWatch.load(printerID: idA, address: addressA, defaults: defaults).assignments == watchA.assignments)
        #expect(ToolheadAssignmentWatch.load(printerID: idB, address: addressB, defaults: defaults).assignments == watchB.assignments)

        ToolheadAssignmentWatch.remove(printerID: idA, from: defaults)

        #expect(ToolheadAssignmentWatch.load(printerID: idA, address: addressA, defaults: defaults).assignments.isEmpty)
        #expect(ToolheadAssignmentWatch.load(printerID: idB, address: addressB, defaults: defaults).assignments == watchB.assignments)
    }

    @Test func watchLoadsForTheSameAddressWrittenDifferently() throws {
        let defaults = freshDefaults()
        let id = UUID()
        var watch = ToolheadAssignmentWatch(address: "10.0.0.5")
        watch.assignments = [0: try assignment()]
        watch.save(printerID: id, to: defaults)

        #expect(ToolheadAssignmentWatch.load(printerID: id, address: "http://10.0.0.5/", defaults: defaults).assignments == watch.assignments)
    }

    @Test func watchForAnotherAddressStartsEmpty() throws {
        let defaults = freshDefaults()
        let id = UUID()
        var watch = ToolheadAssignmentWatch(address: "http://10.0.0.5")
        watch.assignments = [0: try assignment()]
        watch.save(printerID: id, to: defaults)

        #expect(ToolheadAssignmentWatch.load(printerID: id, address: "http://10.0.0.9", defaults: defaults).assignments.isEmpty)
    }

    // MARK: - Reset All Data coverage

    @Test func printerAccountsCoverEverySavedPrinter() {
        let defaults = freshDefaults()
        let first = printer(name: "A", address: "http://10.0.0.5")
        let second = printer(name: "B", address: "http://10.0.0.6")
        SavedPrinterStore.save([first, second], to: defaults)

        #expect(KeychainStore.printerAccounts(in: defaults) == [
            "printer_credentials.\(first.id.uuidString)",
            "printer_credentials.\(second.id.uuidString)"
        ])
    }
}
