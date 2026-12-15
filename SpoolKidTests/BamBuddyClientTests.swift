//
//  BamBuddyClientTests.swift
//  SpoolKidTests
//
//  Purpose: The BamBuddy REST client and the Connect check, driven against
//  StubURLProtocol (host spoolkid-stub.invalid) with the recorded replies in
//  BamBuddyFixtures. Nothing reaches the network.
//
//  An extension of `ServerWebPageWiringTests` so these share its
//  serialization: `StubURLProtocol.handler` is one global.
//

import Foundation
import Testing
@testable import SpoolKid

/// Fixtures and helpers. Nonisolated so the @Sendable stub closures can use them.
nonisolated private enum BamBuddyStub {
    static let address = StubURLProtocol.baseUrl

    static func client(key: String = "bb_test") -> BamBuddyClient {
        BamBuddyClient(address: address, apiKey: key, session: StubURLProtocol.session())
    }

    static func json(_ body: String, status: Int = 200) -> StubURLProtocol.Reply {
        .init(status: status, contentType: "application/json", body: body)
    }

    static func html(_ status: Int) -> StubURLProtocol.Reply {
        .init(status: status, contentType: "text/html; charset=utf-8", body: "<!doctype html><html><body>Login</body></html>")
    }

    /// Answers every request with `reply` and records the requests.
    static func always(_ reply: StubURLProtocol.Reply) -> BamBuddyRequestLog {
        let log = BamBuddyRequestLog()
        StubURLProtocol.handler = { request in
            log.record(request)
            return reply
        }
        return log
    }

    /// Answers by the exact request URL: each key is a path under the stub address, so a
    /// URL with or without its trailing slash is a different request. Anything else answers 404.
    static func route(_ replies: [String: StubURLProtocol.Reply]) -> BamBuddyRequestLog {
        let log = BamBuddyRequestLog()
        StubURLProtocol.handler = { request in
            log.record(request)
            let url = request.url?.absoluteString ?? ""
            return replies.first { address + $0.key == url }?.value ?? json(#"{"detail":"no route"}"#, status: 404)
        }
        return log
    }

    /// The BamBuddyError an operation throws, or nil when it succeeds or throws something else.
    static func failure<T>(_ operation: () async throws -> T) async -> BamBuddyError? {
        do {
            _ = try await operation()
            Issue.record("expected a BamBuddyError, got success")
            return nil
        } catch let error as BamBuddyError {
            return error
        } catch {
            Issue.record("expected a BamBuddyError, got \(error)")
            return nil
        }
    }
}

/// Keeps what the stub saw. URLProtocol delivers a request body as a stream, so it is read here.
nonisolated private final class BamBuddyRequestLog: @unchecked Sendable {
    struct Entry: Sendable {
        let method: String?
        let url: String
        let path: String
        let apiKey: String?
        let body: String
    }

    private let lock = NSLock()
    private var stored: [Entry] = []

    func record(_ request: URLRequest) {
        let entry = Entry(
            method: request.httpMethod,
            url: request.url?.absoluteString ?? "",
            path: request.url?.path ?? "",
            apiKey: request.value(forHTTPHeaderField: "X-API-Key"),
            body: Self.body(of: request)
        )
        lock.withLock { stored.append(entry) }
    }

    var entries: [Entry] { lock.withLock { stored } }

    private static func body(of request: URLRequest) -> String {
        if let data = request.httpBody { return String(decoding: data, as: UTF8.self) }
        guard let stream = request.httpBodyStream else { return "" }
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 1024)
        while stream.hasBytesAvailable {
            let read = stream.read(&buffer, maxLength: buffer.count)
            guard read > 0 else { break }
            data.append(buffer, count: read)
        }
        return String(decoding: data, as: UTF8.self)
    }
}

extension ServerWebPageWiringTests {
    /// Nested so it inherits `ServerWebPageWiringTests`' serialization: `StubURLProtocol.handler` is one global.
    @Suite struct BamBuddyClientTests {

