//
//  PrinterRegistryTests.swift
//  SpoolKidTests
//
//  The saved printer list: adding, editing, removing, and which printer's
//  service is live. A switch builds a fresh service and lets the old one go.
//

import Foundation
import Testing
@testable import SpoolKid

/// An in-memory Keychain for the registry, backed by a plain dictionary.
private final class RegistryVault: @unchecked Sendable {
    var items: [String: String] = [:]
    /// False makes every delete fail and leave its item in place.
    var deleteSucceeds = true

    var keychain: PrinterKeychain {
        PrinterKeychain(
            read: { [self] in self.items[$0] },
            save: { [self] account, value in
                self.items[account] = value
                return true
            },
            delete: { [self] account in
                guard self.deleteSucceeds else { return false }
                self.items[account] = nil
                return true
            }
        )
    }
}

/// Every service the registry built, with the fake transport behind it.
@MainActor
private final class BuiltServices {
    private var entries: [(printer: SavedPrinter?, service: PrinterService, transport: FakeTransport)] = []

    func record(_ printer: SavedPrinter?, _ service: PrinterService, _ transport: FakeTransport) {
        entries.append((printer, service, transport))
    }

    /// The transport of the most recent service built for this printer.
    func transport(for id: UUID) -> FakeTransport? {
        entries.last { $0.printer?.id == id }?.transport
    }
}

@MainActor
struct PrinterRegistryTests {
    private func makeRegistry(_ defaults: UserDefaults, _ vault: RegistryVault, _ built: BuiltServices) -> PrinterRegistry {
        PrinterRegistry(defaults: defaults, keychain: vault.keychain) { printer in
            let transport = FakeTransport()
            transport.replies["printer.info"] = ["software_version": "2.0.0-paxx12-24"]
            transport.replies["printer.objects.subscribe"] = ["status": ["print_task_config": [String: Any]()]]
            let service = PrinterService(
                printer: printer, defaults: defaults, makeTransport: { _ in transport },
                fetchText: { _, _ in nil }, readCredentials: { nil },
                writeCredentials: { _ in true }, pause: {}
            )
            built.record(printer, service, transport)
            return service
        }
    }

    private func addedID(_ result: PrinterRegistry.AddResult) -> UUID? {
        if case .added(let id) = result { return id }
        return nil
    }

    private func storedWatches(_ defaults: UserDefaults) -> [String: ToolheadAssignmentWatch] {
        guard let data = defaults.data(forKey: AppConfig.printerAssignmentWatchesKey) else { return [:] }
        return (try? JSONDecoder().decode([String: ToolheadAssignmentWatch].self, from: data)) ?? [:]
    }

    @Test func addSelectsAndBuildsService() throws {
        let defaults = UserDefaults(suiteName: UUID().uuidString)!
        let registry = makeRegistry(defaults, RegistryVault(), BuiltServices())
        let id = try #require(addedID(registry.add(name: "", address: "http://10.0.0.5")))
        #expect(registry.printers.count == 1)
        #expect(registry.printers[0].name == "Snapmaker U1")
        #expect(registry.selected?.id == id)
        #expect(registry.service.address == "http://10.0.0.5")
    }

    @Test func duplicateAddressIsRefused() {
        let defaults = UserDefaults(suiteName: UUID().uuidString)!
        let registry = makeRegistry(defaults, RegistryVault(), BuiltServices())
        _ = registry.add(name: "", address: "http://10.0.0.5")
        #expect(registry.add(name: "x", address: "10.0.0.5/") == .duplicateAddress)
        #expect(registry.printers.count == 1)
    }

    @Test func addResultMessagesMatchTheForms() {
        #expect(PrinterRegistry.AddResult.added(UUID()).message == nil)
        #expect(PrinterRegistry.AddResult.notFound.message == nil)
        #expect(PrinterRegistry.AddResult.duplicateAddress.message == "This printer is already saved.")
        #expect(PrinterRegistry.AddResult.busy.message == "Finish the current printer operation first.")
        #expect(PrinterRegistry.AddResult.notSaved.message == "The printer could not be saved.")
        // The address field says why, so the result itself has no message.
        #expect(PrinterRegistry.AddResult.unusableAddress.message == nil)
    }

    @Test func unusableAddressIsRefused() {
        let defaults = UserDefaults(suiteName: UUID().uuidString)!
        let registry = makeRegistry(defaults, RegistryVault(), BuiltServices())
        #expect(registry.add(name: "x", address: "") == .unusableAddress)
        #expect(registry.printers.isEmpty)
    }

    @Test func defaultNameCountsUp() {
        #expect(PrinterRegistry.defaultName(taken: ["Snapmaker U1", "Snapmaker U1 2"]) == "Snapmaker U1 3")
    }

