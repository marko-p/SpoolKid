//
//  BamBuddyServiceTests.swift
//  SpoolKidTests
//
//  BamBuddyClient's requests and error mapping, and BamBuddyService's connect
//  and Mount (assign, then read the slot back), against a fake BamBuddy that
//  answers through the client's transport closure — no network, no shared
//  URLProtocol stub.
//

import Foundation
import Testing
@testable import SpoolKid

/// A scripted BamBuddy. Routes by method and path; records every request.
nonisolated final class FakeBamBuddy: @unchecked Sendable {
    struct Reply {
        var status = 200
        var contentType = "application/json"
        var body = "{}"
    }

    private let lock = NSLock()
    private var routes: [String: [Reply]] = [:]
    private(set) var requests: [URLRequest] = []

    /// Queues replies for "GET /api/v1/…"; the last one repeats.
    func on(_ route: String, _ replies: Reply...) {
        lock.withLock { routes[route] = replies }
    }

    func requests(to route: String) -> [URLRequest] {
        lock.withLock { requests.filter { Self.route(of: $0) == route } }
    }

    private static func route(of request: URLRequest) -> String {
        "\(request.httpMethod ?? "GET") \(request.url?.path(percentEncoded: false) ?? "")"
    }

    var send: BamBuddyClient.Send {
        { [self] request in
            let reply: Reply? = lock.withLock {
                requests.append(request)
                let key = Self.route(of: request)
                guard var queue = routes[key], !queue.isEmpty else { return nil }
                let next = queue.removeFirst()
                if !queue.isEmpty { routes[key] = queue }
                return next
            }
            guard let reply else { throw URLError(.cannotConnectToHost) }
            let response = HTTPURLResponse(
                url: request.url!, statusCode: reply.status, httpVersion: "HTTP/1.1",
                headerFields: ["Content-Type": reply.contentType])!
            return (Data(reply.body.utf8), response)
        }
    }

    static func json(_ body: String, status: Int = 200) -> Reply { Reply(status: status, body: body) }

    /// A BamBuddy that connects: new enough, Spoolman on, one printer.
    func healthy(printers: String = #"[{"id": 3, "name": "P1S"}]"#, status: String = BamBuddyModelsTests.statusJSON) {
        on("GET /api/v1/updates/version", Self.json(#"{"version": "1.3.2", "repo": "maziggy/bambuddy"}"#))
        on("GET /api/v1/spoolman/status", Self.json(#"{"enabled": true, "connected": true, "url": "http://spoolman:7912"}"#))
        on("GET /api/v1/printers/", Self.json(printers))
        on("GET /api/v1/printers/3/status", Self.json(status))
    }
}

struct BamBuddyClientTests {
    private let base = "http://bambuddy.invalid:8000"

    @Test func sendsTheAPIKeyHeaderOnlyWhenAKeyIsSet() async throws {
        let fake = FakeBamBuddy()
        fake.healthy()
        _ = try await BamBuddyClient(baseURL: base, apiKey: " bb_secret ", send: fake.send).spoolmanStatus()
        _ = try await BamBuddyClient(baseURL: base, apiKey: "", send: fake.send).spoolmanStatus()
        let sent = fake.requests(to: "GET /api/v1/spoolman/status")
        #expect(sent.count == 2)
        #expect(sent[0].value(forHTTPHeaderField: "X-API-Key") == "bb_secret")
        #expect(sent[1].value(forHTTPHeaderField: "X-API-Key") == nil)
        #expect(sent[0].url?.absoluteString == "\(base)/api/v1/spoolman/status")
    }

    @Test func assignPostsTheSlotWithMove() async throws {
        let fake = FakeBamBuddy()
        fake.on("POST /api/v1/spoolman/inventory/slot-assignments", FakeBamBuddy.json(#"{"id": 42}"#))
        let client = BamBuddyClient(baseURL: base, apiKey: "bb_x", send: fake.send)
        try await client.assign(spoolmanSpoolId: 42, to: BambuSlot(printerId: 3, amsId: 255, trayId: 0))

        let request = try #require(fake.requests(to: "POST /api/v1/spoolman/inventory/slot-assignments").first)
        #expect(request.value(forHTTPHeaderField: "Content-Type") == "application/json")
        let body = try #require(request.httpBody)
        let object = try #require(try JSONSerialization.jsonObject(with: body) as? [String: Any])
        #expect(object["spoolman_spool_id"] as? Int == 42)
        #expect(object["printer_id"] as? Int == 3)
        #expect(object["ams_id"] as? Int == 255)
        #expect(object["tray_id"] as? Int == 0)
        #expect(object["move"] as? Bool == true)
    }

    @Test func mapsErrors() async {
        let fake = FakeBamBuddy()
        let client = BamBuddyClient(baseURL: base, apiKey: nil, send: fake.send)

        fake.on("GET /api/v1/spoolman/status", FakeBamBuddy.json(#"{"detail": "Not authenticated"}"#, status: 401))
        await #expect(throws: BamBuddyError.unauthorized) { try await client.spoolmanStatus() }

        fake.on("GET /api/v1/spoolman/status", FakeBamBuddy.json(#"{"detail": "Printer not found"}"#, status: 404))
        await #expect(throws: BamBuddyError.http(status: 404, detail: "Printer not found")) { try await client.spoolmanStatus() }

        fake.on("GET /api/v1/spoolman/status", FakeBamBuddy.json(#"{"detail": [{"msg": "ams_id must be 0-7"}, {"msg": "bad tray"}]}"#, status: 422))
        await #expect(throws: BamBuddyError.http(status: 422, detail: "ams_id must be 0-7; bad tray")) { try await client.spoolmanStatus() }

        fake.on("GET /api/v1/spoolman/status", .init(status: 200, contentType: "text/html", body: "<html></html>"))
        await #expect(throws: BamBuddyError.webPage) { try await client.spoolmanStatus() }

        fake.on("GET /api/v1/spoolman/status", FakeBamBuddy.json(#"{"unexpected": 1}"#))
        await #expect(throws: BamBuddyError.badResponse) { try await client.spoolmanStatus() }

        // No route: the transport throws, as an unreachable host does.
        await #expect(throws: BamBuddyError.self) { try await client.printers() }
    }

    @Test func refusesAnUnusableAddress() async {
        let client = BamBuddyClient(baseURL: "not a url", apiKey: nil, send: FakeBamBuddy().send)
        await #expect(throws: BamBuddyError.invalidAddress) { try await client.version() }
    }
}

@MainActor
struct BamBuddyServiceTests {
    private func makeService(_ fake: FakeBamBuddy, attempts: Int = 3) -> (BamBuddyService, UserDefaults) {
        let defaults = UserDefaults(suiteName: UUID().uuidString)!
        defaults.set("http://bambuddy.invalid:8000", forKey: AppConfig.bamBuddyURLKey)
        var key: String? = "bb_test"
        let service = BamBuddyService(
            defaults: defaults, send: fake.send,
            readAPIKey: { key }, writeAPIKey: { key = $0 },
            pause: { _ in }, readBackAttempts: attempts)
        return (service, defaults)
    }

    @Test func connectsAndPicksTheOnlyPrinter() async {
        let fake = FakeBamBuddy()
        fake.healthy()
        let (service, defaults) = makeService(fake)
        await service.connect()
        #expect(service.connection == .online)
        #expect(service.version == "1.3.2")
        #expect(service.selectedPrinterId == 3)
        #expect(defaults.integer(forKey: AppConfig.bamBuddyPrinterIdKey) == 3)
        #expect(defaults.string(forKey: AppConfig.bamBuddyPrinterNameKey) == "P1S")
        #expect(service.status?.ams.count == 3)
        #expect(service.spoolmanURL == "http://spoolman:7912")
    }

    @Test func leavesTheChoiceOpenWithSeveralPrinters() async {
        let fake = FakeBamBuddy()
        fake.healthy(printers: #"[{"id": 3, "name": "P1S"}, {"id": 4, "name": "X1C"}]"#)
        let (service, _) = makeService(fake)
        await service.connect()
        #expect(service.connection == .online)
        #expect(service.selectedPrinterId == nil)
        #expect(service.status == nil)
    }

    @Test func refusesAnOldBamBuddy() async {
        let fake = FakeBamBuddy()
        fake.healthy()
        fake.on("GET /api/v1/updates/version", FakeBamBuddy.json(#"{"version": "1.2.5.7"}"#))
        let (service, _) = makeService(fake)
        await service.connect()
        guard case .offline(let reason) = service.connection else { Issue.record("expected offline"); return }
        #expect(reason.contains("1.2.5.7"))
        #expect(fake.requests(to: "GET /api/v1/spoolman/status").isEmpty)
    }

    @Test func refusesBamBuddyOutsideSpoolmanMode() async {
        let fake = FakeBamBuddy()
        fake.healthy()
        fake.on("GET /api/v1/spoolman/status", FakeBamBuddy.json(#"{"enabled": false, "connected": false, "url": null}"#))
        let (service, _) = makeService(fake)
        await service.connect()
        guard case .offline(let reason) = service.connection else { Issue.record("expected offline"); return }
        #expect(reason.contains("Spoolman"))
        #expect(fake.requests(to: "GET /api/v1/printers/").isEmpty)
    }

    @Test func reportsARejectedKey() async {
        let fake = FakeBamBuddy()
        fake.healthy()
        fake.on("GET /api/v1/spoolman/status", FakeBamBuddy.json(#"{"detail": "Invalid API key"}"#, status: 401))
        let (service, _) = makeService(fake)
        await service.connect()
        #expect(service.connection == .offline(BamBuddyError.unauthorized.localizedDescription))
    }

    @Test func notConfiguredWithoutAnAddress() async {
        let fake = FakeBamBuddy()
        let (service, defaults) = makeService(fake)
        defaults.removeObject(forKey: AppConfig.bamBuddyURLKey)
        await service.connect()
        #expect(service.connection == .notConfigured)
        #expect(fake.requests.isEmpty)
    }

    @Test func removeForgetsEverything() async {
        let fake = FakeBamBuddy()
        fake.healthy()
        let (service, defaults) = makeService(fake)
        await service.connect()
        service.remove()
        #expect(service.connection == .notConfigured)
        #expect(!service.hasAPIKey)
        #expect(defaults.string(forKey: AppConfig.bamBuddyURLKey) == nil)
        #expect(defaults.object(forKey: AppConfig.bamBuddyPrinterIdKey) == nil)
    }

    // MARK: - Mount

    private static func status(connected: Bool = true, slot0: String) -> String {
        """
        {"connected": \(connected), "ams": [{"id": 0, "tray": [\(slot0), {"id": 1, "tray_type": ""}]}], "vt_tray": []}
        """
    }

    private let slot = BambuSlot(printerId: 3, amsId: 0, trayId: 0)

    @Test func mountConfirmsOnceTheSlotShowsTheSpool() async {
        let fake = FakeBamBuddy()
        fake.on("POST /api/v1/spoolman/inventory/slot-assignments", FakeBamBuddy.json("{}"))
        fake.on("GET /api/v1/printers/3/status",
                FakeBamBuddy.json(Self.status(slot0: #"{"id": 0, "tray_type": ""}"#)),
                FakeBamBuddy.json(Self.status(slot0: #"{"id": 0, "tray_type": "PLA", "tray_color": "FF6A13FF"}"#)))
        let (service, _) = makeService(fake)
        let outcome = await service.mount(spoolId: 9, at: slot, expectedMaterial: "PLA+", expectedColorHex: "#ff6a13")
        #expect(outcome == .confirmed)
        #expect(fake.requests(to: "GET /api/v1/printers/3/status").count == 2)
    }

    @Test func mountReportsAnOfflinePrinter() async {
        let fake = FakeBamBuddy()
        fake.on("POST /api/v1/spoolman/inventory/slot-assignments", FakeBamBuddy.json("{}"))
        fake.on("GET /api/v1/printers/3/status", FakeBamBuddy.json(Self.status(connected: false, slot0: #"{"id": 0}"#)))
        let (service, _) = makeService(fake)
        #expect(await service.mount(spoolId: 9, at: slot, expectedMaterial: "PLA", expectedColorHex: nil) == .savedPrinterOffline)
    }

    @Test func mountGivesUpWhenTheColourNeverMatches() async {
        let fake = FakeBamBuddy()
        fake.on("POST /api/v1/spoolman/inventory/slot-assignments", FakeBamBuddy.json("{}"))
        fake.on("GET /api/v1/printers/3/status", FakeBamBuddy.json(Self.status(slot0: #"{"id": 0, "tray_type": "PLA", "tray_color": "000000FF"}"#)))
        let (service, _) = makeService(fake, attempts: 3)
        #expect(await service.mount(spoolId: 9, at: slot, expectedMaterial: "PLA", expectedColorHex: "FFFFFF") == .savedNotConfirmed)
        #expect(fake.requests(to: "GET /api/v1/printers/3/status").count == 3)
    }

    @Test func mountFailsWhenBamBuddyRefuses() async {
        let fake = FakeBamBuddy()
        fake.on("POST /api/v1/spoolman/inventory/slot-assignments", FakeBamBuddy.json(#"{"detail": "Cannot assign an archived spool"}"#, status: 400))
        let (service, _) = makeService(fake)
        let outcome = await service.mount(spoolId: 9, at: slot, expectedMaterial: nil, expectedColorHex: nil)
        #expect(outcome == .failed(BamBuddyError.http(status: 400, detail: "Cannot assign an archived spool").localizedDescription))
        #expect(fake.requests(to: "GET /api/v1/printers/3/status").isEmpty)
    }

    @Test(arguments: [
        ("PLA", "FF6A13FF", "PLA+", "ff6a13", true),
        ("PETG", "000000FF", "PETG HF", nil, true),
        ("PLA", "000000FF", "PETG", nil, false),
        ("PLA", "000000FF", "PLA", "FFFFFF", false),
        ("", nil, nil, nil, false),
        ("TPU", nil, nil, nil, true)
    ] as [(String, String?, String?, String?, Bool)])
    func trayMatching(trayType: String, trayColor: String?, material: String?, colorHex: String?, matches: Bool) {
        let tray = BamBuddyTray(id: 0, trayType: trayType, trayColor: trayColor)
        #expect(BamBuddyService.shows(tray, material: material, colorHex: colorHex) == matches)
    }
}

/// BamBuddy and SpoolKid must read one Spoolman. Compared by looking up a
/// spool through BamBuddy, since one server answers to several addresses.
@MainActor
struct BamBuddySpoolmanMatchTests {
    private static let stamp = "2025-03-14T09:26:53.589793Z"
    private static let registered = FlexibleDateParser.date(from: stamp)!
    private let route = "GET /api/v1/spoolman/inventory/spools/12"

    private func service(_ fake: FakeBamBuddy) -> BamBuddyService {
        let defaults = UserDefaults(suiteName: UUID().uuidString)!
        defaults.set("http://bambuddy.invalid:8000", forKey: AppConfig.bamBuddyURLKey)
        return BamBuddyService(defaults: defaults, send: fake.send, readAPIKey: { nil }, writeAPIKey: { _ in },
                               pause: { _ in }, readBackAttempts: 1)
    }

    private func spool(createdAt: String) -> FakeBamBuddy.Reply {
        FakeBamBuddy.json(#"{"id": 12, "material": "PLA", "created_at": "\#(createdAt)"}"#)
    }

    @Test func theSameSpoolMeansTheSameSpoolman() async {
        let fake = FakeBamBuddy()
        fake.on(route, spool(createdAt: Self.stamp))
        #expect(await service(fake).spoolmanMatch(spoolId: 12, registered: Self.registered) == .same)
    }

    @Test func anotherSpoolUnderTheIdMeansAnotherSpoolman() async {
        let fake = FakeBamBuddy()
        fake.on(route, spool(createdAt: "2025-03-14T09:26:54.589793Z"))
        #expect(await service(fake).spoolmanMatch(spoolId: 12, registered: Self.registered) == .different)
    }

    @Test func aMissingSpoolMeansAnotherSpoolman() async {
        let fake = FakeBamBuddy()
        fake.on(route, FakeBamBuddy.json(#"{"detail": "Spool not found"}"#, status: 404))
        #expect(await service(fake).spoolmanMatch(spoolId: 12, registered: Self.registered) == .different)
    }

    @Test func noAnswerOrNoDateIsNotAMismatch() async {
        let fake = FakeBamBuddy()
        fake.on(route, FakeBamBuddy.json(#"{"detail": "Missing permission"}"#, status: 403))
        #expect(await service(fake).spoolmanMatch(spoolId: 12, registered: Self.registered) == .unknown)

        let undated = FakeBamBuddy()
        undated.on(route, FakeBamBuddy.json(#"{"id": 12, "created_at": null}"#))
        #expect(await service(undated).spoolmanMatch(spoolId: 12, registered: Self.registered) == .unknown)

        let unasked = FakeBamBuddy()
        #expect(await service(unasked).spoolmanMatch(spoolId: 12, registered: nil) == .unknown)
        #expect(unasked.requests.isEmpty)
    }

    @Test func mountRefusesASpoolBamBuddysSpoolmanDoesNotHave() async {
        let fake = FakeBamBuddy()
        fake.on(route, FakeBamBuddy.json(#"{"detail": "Spool not found"}"#, status: 404))
        fake.on("POST /api/v1/spoolman/inventory/slot-assignments", FakeBamBuddy.json("{}"))
        let outcome = await service(fake).mount(
            spoolId: 12, registered: Self.registered, at: BambuSlot(printerId: 3, amsId: 0, trayId: 0),
            expectedMaterial: "PLA", expectedColorHex: nil)
        #expect(outcome == .failed(BamBuddyService.differentSpoolmanReason))
        #expect(fake.requests(to: "POST /api/v1/spoolman/inventory/slot-assignments").isEmpty)
    }

    @Test func mountGoesAheadWhenTheSpoolmanMatches() async {
        let fake = FakeBamBuddy()
        fake.on(route, spool(createdAt: Self.stamp))
        fake.on("POST /api/v1/spoolman/inventory/slot-assignments", FakeBamBuddy.json("{}"))
        _ = await service(fake).mount(
            spoolId: 12, registered: Self.registered, at: BambuSlot(printerId: 3, amsId: 0, trayId: 0),
            expectedMaterial: "PLA", expectedColorHex: nil)
        #expect(fake.requests(to: "POST /api/v1/spoolman/inventory/slot-assignments").count == 1)
    }
}