        @Test func bamBuddySendsTheKeyToEveryPath() async throws {
            let log = BamBuddyStub.route([
                "/api/v1/updates/version": BamBuddyStub.json(BamBuddyFixtures.version),
                "/api/v1/printers/": BamBuddyStub.json(BamBuddyFixtures.printers),
                "/api/v1/printers/2/status": BamBuddyStub.json(BamBuddyFixtures.statusIdle),
                "/api/v1/spoolman/status": BamBuddyStub.json(BamBuddyFixtures.spoolmanStatus),
                "/api/v1/spoolman/inventory/spools/48": BamBuddyStub.json(BamBuddyFixtures.spool),
                "/api/v1/spoolman/inventory/slot-assignments/all": BamBuddyStub.json(BamBuddyFixtures.assignments),
                "/api/v1/spoolman/inventory/slot-assignments": BamBuddyStub.json(BamBuddyFixtures.spool),
            ])
            let client = BamBuddyStub.client(key: "bb_test")

            _ = try await client.version()
            _ = try await client.printers()
            _ = try await client.status(printerID: 2)
            _ = try await client.spoolmanStatus()
            _ = try await client.spool(id: 48)
            _ = try await client.assignments()
            try await client.assign(spoolID: 48, printerID: 2, slot: BambuSlot(ams: 0, tray: 1))

            #expect(log.entries.count == 7)
            #expect(log.entries.allSatisfy { $0.apiKey == "bb_test" })
            #expect(log.entries.allSatisfy { $0.url.hasPrefix(BamBuddyStub.address + "/api/v1/") })
        }

        @Test func assignBodyIsTheMountRequest() async throws {
            let log = BamBuddyStub.always(BamBuddyStub.json(BamBuddyFixtures.spool))
            let client = BamBuddyStub.client()

            try await client.assign(spoolID: 48, printerID: 2, slot: BambuSlot(ams: 0, tray: 1))
            let regular = try #require(log.entries.last)
            #expect(regular.method == "POST")
            #expect(regular.path == "/api/v1/spoolman/inventory/slot-assignments")
            let regularObject = try #require(JSONSerialization.jsonObject(with: Data(regular.body.utf8)) as? [String: Any])
            #expect(Set(regularObject.keys) == ["spoolman_spool_id", "printer_id", "ams_id", "tray_id", "move"])
            #expect(regularObject["spoolman_spool_id"] as? Int == 48)
            #expect(regularObject["printer_id"] as? Int == 2)
            #expect(regularObject["ams_id"] as? Int == 0)
            #expect(regularObject["tray_id"] as? Int == 1)
            #expect(regularObject["move"] as? Bool == true)

            try await client.assign(spoolID: 48, printerID: 2, slot: .external)
            let external = try #require(log.entries.last)
            let externalObject = try #require(JSONSerialization.jsonObject(with: Data(external.body.utf8)) as? [String: Any])
            #expect(externalObject["ams_id"] as? Int == 255)
            #expect(externalObject["tray_id"] as? Int == 0)
            #expect(externalObject["move"] as? Bool == true)
        }

        @Test func spoolDecodesCreatedAt() async throws {
            _ = BamBuddyStub.always(BamBuddyStub.json(BamBuddyFixtures.spool))
            let spool = try await BamBuddyStub.client().spool(id: 48)
            #expect(spool.id == 48)
            #expect(spool.createdAt != nil)
        }

        /// The query string the stub recorded for a request ("" when there is none).
        private static func query(of entry: BamBuddyRequestLog.Entry) -> String {
            URLComponents(string: entry.url)?.percentEncodedQuery ?? ""
        }

        @Test func loadSendsTrayIDOnly() async throws {
            let log = BamBuddyStub.always(BamBuddyStub.json("{}"))
            try await BamBuddyStub.client().load(printerID: 2, trayID: 6)
            let entry = try #require(log.entries.last)
            #expect(entry.method == "POST")
            #expect(entry.path == "/api/v1/printers/2/ams/load")
            #expect(Self.query(of: entry) == "tray_id=6")
            #expect(entry.body.isEmpty)
        }

        @Test func unloadSendsNoTrayID() async throws {
            let log = BamBuddyStub.always(BamBuddyStub.json("{}"))
            try await BamBuddyStub.client().unload(printerID: 2)
            let entry = try #require(log.entries.last)
            #expect(entry.method == "POST")
            #expect(entry.path == "/api/v1/printers/2/ams/unload")
            #expect(Self.query(of: entry).isEmpty)
            #expect(entry.body.isEmpty)
        }