    @Test func switchBuildsAFreshServiceAndDisconnectsTheOld() async throws {
        let defaults = UserDefaults(suiteName: UUID().uuidString)!
        let built = BuiltServices()
        let registry = makeRegistry(defaults, RegistryVault(), built)
        let first = try #require(addedID(registry.add(name: "A", address: "http://10.0.0.5")))
        let second = try #require(addedID(registry.add(name: "B", address: "http://10.0.0.6")))
        let oldService = registry.service
        await oldService.connect()
        #expect(registry.select(first))
        #expect(registry.service !== oldService)
        #expect(registry.service.address == "http://10.0.0.5")
        #expect(registry.selected?.id == first)
        #expect(built.transport(for: second)?.closed == true)
    }

    @Test func renameDoesNotRebuild() throws {
        let defaults = UserDefaults(suiteName: UUID().uuidString)!
        let registry = makeRegistry(defaults, RegistryVault(), BuiltServices())
        let id = try #require(addedID(registry.add(name: "A", address: "http://10.0.0.5")))
        let before = registry.service
        #expect(registry.update(id, name: "Renamed", address: "http://10.0.0.5") == .added(id))
        #expect(registry.service === before)
        #expect(registry.selected?.name == "Renamed")
    }

    @Test func addressChangeRebuilds() throws {
        let defaults = UserDefaults(suiteName: UUID().uuidString)!
        let registry = makeRegistry(defaults, RegistryVault(), BuiltServices())
        let id = try #require(addedID(registry.add(name: "A", address: "http://10.0.0.5")))
        let before = registry.service
        #expect(registry.update(id, name: "A", address: "http://10.0.0.9") == .added(id))
        #expect(registry.service !== before)
        #expect(registry.service.address == "http://10.0.0.9")
    }

    @Test func selectIsRefusedWhileBusy() async throws {
        let defaults = UserDefaults(suiteName: UUID().uuidString)!
        let built = BuiltServices()
        let registry = makeRegistry(defaults, RegistryVault(), built)
        let first = try #require(addedID(registry.add(name: "A", address: "http://10.0.0.5")))
        let second = try #require(addedID(registry.add(name: "B", address: "http://10.0.0.6")))
        let transport = try #require(built.transport(for: second))
        transport.holdsMethods = [PrinterTagClient.writeMethod]
        await registry.service.connect()

        let write = Task {
            await registry.service.writeTag(toolhead: 0, expectedUID: "04AABBCC", pages: [(page: 4, data: Data([1, 2, 3, 4]))],
                                            password: nil, allowConfig: false)
        }
        for _ in 0..<500 where !registry.service.isBusy { try? await Task.sleep(for: .milliseconds(10)) }
        #expect(registry.service.isBusy)
        #expect(registry.select(first) == false)
        #expect(registry.selected?.id == second)
        transport.releaseScripts()
        _ = await write.value
    }

    @Test func removeSelectedSelectsNext() throws {
        let defaults = UserDefaults(suiteName: UUID().uuidString)!
        let vault = RegistryVault()
        let registry = makeRegistry(defaults, vault, BuiltServices())
        let first = try #require(addedID(registry.add(name: "A", address: "http://10.0.0.5")))
        let second = try #require(addedID(registry.add(name: "B", address: "http://10.0.0.6")))
        let account = KeychainStore.printerCredentialsAccount(for: second)
        vault.items[account] = #"{"token":"abc"}"#
        #expect(ToolheadAssignmentWatch(address: "http://10.0.0.6").save(printerID: second, to: defaults))
        #expect(storedWatches(defaults)[second.uuidString] != nil)

        registry.remove(second)

        #expect(registry.printers.map(\.id) == [first])
        #expect(registry.selected?.id == first)
        #expect(registry.service.address == "http://10.0.0.5")
        #expect(vault.items[account] == nil)
        #expect(storedWatches(defaults)[second.uuidString] == nil)
    }

    @Test func removingTheSelectedPrinterGivesTheTabAFreshServiceToConnect() async throws {
        let defaults = UserDefaults(suiteName: UUID().uuidString)!
        let built = BuiltServices()
        let registry = makeRegistry(defaults, RegistryVault(), built)
        let first = try #require(addedID(registry.add(name: "A", address: "http://10.0.0.5")))
        let second = try #require(addedID(registry.add(name: "B", address: "http://10.0.0.6")))
        let removed = registry.service
        await removed.connect()
        #expect(removed.connection == .online)

        registry.remove(second)

        // The Printer tab connects on a new service identity, the only connect site.
        #expect(ObjectIdentifier(registry.service) != ObjectIdentifier(removed))
        #expect(registry.service.printer?.id == first)
        #expect(registry.service.connection == .connecting)
        #expect(built.transport(for: second)?.closed == true)
        await registry.service.connect()
        #expect(registry.service.connection == .online)
    }

    @Test func removeLastLeavesNoPrinter() throws {
        let defaults = UserDefaults(suiteName: UUID().uuidString)!
        let registry = makeRegistry(defaults, RegistryVault(), BuiltServices())
        let id = try #require(addedID(registry.add(name: "A", address: "http://10.0.0.5")))
        registry.remove(id)
        #expect(registry.hasPrinters == false)
        #expect(registry.selected == nil)
        #expect(registry.service.connection == .notConfigured)
    }

