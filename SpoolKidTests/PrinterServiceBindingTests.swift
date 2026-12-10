//
//  PrinterServiceBindingTests.swift
//  SpoolKidTests
//
//  A PrinterService talks to one saved printer: its address, its own Keychain
//  account, and whether an operation is under way that a switch would abandon.
//

import Combine
import Foundation
import Testing
@testable import SpoolKid

@MainActor
struct PrinterServiceBindingTests {
    private func connected(_ fake: FakeTransport, saved: SavedPrinter) async -> PrinterService {
        fake.replies["printer.info"] = ["software_version": "2.0.0-paxx12-24"]
        fake.replies["printer.objects.subscribe"] = ["status": ["print_task_config": [String: Any]()]]
        let defaults = UserDefaults(suiteName: UUID().uuidString)!
        let printer = PrinterService(printer: saved, defaults: defaults, makeTransport: { _ in fake },
                                     fetchText: { _, _ in nil }, readCredentials: { nil },
                                     writeCredentials: { _ in true }, pause: {})
        await printer.connect()
        return printer
    }

    @Test func addressComesFromSavedPrinter() {
        let saved = SavedPrinter.fixture(address: "http://10.0.0.7")
        let printer = PrinterService(printer: saved, defaults: UserDefaults(suiteName: UUID().uuidString)!)
        #expect(printer.address == "http://10.0.0.7")
        #expect(printer.printer == saved)
        #expect(PrinterService(defaults: UserDefaults(suiteName: UUID().uuidString)!).connection == .notConfigured)
    }

    @Test func credentialsAreReadForThisPrinterOnly() {
        let signedIn = PrinterCredentials(address: "http://10.0.0.8", token: "t", refreshToken: nil).encoded
        let other = PrinterService(
            printer: .fixture(address: "http://10.0.0.7"), defaults: UserDefaults(suiteName: UUID().uuidString)!,
            readCredentials: { signedIn }, writeCredentials: { _ in true }
        )
        #expect(other.isSignedIn == false)
        let own = PrinterService(
            printer: .fixture(address: "http://10.0.0.8"), defaults: UserDefaults(suiteName: UUID().uuidString)!,
            readCredentials: { signedIn }, writeCredentials: { _ in true }
        )
        #expect(own.isSignedIn == true)
    }

    @Test func twoPrintersHaveSeparateCredentialAccounts() {
        let first = SavedPrinter.fixture(address: "http://10.0.0.7")
        let second = SavedPrinter.fixture(address: "http://10.0.0.7")
        #expect(KeychainStore.printerCredentialsAccount(for: first.id) != KeychainStore.printerCredentialsAccount(for: second.id))
    }

    @Test func aTagWriteStartingPublishesAChange() async {
        let fake = FakeTransport()
        fake.holdsMethods = [PrinterTagClient.writeMethod]
        let printer = await connected(fake, saved: .fixture(address: "http://10.0.0.8"))
        var changes = 0
        let observer = printer.objectWillChange.sink { changes += 1 }
        let before = changes
        let write = Task {
            await printer.writeTag(toolhead: 0, expectedUID: "04AABBCC", pages: [(page: 4, data: Data([1, 2, 3, 4]))],
                                   password: nil, allowConfig: false)
        }
        for _ in 0..<500 where !printer.isBusy { try? await Task.sleep(for: .milliseconds(10)) }
        #expect(printer.isBusy)
        #expect(changes > before)
        fake.releaseScripts()
        _ = await write.value
        observer.cancel()
    }

    @Test func isBusyWhileATagWriteRuns() async {
        let fake = FakeTransport()
        fake.holdsMethods = [PrinterTagClient.writeMethod]
        let printer = await connected(fake, saved: .fixture(address: "http://10.0.0.8"))
        #expect(!printer.isBusy)
        let write = Task {
            await printer.writeTag(toolhead: 0, expectedUID: "04AABBCC", pages: [(page: 4, data: Data([1, 2, 3, 4]))],
                                   password: nil, allowConfig: false)
        }
        for _ in 0..<500 where !printer.isBusy { try? await Task.sleep(for: .milliseconds(10)) }
        #expect(printer.isBusy)
        fake.releaseScripts()
        _ = await write.value
        #expect(!printer.isBusy)
    }