        @Test func rereadSlotPostsToTheSlotRefresh() async throws {
            let log = BamBuddyStub.always(BamBuddyStub.json("{}"))
            try await BamBuddyStub.client().rereadSlot(printerID: 2, ams: 0, slot: 1)
            let entry = try #require(log.entries.last)
            #expect(entry.method == "POST")
            #expect(entry.path == "/api/v1/printers/2/ams/0/slot/1/refresh")
            #expect(Self.query(of: entry).isEmpty)
            #expect(entry.body.isEmpty)
        }

        @Test func refreshStatusPostsToRefreshStatus() async throws {
            let log = BamBuddyStub.always(BamBuddyStub.json("{}"))
            try await BamBuddyStub.client().refreshStatus(printerID: 2)
            let entry = try #require(log.entries.last)
            #expect(entry.method == "POST")
            #expect(entry.path == "/api/v1/printers/2/refresh-status")
            #expect(Self.query(of: entry).isEmpty)
            #expect(entry.body.isEmpty)
        }

        @Test func startDryingSendsNoFilamentOrRotate() async throws {
            let log = BamBuddyStub.always(BamBuddyStub.json("{}"))
            try await BamBuddyStub.client().startDrying(printerID: 2, ams: 0, tempC: 55, hours: 6)
            let entry = try #require(log.entries.last)
            #expect(entry.method == "POST")
            #expect(entry.path == "/api/v1/printers/2/drying/start")
            #expect(Self.query(of: entry) == "ams_id=0&temp=55&duration=6")
            #expect(entry.body.isEmpty)
        }

        @Test func stopDryingSendsTheUnit() async throws {
            let log = BamBuddyStub.always(BamBuddyStub.json("{}"))
            try await BamBuddyStub.client().stopDrying(printerID: 2, ams: 0)
            let entry = try #require(log.entries.last)
            #expect(entry.method == "POST")
            #expect(entry.path == "/api/v1/printers/2/drying/stop")
            #expect(Self.query(of: entry) == "ams_id=0")
            #expect(entry.body.isEmpty)
        }

        @Test func removeAssignmentDeletesTheSpoolsSlot() async throws {
            let log = BamBuddyStub.always(BamBuddyStub.json("{}"))
            try await BamBuddyStub.client().removeAssignment(spoolID: 48)
            let entry = try #require(log.entries.last)
            #expect(entry.method == "DELETE")
            #expect(entry.path == "/api/v1/spoolman/inventory/slot-assignments/48")
            #expect(Self.query(of: entry).isEmpty)
            #expect(entry.body.isEmpty)
        }