    @Test func selectionSurvivesRelaunch() throws {
        let defaults = UserDefaults(suiteName: UUID().uuidString)!
        let vault = RegistryVault()
        let built = BuiltServices()
        let registry = makeRegistry(defaults, vault, built)
        _ = registry.add(name: "A", address: "http://10.0.0.5")
        let second = try #require(addedID(registry.add(name: "B", address: "http://10.0.0.6")))
        let relaunched = makeRegistry(defaults, vault, built)
        #expect(relaunched.selected?.id == second)
    }

    /// Connects the printer's service and starts a tag write on it, waiting until it is busy.
    private func makeBusy(_ registry: PrinterRegistry, _ built: BuiltServices, _ id: UUID) async throws -> (Task<Void, Never>, FakeTransport) {
        let transport = try #require(built.transport(for: id))
        transport.holdsMethods = [PrinterTagClient.writeMethod]
        await registry.service.connect()
        let write = Task {
            _ = await registry.service.writeTag(toolhead: 0, expectedUID: "04AABBCC", pages: [(page: 4, data: Data([1, 2, 3, 4]))],
                                                password: nil, allowConfig: false)
        }
        for _ in 0..<500 where !registry.service.isBusy { try? await Task.sleep(for: .milliseconds(10)) }
        #expect(registry.service.isBusy)
        return (write, transport)
    }

    @Test func addWhileBusyIsRefused() async throws {
        let defaults = UserDefaults(suiteName: UUID().uuidString)!
        let built = BuiltServices()
        let registry = makeRegistry(defaults, RegistryVault(), built)
        let first = try #require(addedID(registry.add(name: "A", address: "http://10.0.0.5")))
        let (write, transport) = try await makeBusy(registry, built, first)
        #expect(registry.add(name: "B", address: "http://10.0.0.6") == .busy)
        #expect(registry.printers.map(\.id) == [first])
        #expect(SavedPrinterStore.load(defaults).map(\.id) == [first])
        transport.releaseScripts()
        _ = await write.value
    }

    @Test func addressChangeOfSelectedWhileBusyIsRefused() async throws {
        let defaults = UserDefaults(suiteName: UUID().uuidString)!
        let built = BuiltServices()
        let registry = makeRegistry(defaults, RegistryVault(), built)
        _ = registry.add(name: "A", address: "http://10.0.0.5")
        let second = try #require(addedID(registry.add(name: "B", address: "http://10.0.0.6")))
        let before = registry.service
        let (write, transport) = try await makeBusy(registry, built, second)
        #expect(registry.update(second, name: "B", address: "http://10.0.0.9") == .busy)
        #expect(registry.selected?.address == "http://10.0.0.6")
        #expect(registry.service === before)
        transport.releaseScripts()
        _ = await write.value
    }

    @Test func renameWhileBusyIsAllowed() async throws {
        let defaults = UserDefaults(suiteName: UUID().uuidString)!
        let built = BuiltServices()
        let registry = makeRegistry(defaults, RegistryVault(), built)
        let first = try #require(addedID(registry.add(name: "A", address: "http://10.0.0.5")))
        let before = registry.service
        let (write, transport) = try await makeBusy(registry, built, first)
        #expect(registry.update(first, name: "Renamed", address: "http://10.0.0.5") == .added(first))
        #expect(registry.selected?.name == "Renamed")
        #expect(registry.service === before)
        transport.releaseScripts()
        _ = await write.value
    }

    @Test func removeSelectedWhileBusyIsRefused() async throws {
        let defaults = UserDefaults(suiteName: UUID().uuidString)!
        let built = BuiltServices()
        let registry = makeRegistry(defaults, RegistryVault(), built)
        _ = registry.add(name: "A", address: "http://10.0.0.5")
        let second = try #require(addedID(registry.add(name: "B", address: "http://10.0.0.6")))
        let (write, transport) = try await makeBusy(registry, built, second)
        #expect(registry.remove(second) == false)
        #expect(registry.printers.count == 2)
        #expect(registry.selected?.id == second)
        transport.releaseScripts()
        _ = await write.value
    }

    @Test func updateUnknownIDIsNotFound() {
        let defaults = UserDefaults(suiteName: UUID().uuidString)!
        let registry = makeRegistry(defaults, RegistryVault(), BuiltServices())
        #expect(registry.update(UUID(), name: "x", address: "http://10.0.0.5") == .notFound)
        #expect(registry.printers.isEmpty)
    }

    @Test func failedKeychainDeleteKeepsPrinter() throws {
        let defaults = UserDefaults(suiteName: UUID().uuidString)!
        let vault = RegistryVault()
        let registry = makeRegistry(defaults, vault, BuiltServices())
        let first = try #require(addedID(registry.add(name: "A", address: "http://10.0.0.5")))
        _ = registry.add(name: "B", address: "http://10.0.0.6")
        vault.deleteSucceeds = false
        #expect(registry.remove(first) == false)
        #expect(registry.printers.count == 2)
        #expect(registry.printers.contains { $0.id == first })
        #expect(SavedPrinterStore.load(defaults).contains { $0.id == first })
    }
}