    @Test func fetchesMetadataOncePerFile() async {
        let fake = FakeTransport()
        fake.replies["printer.info"] = ["software_version": "2.0.0-paxx12-24"]
        fake.replies["printer.objects.subscribe"] = ["status": ["print_task_config": [String: Any]()]]
        var asked: [URL] = []
        let printer = PrinterService(
            printer: .fixture(address: "http://10.0.0.8"), defaults: UserDefaults(suiteName: UUID().uuidString)!,
            makeTransport: { _ in fake },
            fetchText: { url, _ in
                // The extended-firmware config read goes through the same seam; only metadata is counted.
                guard url.path.hasSuffix("/server/files/metadata") else { return nil }
                asked.append(url)
                return PrintTimeEstimateTests.metadataFixture
            },
            readCredentials: { nil }, writeCredentials: { _ in true }, pause: {}
        )
        await printer.connect()
        let file = "small-part-storage-drawer-4x4_PETG_4h14m.gcode"
        fake.onNotification?("notify_status_update", [["print_stats": ["state": "printing", "filename": file, "print_duration": 60.0]], 1.0])
        for _ in 0..<500 where printer.printFile == nil { try? await Task.sleep(for: .milliseconds(10)) }
        fake.onNotification?("notify_status_update", [["print_stats": ["print_duration": 120.0]], 1.0])
        fake.onNotification?("notify_status_update", [["print_stats": ["print_duration": 180.0]], 1.0])
        try? await Task.sleep(for: .milliseconds(50))
        #expect(asked.count == 1)
        #expect(asked.first?.absoluteString.hasSuffix("/server/files/metadata?filename=\(file)") == true)
        #expect(printer.printFile == PrintTimeEstimateTests.liveFile)
    }

    /// A printer connected to a fake U1, with a metadata fetch the test controls.
    private func printerWithMetadata(_ fake: FakeTransport, fetch: @escaping (URL, [String: String]) async -> String?) async -> PrinterService {
        fake.replies["printer.info"] = ["software_version": "2.0.0-paxx12-24"]
        fake.replies["printer.objects.subscribe"] = ["status": ["print_task_config": [String: Any]()]]
        let printer = PrinterService(
            printer: .fixture(address: "http://10.0.0.8"), defaults: UserDefaults(suiteName: UUID().uuidString)!,
            makeTransport: { _ in fake }, fetchText: fetch,
            readCredentials: { nil }, writeCredentials: { _ in true }, pause: {}
        )
        await printer.connect()
        return printer
    }

    private func pushPrintStats(_ fake: FakeTransport, _ stats: [String: Any]) {
        fake.onNotification?("notify_status_update", [["print_stats": stats], 1.0])
    }

    private func waitUntil(_ condition: () -> Bool) async {
        for _ in 0..<500 where !condition() { try? await Task.sleep(for: .milliseconds(10)) }
    }

    @Test func disconnectDropsAnEstimateStillInFlight() async {
        let fake = FakeTransport()
        var held: [CheckedContinuation<String?, Never>] = []
        var asks = 0
        let printer = await printerWithMetadata(fake) { url, _ in
            guard url.path.hasSuffix("/server/files/metadata") else { return nil }
            asks += 1
            return await withCheckedContinuation { held.append($0) }
        }
        pushPrintStats(fake, ["state": "printing", "filename": "part.gcode"])
        await waitUntil { asks == 1 }
        printer.disconnect()
        for continuation in held { continuation.resume(returning: PrintTimeEstimateTests.metadataFixture) }
        try? await Task.sleep(for: .milliseconds(50))
        #expect(printer.printFile == nil)
    }