        @Test func commandForbiddenMapsTo403() async throws {
            _ = BamBuddyStub.always(BamBuddyStub.json(#"{"detail":"Missing scope: printers:control"}"#, status: 403))
            let forbidden = await BamBuddyStub.failure { try await BamBuddyStub.client().load(printerID: 2, trayID: 6) }
            #expect(forbidden == .forbidden("Missing scope: printers:control"))
        }

        @Test func statusMapping() async throws {
            let client = BamBuddyStub.client()

            _ = BamBuddyStub.always(BamBuddyStub.json(#"{"detail":"Invalid API key"}"#, status: 401))
            let unauthorized = await BamBuddyStub.failure { try await client.printers() }
            #expect(unauthorized == .keyRefused)

            _ = BamBuddyStub.always(BamBuddyStub.json(#"{"detail":"x"}"#, status: 403))
            let forbidden = await BamBuddyStub.failure { try await client.printers() }
            #expect(forbidden == .forbidden("x"))

            _ = BamBuddyStub.always(BamBuddyStub.json(#"{"detail":"Spool not found in Spoolman"}"#, status: 404))
            let notFound = await BamBuddyStub.failure { try await client.spool(id: 48) }
            #expect(notFound == .notFound("Spool not found in Spoolman"))

            _ = BamBuddyStub.always(BamBuddyStub.json(#"{"detail":"Bad input"}"#, status: 422))
            let refused = await BamBuddyStub.failure { try await client.printers() }
            #expect(refused == .refused(status: 422, detail: "Bad input"))

            _ = BamBuddyStub.always(BamBuddyStub.json("this is not json"))
            let garbage = await BamBuddyStub.failure { try await client.printers() }
            #expect(garbage == .badReply)

            StubURLProtocol.handler = nil
            let unreachable = await BamBuddyStub.failure { try await client.printers() }
            #expect(unreachable == .unreachable)
        }

        @Test func webPageIsNotBamBuddy() async throws {
            let client = BamBuddyStub.client()

            _ = BamBuddyStub.always(BamBuddyStub.html(200))
            let ok = await BamBuddyStub.failure { try await client.version() }
            #expect(ok == .notBamBuddy)

            _ = BamBuddyStub.always(BamBuddyStub.html(502))
            let badGateway = await BamBuddyStub.failure { try await client.version() }
            #expect(badGateway == .notBamBuddy)

            _ = BamBuddyStub.always(BamBuddyStub.html(404))
            let notFound = await BamBuddyStub.failure { try await client.version() }
            #expect(notFound == .notBamBuddy)
        }

        @Test func versionGate() {
            #expect(BamBuddyConnect.isSupported("1.3.2"))
            #expect(BamBuddyConnect.isSupported("1.4.0"))
            #expect(BamBuddyConnect.isSupported("1.10.0"))
            #expect(!BamBuddyConnect.isSupported("1.3.1"))
            #expect(!BamBuddyConnect.isSupported("1.2.9"))
            #expect(!BamBuddyConnect.isSupported("garbage"))
        }

        @Test func versionGateReadsTheLeadingDigitsOfEachPart() {
            #expect(BamBuddyConnect.isSupported("1.3.2-rc1"))
            #expect(BamBuddyConnect.isSupported("1.4.0-beta"))
            #expect(BamBuddyConnect.isSupported("1.3.2+build5"))
            #expect(!BamBuddyConnect.isSupported("1.3.1-rc1"))
            #expect(!BamBuddyConnect.isSupported("beta"))
            #expect(!BamBuddyConnect.isSupported("1.x.2"))
            #expect(!BamBuddyConnect.isSupported(""))
        }

        @Test func connectStopsAtFirstFailure() async throws {
            let tooOld = BamBuddyStub.route([
                "/api/v1/updates/version": BamBuddyStub.json(#"{"version": "1.3.1", "repo": "maziggy/bambuddy"}"#),
                "/api/v1/printers/": BamBuddyStub.json(BamBuddyFixtures.printers),
            ])
            let oldResult = await BamBuddyConnect.check(BamBuddyStub.client())
            #expect(oldResult == .failure(.tooOld("1.3.1")))
            #expect(!tooOld.entries.contains { $0.path.hasPrefix("/api/v1/printers") })

            _ = BamBuddyStub.route([
                "/api/v1/updates/version": BamBuddyStub.json(BamBuddyFixtures.version),
                "/api/v1/printers/": BamBuddyStub.json("[]"),
            ])
            let empty = await BamBuddyConnect.check(BamBuddyStub.client())
            #expect(empty == .failure(.noPrinters))

            _ = BamBuddyStub.route([
                "/api/v1/updates/version": BamBuddyStub.json(BamBuddyFixtures.version),
                "/api/v1/printers/": BamBuddyStub.json(BamBuddyFixtures.printers),
            ])
            let good = await BamBuddyConnect.check(BamBuddyStub.client())
            guard case .success(let printers) = good else {
                Issue.record("expected the printer list, got \(good)")
                return
            }
            #expect(printers.map(\.name) == ["FakeX1C"])

            _ = BamBuddyStub.always(BamBuddyStub.json(#"{"detail":"Invalid API key"}"#, status: 401))
            let refused = await BamBuddyConnect.check(BamBuddyStub.client())
            #expect(refused == .failure(.error(.keyRefused)))
        }

        @Test @MainActor func registryConnectUsesTrimmedAddressAndKey() async throws {
            let log = BamBuddyStub.route([
                "/api/v1/updates/version": BamBuddyStub.json(BamBuddyFixtures.version),
                "/api/v1/printers/": BamBuddyStub.json(BamBuddyFixtures.printers),
            ])
            let suite = "BamBuddyConnectSeam-\(UUID().uuidString)"
            let defaults = try #require(UserDefaults(suiteName: suite))
            defer { defaults.removePersistentDomain(forName: suite) }
            let keychain = PrinterKeychain(read: { _ in nil }, save: { _, _ in true }, delete: { _ in true })
            let registry = PrinterRegistry(defaults: defaults, keychain: keychain, makeBambuddyClient: { address, key in
                BamBuddyClient(address: address, apiKey: key, session: StubURLProtocol.session())
            })

            let result = await registry.connectBambuddy(address: "  \(BamBuddyStub.address) ", apiKey: " bb_typed\n")
            guard case .success(let printers) = result else {
                Issue.record("expected the printer list, got \(result)")
                return
            }
            #expect(printers.map(\.name) == ["FakeX1C"])
            #expect(log.entries.allSatisfy { $0.apiKey == "bb_typed" })

            _ = BamBuddyStub.always(BamBuddyStub.json(#"{"detail":"Invalid API key"}"#, status: 401))
            let refused = await registry.connectBambuddy(address: BamBuddyStub.address, apiKey: "bb_wrong")
            #expect(refused == .failure(.error(.keyRefused)))
        }

        /// A registry holding one saved Bambu printer (key "bb_stored"), talking to the stub.
        @MainActor private static func registryWithSavedPrinter() throws -> (PrinterRegistry, UUID, () -> Void) {
            let suite = "BamBuddyConnectSaved-\(UUID().uuidString)"
            let defaults = try #require(UserDefaults(suiteName: suite))
            final class Vault: @unchecked Sendable { var items: [String: String] = [:] }
            let vault = Vault()
            let keychain = PrinterKeychain(
                read: { vault.items[$0] },
                save: { vault.items[$0] = $1; return true },
                delete: { vault.items[$0] = nil; return true })
            let registry = PrinterRegistry(defaults: defaults, keychain: keychain, makeBambuddyClient: { address, key in
                BamBuddyClient(address: address, apiKey: key, session: StubURLProtocol.session())
            })
            let decoder = JSONDecoder()
            decoder.keyDecodingStrategy = .convertFromSnakeCase
            let found = try decoder.decode([BamBuddyPrinterSummary].self, from: Data(BamBuddyFixtures.printers.utf8))
            let added = registry.addBambuddy(name: "", address: BamBuddyStub.address, apiKey: "bb_stored", printer: found[0])
            guard case .added(let id) = added else {
                Issue.record("could not save the printer: \(added)")
                throw CancellationError()
            }
            return (registry, id, { defaults.removePersistentDomain(forName: suite) })
        }

        @Test @MainActor func savedPrinterCheckUsesStoredKey() async throws {
            let (registry, id, cleanup) = try Self.registryWithSavedPrinter()
            defer { cleanup() }
            let log = BamBuddyStub.route([
                "/api/v1/updates/version": BamBuddyStub.json(BamBuddyFixtures.version),
                "/api/v1/printers/": BamBuddyStub.json(BamBuddyFixtures.printers),
            ])
            let result = await registry.connectBambuddy(printerID: id, address: BamBuddyStub.address)
            if case .failure(let failure) = result { Issue.record("expected success, got \(failure)") }
            #expect(!log.entries.isEmpty && log.entries.allSatisfy { $0.apiKey == "bb_stored" })

            let typed = await registry.connectBambuddy(printerID: id, address: BamBuddyStub.address, apiKey: "bb_new")
            if case .failure = typed { Issue.record("expected success with a typed key") }
            #expect(log.entries.last?.apiKey == "bb_new")
        }

        @Test @MainActor func savedPrinterCheckFailures() async throws {
            let (registry, id, cleanup) = try Self.registryWithSavedPrinter()
            defer { cleanup() }

            _ = BamBuddyStub.always(BamBuddyStub.json(#"{"detail":"Invalid API key"}"#, status: 401))
            let refused = await registry.connectBambuddy(printerID: id, address: BamBuddyStub.address)
            #expect(refused == .failure(.error(.keyRefused)))

            // The server answers but lists another printer: the saved one is gone.
            let other = BamBuddyFixtures.printers.replacingOccurrences(of: "00M00A391800001", with: "OTHERSERIAL")
            _ = BamBuddyStub.route([
                "/api/v1/updates/version": BamBuddyStub.json(BamBuddyFixtures.version),
                "/api/v1/printers/": BamBuddyStub.json(other),
            ])
            let gone = await registry.connectBambuddy(printerID: id, address: BamBuddyStub.address)
            #expect(gone == .failure(.printerGone))

            // A printer that is not saved never reaches the network.
            let log = BamBuddyStub.always(BamBuddyStub.json(BamBuddyFixtures.printers))
            let missing = await registry.connectBambuddy(printerID: UUID(), address: BamBuddyStub.address)
            #expect(missing == .failure(.printerGone))
            #expect(log.entries.isEmpty)
        }
    }
}