    @Test func metadataURLEncodesSpecialCharacters() {
        let name = "a&b c+d.gcode"
        let url = PrinterService.metadataURL(base: "http://10.0.0.8", filename: name)
        let components = url.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false) }
        #expect(components?.path == "/server/files/metadata")
        #expect(components?.queryItems?.count == 1)
        #expect(components?.queryItems?.first?.name == "filename")
        #expect(components?.queryItems?.first?.value == name)
    }

    @Test func failedFetchIsNotRetried() async {
        let fake = FakeTransport()
        var asks = 0
        let printer = await printerWithMetadata(fake) { url, _ in
            guard url.path.hasSuffix("/server/files/metadata") else { return nil }
            asks += 1
            return nil
        }
        pushPrintStats(fake, ["state": "printing", "filename": "part.gcode"])
        await waitUntil { asks == 1 }
        pushPrintStats(fake, ["print_duration": 120.0])
        pushPrintStats(fake, ["print_duration": 180.0])
        try? await Task.sleep(for: .milliseconds(50))
        #expect(asks == 1)
        #expect(printer.printFile == nil)
    }

    @Test func newFilenameRefetchesAndClears() async {
        let fake = FakeTransport()
        var asked: [String] = []
        let printer = await printerWithMetadata(fake) { url, _ in
            guard url.path.hasSuffix("/server/files/metadata") else { return nil }
            asked.append(url.absoluteString)
            return PrintTimeEstimateTests.metadataFixture
        }
        pushPrintStats(fake, ["state": "printing", "filename": "first.gcode"])
        await waitUntil { printer.printFile != nil }
        #expect(printer.printFile == PrintTimeEstimateTests.liveFile)
        pushPrintStats(fake, ["filename": "second.gcode"])
        #expect(printer.printFile == nil)
        await waitUntil { asked.count == 2 && printer.printFile != nil }
        #expect(asked.count == 2)
        #expect(asked.last?.hasSuffix("filename=second.gcode") == true)
        #expect(printer.printFile == PrintTimeEstimateTests.liveFile)
    }

    @Test func jobEndClearsEstimate() async {
        let fake = FakeTransport()
        let printer = await printerWithMetadata(fake) { url, _ in
            url.path.hasSuffix("/server/files/metadata") ? PrintTimeEstimateTests.metadataFixture : nil
        }
        pushPrintStats(fake, ["state": "printing", "filename": "part.gcode"])
        await waitUntil { printer.printFile != nil }
        #expect(printer.printFile == PrintTimeEstimateTests.liveFile)
        pushPrintStats(fake, ["state": "standby"])
        #expect(printer.printFile == nil)
    }

    @Test func closingDuringARefreshNeverWritesCredentials() async {
        let fake = FakeTransport()
        let saved = SavedPrinter.fixture(address: "http://10.0.0.8")
        fake.failures["server.connection.identify"] = MoonrakerError.unauthorized("expired")
        fake.replies["access.refresh_jwt"] = ["token": "fresh"]
        fake.holdsMethods = ["access.refresh_jwt"]
        let stored = PrinterCredentials(address: saved.address, token: "old", refreshToken: "r").encoded
        var writes = 0
        let printer = PrinterService(
            printer: saved, defaults: UserDefaults(suiteName: UUID().uuidString)!, makeTransport: { _ in fake },
            fetchText: { _, _ in nil }, readCredentials: { stored }, writeCredentials: { _ in writes += 1; return true }, pause: {}
        )
        let connecting = Task { await printer.connect() }
        for _ in 0..<500 where !fake.heldCalls { try? await Task.sleep(for: .milliseconds(10)) }
        #expect(fake.heldCalls)
        printer.close()
        fake.releaseScripts()
        await connecting.value
        #expect(writes == 0)
        #expect(printer.connection != .online)
        #expect(fake.closed)
    }

    @Test func closingDuringAConnectNeverGoesOnline() async {
        let fake = FakeTransport()
        fake.replies["printer.info"] = ["software_version": "2.0.0-paxx12-24"]
        fake.replies["printer.objects.subscribe"] = ["status": ["print_task_config": [String: Any]()]]
        fake.holdsMethods = ["printer.objects.subscribe"]
        let printer = PrinterService(
            printer: .fixture(address: "http://10.0.0.8"), defaults: UserDefaults(suiteName: UUID().uuidString)!,
            makeTransport: { _ in fake }, fetchText: { _, _ in nil }, readCredentials: { nil }, writeCredentials: { _ in true }, pause: {}
        )
        let connecting = Task { await printer.connect() }
        for _ in 0..<500 where !fake.heldCalls { try? await Task.sleep(for: .milliseconds(10)) }
        printer.close()
        fake.releaseScripts()
        await connecting.value
        #expect(printer.connection != .online)
        #expect(fake.closed)
    }

    @Test func aSupersededConnectDoesNotGoOnline() async {
        let first = FakeTransport()
        let second = FakeTransport()
        for fake in [first, second] {
            fake.replies["printer.info"] = ["software_version": "2.0.0-paxx12-24"]
            fake.replies["printer.objects.subscribe"] = ["status": ["print_task_config": [String: Any]()]]
        }
        first.holdsMethods = ["printer.objects.subscribe"]
        var transports = [first, second]
        let printer = PrinterService(
            printer: .fixture(address: "http://10.0.0.8"), defaults: UserDefaults(suiteName: UUID().uuidString)!,
            makeTransport: { _ in transports.removeFirst() }, fetchText: { _, _ in nil }, readCredentials: { nil },
            writeCredentials: { _ in true }, pause: {}
        )
        let older = Task { await printer.connect() }
        for _ in 0..<500 where !first.heldCalls { try? await Task.sleep(for: .milliseconds(10)) }
        await printer.connect()
        #expect(printer.connection == .online)
        first.releaseScripts()
        await older.value
        #expect(first.closed)
        #expect(printer.connection == .online)
    }
}
