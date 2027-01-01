//
//  PrusaConnectTests.swift
//  SpoolKidTests
//
//  Purpose: The Prusa Connect Local client, the pure head / availability /
//  info-card mappings, the service's assign, move-first, read-back and
//  commands, against StubURLProtocol with replies recorded on the owner's
//  PCL rig (`PrusaFixture`). Nothing reaches the network.
//
//  The stubbed suites extend `ServerWebPageWiringTests` so they share its
//  serialization: `StubURLProtocol.handler` is one global.
//

import Foundation
import Testing
@testable import SpoolKid

/// A Prusa Connect server in memory: its assignment rows change with the writes it takes.
nonisolated final class PrusaStubServer: @unchecked Sendable {
    struct Entry: Sendable {
        let method: String
        let path: String
        let authorization: String?
        let body: String
    }

    enum WriteMode: Sendable {
        case apply
        /// Answers 200 and changes nothing: the read-back never sees it.
        case ignore
        case conflict
        case unprocessable
    }

    private let lock = NSLock()
    private var spools: [String: Int] = [:]
    private var versions: [String: Int] = [:]
    private var log: [Entry] = []
    var writeMode: WriteMode = .apply
    var deviceJSON = PrusaFixture.deviceXL
    var connectInstalled = true
    var commandReply = PrusaFixture.commandOK

    init(spools: [String: Int] = [:]) {
        self.spools = spools
    }

    var entries: [Entry] { lock.withLock { log } }
    func spool(at tool: String) -> Int { lock.withLock { spools[tool] ?? 0 } }

    func install() {
        StubURLProtocol.handler = { [self] request in handle(request) }
    }

    private func handle(_ request: URLRequest) -> StubURLProtocol.Reply {
        let path = request.url?.path ?? ""
        let method = request.httpMethod ?? "GET"
        let body = Self.body(of: request)
        lock.withLock { log.append(Entry(method: method, path: path, authorization: request.value(forHTTPHeaderField: "Authorization"), body: body)) }
        switch (method, path) {
        case ("GET", "/api/v1/health"): return Self.json(PrusaFixture.health)
        case ("GET", "/api/v1/devices"): return Self.json(PrusaFixture.devicesList)
        case ("GET", let p) where p.hasPrefix("/api/v1/devices/"): return Self.json(deviceJSON)
        case ("GET", "/api/v1/resources"): return Self.json(connectInstalled ? PrusaFixture.sinks : #"{"items":[]}"#)
        case ("GET", "/api/v1/cameras"): return Self.json(PrusaFixture.cameras)
        case ("GET", let p) where p.hasSuffix("/positions"):
            return Self.json(lock.withLock { PrusaFixture.positions(spools: spools, versions: versions) })
        case ("GET", let p) where p.hasSuffix("/spools"): return Self.json(PrusaFixture.spools)
        case ("POST", let p) where p.hasSuffix("/commands"): return Self.json(commandReply)
        case ("POST", let p) where p.hasSuffix("/positions"):
            switch writeMode {
            case .conflict: return Self.json(PrusaFixture.refusal(409), status: 409)
            case .unprocessable: return Self.json(PrusaFixture.refusal(422), status: 422)
            case .ignore: return Self.json(#"{"saved":true}"#)
            case .apply:
                guard let object = try? JSONSerialization.jsonObject(with: Data(body.utf8)) as? [String: Any],
                      let tool = object["tool"] as? String, let spool = object["spool_id"] as? Int else {
                    return Self.json(#"{"code":"bad"}"#, status: 400)
                }
                lock.withLock {
                    spools[tool] = spool
                    versions[tool] = (versions[tool] ?? 2) + 1
                }
                return Self.json(#"{"saved":true}"#)
            }
        default: return Self.json(#"{"code":"core/NOT_FOUND"}"#, status: 404)
        }
    }

    static func json(_ body: String, status: Int = 200) -> StubURLProtocol.Reply {
        .init(status: status, contentType: status < 300 ? "application/json" : "application/problem+json", body: body)
    }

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

nonisolated enum PrusaTestData {
    static func client(token: String = "pcl_test") -> PrusaConnectClient {
        PrusaConnectClient(address: StubURLProtocol.baseUrl, token: token, session: StubURLProtocol.session())
    }

    static func device(_ json: String = PrusaFixture.deviceXL) throws -> PCLDevice {
        try JSONDecoder().decode(PCLDevice.self, from: Data(json.utf8))
    }

    /// The three recorded spools, as SpoolKid's backend lists them.
    @MainActor static let backendSpools: [Spool] = [
        spool(4, "PLA Matte HS ROSY", "D3C1C0"),
        spool(5, "PLA Matte HS OFF-WHITE", "C9C2BC"),
        spool(6, "PLA Matte HS SAGE", "ADAFA4"),
    ]

    @MainActor static func spool(_ id: Int, _ name: String, _ color: String, material: String = "PLA", vendor: String = "AzureFilm") -> Spool {
        Spool(id: id, filament: Filament(id: id + 60, name: name, material: material, vendor: Vendor(id: 1, name: vendor), colorHex: color),
              remainingWeight: 1000, statusId: nil, externalId: nil, purchaseDate: nil)
    }

    static let printer = SavedPrinter(
        id: UUID(), name: "XL", address: StubURLProtocol.baseUrl, model: .prusa, aceFirstSide: .left, aceFillOrder: .acrossFirst,
        prusaConnect: PrusaConnectLink(deviceID: PrusaFixture.deviceID, serial: "SIMXL-0000", modelName: "XL", instanceID: "i"))
}

// MARK: - Pure mappings

@MainActor
struct PrusaHeadsTests {
    @Test func xlHasFiveHeadsWithThePrinterMaterials() throws {
        let heads = PrusaHeads.make(device: try PrusaTestData.device())
        #expect(heads.map(\.toolID) == ["0", "1", "2", "3", "4"])
        #expect(heads.map(\.material) == ["PLA", "PETG", "ASA", "PLA", "PVA"])
        #expect(heads.map(\.name) == ["Head 1", "Head 2", "Head 3", "Head 4", "Head 5"])
        #expect(heads[0].isActive && !heads[1].isActive)
        #expect(heads[1].nozzleTemp == 26)
        #expect(PrusaHeads.targets(heads).map(\.toolID) == ["0", "1", "2", "3", "4"])
    }

    @Test func mmuSlotsGoUnderTheirHeadAndDisabledToolsAreLeftOut() throws {
        let json = #"""
            {"id":"d","name":"MK4S","connected":true,"state":{},"tools":{"tools":{
             "0":{"type":"FFF_PRINT_HEAD","active":true,"feeder":{"model":"MMU3","slot_count":3}},
             "0.0":{"type":"FFF_FEEDER_SLOT","active":false,"material_package_instance":{"package":{"material":{"abbreviation":"PLA"}}}},
             "0.2":{"type":"FFF_FEEDER_SLOT","active":true,"material_package_instance":{"package":{"material":{"abbreviation":"PETG"}}}},
             "0.1":{"type":"FFF_FEEDER_SLOT","active":false},
             "1":null}}}
            """#
        let heads = PrusaHeads.make(device: try PrusaTestData.device(json))
        #expect(heads.count == 1)
        #expect(heads[0].slots.map(\.toolID) == ["0.0", "0.1", "0.2"])
        #expect(heads[0].slots.map(\.name) == ["Slot 1", "Slot 2", "Slot 3"])
        #expect(PrusaHeads.targets(heads).map(\.name) == ["Head 1 · Slot 1", "Head 1 · Slot 2", "Head 1 · Slot 3"])
        #expect(PrusaHeads.material(at: "0.2", in: heads) == "PETG")
    }

    @Test func stateTreeStandsInWithoutAToolTree() throws {
        let json = #"{"id":"d","name":"MINI","connected":true,"state":{"/tool_count":1,"/tools/0/active":true,"/tools/0/nozzle_temp":215,"/tools/0/material_package_instance/package/material/abbreviation":"ASA"}}"#
        let heads = PrusaHeads.make(device: try PrusaTestData.device(json))
        #expect(heads.map(\.material) == ["ASA"])
        #expect(heads.first?.nozzleTemp == 215)
    }

    @Test func notesNameAMaterialMismatchAndAnUnknownSpool() {
        let spool = PrusaTestData.spool(5, "PLA Matte", "C9C2BC")
        #expect(PrusaHeadNotes.notes(assigned: spool, assignedID: 5, printerMaterial: "PETG") == ["Printer reports PETG"])
        #expect(PrusaHeadNotes.notes(assigned: spool, assignedID: 5, printerMaterial: "pla").isEmpty)
        #expect(PrusaHeadNotes.notes(assigned: nil, assignedID: 77, printerMaterial: "PLA") == ["Spool #77 isn't in the Library."])
    }

    @Test func loadNamesTheAssignedMaterialCutToSevenLetters() {
        let spool = PrusaTestData.spool(5, "x", "000000", material: "PETG-CF15")
        #expect(PrusaLoadText.material(assigned: spool, printer: "PLA") == "PETG-CF")
        #expect(PrusaLoadText.material(assigned: nil, printer: "ASA") == "ASA")
        #expect(PrusaLoadText.material(assigned: nil, printer: nil) == nil)
    }

    @Test func infoCardMapsAPrintAndAnAwayPrinter() throws {
        let printing = #"{"id":"d","name":"XL","connected":true,"state":{"/state":"PRINTING","/job/progress":42,"/job/time_printing":4800,"/job/time_remaining":3600,"/job/path":"/usb/benchy.bgcode","/temperature/bed":60,"/temperature/bed_target":60},"tools":{"tools":{"0":{"type":"FFF_PRINT_HEAD","active":true,"nozzle_temp":215,"nozzle_target_temp":215}}}}"#
        let now = Date(timeIntervalSince1970: 0)
        let card = PrinterInfoCardDisplay.make(prusa: try PrusaTestData.device(printing), connection: .online, model: "XL", address: "http://10.0.0.5:8080", now: now)
        #expect(card.badge == .printing)
        #expect(card.percent == 42)
        #expect(card.eta == now.addingTimeInterval(3600))
        #expect(card.jobLine == "benchy.bgcode")
        #expect(card.detail == "Prusa Connect · 10.0.0.5:8080")
        #expect(card.tiles.map(\.kind) == [.nozzle, .bed])

        let away = PrinterInfoCardDisplay.make(prusa: nil, connection: .printerAway, model: "XL", address: "http://h", now: now)
        #expect(away.badge == .offline)
        #expect(away.message == "Prusa Connect can't reach the printer.")
        #expect(PrinterInfoCardDisplay.prusaBadge(state: "STOPPED") == .cancelled)
        #expect(PrinterInfoCardDisplay.prusaBadge(state: "BUSY") == .idle)
    }
}

@MainActor
struct PrusaAssignAvailabilityTests {
    private let connect = [PCLResource(type: "x/spoolman-connect", namespace: "ns", enabled: true, state: "ready")]
    private let rows = [PCLPosition(device: "d", tool: "0", spoolID: 0, version: 1)]
    private var remote: [PCLSpool] {
        [PCLSpool(id: 4, filamentName: "PLA Matte HS ROSY", material: "PLA", colorHex: "d3c1c0", vendor: "AzureFilm"),
         PCLSpool(id: 5, filamentName: "PLA Matte HS OFF-WHITE", material: "PLA", colorHex: "C9C2BC", vendor: "AzureFilm"),
         PCLSpool(id: 6, filamentName: "PLA Matte HS SAGE", material: "PLA", colorHex: "ADAFA4FF", vendor: "AzureFilm")]
    }

    private func decide(sinks: [PCLResource]? = nil, positions: [PCLPosition]? = nil, backend: [Spool]? = nil,
                        remote: [PCLSpool]? = nil) -> PrusaAssignAvailability {
        PrusaAssignAvailability.decide(sinks: sinks, positions: positions, deviceID: "d",
                                       backendSpools: backend ?? PrusaTestData.backendSpools, connectSpools: remote)
    }

    @Test func availableWhenBothSpoolmansHoldTheSameSpools() {
        #expect(decide(sinks: connect, positions: rows, remote: remote) == .available)
    }

    @Test func eachMissingPieceHasItsOwnReason() {
        #expect(decide() == .checking)
        #expect(decide(sinks: []) == .unavailable(PrusaAssignAvailability.installReason))
        let stopped = [PCLResource(type: "x/spoolman-connect", namespace: "ns", enabled: true, state: "failed")]
        #expect(decide(sinks: stopped) == .unavailable(PrusaAssignAvailability.notRunningReason))
        #expect(decide(sinks: connect, positions: [], remote: remote) == .unavailable(PrusaAssignAvailability.printerNotListedReason))
        #expect(decide(sinks: connect, positions: rows, backend: [], remote: remote) == .unavailable(PrusaAssignAvailability.noSpoolsReason))
    }

    @Test func anotherSpoolmanIsRefusedEvenWhenOneSpoolMatches() {
        // Same ids, but spool 6 is another filament: two Spoolmans that share a common color.
        var other = remote
        other[2] = PCLSpool(id: 6, filamentName: "PETG Black", material: "PETG", colorHex: "000000", vendor: "Prusament")
        #expect(decide(sinks: connect, positions: rows, remote: other) == .unavailable(PrusaAssignAvailability.otherSpoolmanReason))
        // One spool more on one side.
        #expect(decide(sinks: connect, positions: rows, remote: Array(remote.prefix(2))) == .unavailable(PrusaAssignAvailability.otherSpoolmanReason))
    }

    @Test func archivedBackendSpoolsAreNotCompared() {
        var backend = PrusaTestData.backendSpools
        backend.append(Spool(id: 99, filament: Filament(id: 1, name: "Old"), archived: true, statusId: nil, externalId: nil, purchaseDate: nil))
        #expect(decide(sinks: connect, positions: rows, backend: backend, remote: remote) == .available)
    }

    @Test func assignLineSaysWhereTheSpoolComesFrom() {
        let spool = PrusaTestData.backendSpools[1]
        let head2 = PrusaTarget(toolID: "1", head: 1, slot: nil)
        let head4 = PrusaTarget(toolID: "3", head: 3, slot: nil)
        #expect(PrusaAssignLine.line(spool: spool, target: head2, heldBy: head4, current: nil, currentID: nil) == "Now in Head 4; it moves here.")
        #expect(PrusaAssignLine.line(spool: spool, target: head2, heldBy: nil, current: nil, currentID: 12) == "Replaces spool #12.")
    }
}

// MARK: - Stubbed client and service

extension ServerWebPageWiringTests {
    @Suite struct PrusaConnectClientTests {
        @Test func signsEveryCallButHealthAndPairing() async throws {
            let server = PrusaStubServer()
            server.install()
            let client = PrusaTestData.client(token: "pcl_abc")
            _ = try await client.health()
            let devices = try await client.devices()
            _ = try await client.sinks()
            _ = try await client.positions(namespace: PrusaFixture.namespace)
            #expect(devices.map(\.serial) == ["SIMXL-0000"])
            let entries = server.entries
            #expect(entries.first?.authorization == nil)
            #expect(entries.dropFirst().allSatisfy { $0.authorization == "Bearer pcl_abc" })
            #expect(entries.contains { $0.path == "/api/v1/modules/com.github.aux.local.spoolman-connect/positions" })
        }

        @Test func aWebPageIsNeverPrusaConnect() async {
            StubURLProtocol.handler = { _ in .init(status: 200, contentType: "text/html", body: "<html>Login</html>") }
            await #expect(throws: PrusaConnectError.notPrusaConnect) { try await PrusaTestData.client().health() }
        }

        @Test func statusesMapToTheirErrorsKeepingTheCode() async {
            func answer(_ status: Int, _ body: String = #"{"code":"core.x/Y","trace_id":"t1"}"#) {
                StubURLProtocol.handler = { _ in .init(status: status, contentType: "application/problem+json", body: body) }
            }
            let client = PrusaTestData.client()
            answer(401); await #expect(throws: PrusaConnectError.tokenRefused) { try await client.devices() }
            answer(403); await #expect(throws: PrusaConnectError.forbidden) { try await client.devices() }
            answer(409); await #expect(throws: PrusaConnectError.conflict) { try await client.devices() }
            answer(422); await #expect(throws: PrusaConnectError.unprocessable) { try await client.devices() }
            answer(500); await #expect(throws: PrusaConnectError.refused(status: 500, code: "core.x/Y", traceID: "t1")) { try await client.devices() }
            #expect(PrusaConnectError.refused(status: 500, code: "core.x/Y", traceID: "t1").message.hasSuffix("(core.x/Y · t1)"))
        }

        @Test func pairingPollsMapPCLCodes() async throws {
            func answer(_ code: String) {
                StubURLProtocol.handler = { _ in .init(status: 400, contentType: "application/problem+json", body: #"{"code":""# + code + #""}"#) }
            }
            let client = PrusaTestData.client(token: "")
            answer("core.auth/APP_PAIRING_PENDING"); #expect(try await client.collectPairing(deviceCode: "d") == .pending)
            answer("core.auth/APP_PAIRING_SLOW_DOWN"); #expect(try await client.collectPairing(deviceCode: "d") == .slowDown)
            answer("core.auth/APP_PAIRING_DENIED"); #expect(try await client.collectPairing(deviceCode: "d") == .denied)
            answer("core.auth/APP_PAIRING_UNKNOWN"); #expect(try await client.collectPairing(deviceCode: "d") == .expired)
            StubURLProtocol.handler = { _ in .init(status: 200, contentType: "application/json", body: #"{"id":"x","token":"pcl_new","scopes":["operate"]}"#) }
            #expect(try await client.collectPairing(deviceCode: "d") == .approved(token: "pcl_new"))
        }
    }

    @MainActor @Suite struct PrusaConnectPrinterServiceTests {
        private func service() -> PrusaConnectPrinterService {
            let timing = PrusaConnectPrinterService.Timing(
                statusInterval: .seconds(3), readBackInterval: .milliseconds(1), readBackLimit: .milliseconds(50),
                sleep: { try await Task.sleep(for: $0) })
            return PrusaConnectPrinterService(printer: PrusaTestData.printer, client: PrusaTestData.client(), timing: timing)
        }

        private func ready(_ server: PrusaStubServer) async -> PrusaConnectPrinterService {
            server.install()
            let service = service()
            await service.ensureAssignReady(spools: PrusaTestData.backendSpools)
            return service
        }

        @Test func refreshPublishesHeadsPositionsAndCamera() async {
            let server = PrusaStubServer(spools: ["2": 5])
            let service = await ready(server)
            #expect(service.connection == .online)
            #expect(service.heads.count == 5)
            #expect(service.assignedSpoolID("2") == 5)
            #expect(service.availability == .available)
            #expect(service.cameras.map(\.streamPath) == ["/api/v1/cameras/simcam/stream"])
        }

        @Test func setupProblemFollowsTheExtension() async {
            let server = PrusaStubServer()
            server.connectInstalled = false
            let service = await ready(server)
            #expect(service.setupProblem == .notInstalled)
            server.connectInstalled = true
            await service.checkAvailability()
            #expect(service.setupProblem == nil)
            #expect(service.availability == .available)
        }

        @Test func assignIsConfirmedByTheRecord() async {
            let server = PrusaStubServer()
            let service = await ready(server)
            #expect(await service.assign(PrusaTestData.backendSpools[1], to: "4") == .confirmed)
            #expect(server.spool(at: "4") == 5)
            #expect(service.assignedSpoolID("4") == 5)
        }

        @Test func aSpoolInAnotherHeadMovesThereFirst() async {
            let server = PrusaStubServer(spools: ["1": 5])
            let service = await ready(server)
            #expect(await service.assign(PrusaTestData.backendSpools[1], to: "3") == .confirmed)
            #expect(server.spool(at: "1") == 0)
            #expect(server.spool(at: "3") == 5)
            let writes = server.entries.filter { $0.method == "POST" }.map(\.body)
            #expect(writes.count == 2)
            #expect(writes.first?.contains(#""tool":"1""#) == true)
        }

        @Test func aWriteTheRecordNeverShowsIsNotConfirmed() async {
            let server = PrusaStubServer()
            let service = await ready(server)
            server.writeMode = .ignore
            #expect(await service.assign(PrusaTestData.backendSpools[0], to: "0") == .notConfirmed)
        }

        @Test func refusalsAreSpoolKidsOwnWords() async {
            let server = PrusaStubServer()
            let service = await ready(server)
            server.writeMode = .conflict
            #expect(await service.assign(PrusaTestData.backendSpools[0], to: "0") == .changedMeanwhile)
            server.writeMode = .unprocessable
            let outcome = await service.assign(PrusaTestData.backendSpools[0], to: "0")
            #expect(outcome == .refused(PrusaConnectError.unprocessable.message))
            #expect(outcome.message?.contains("Anfrage") == false)
        }

        @Test func aSpoolOfAnotherSpoolmanIsNeverSent() async {
            let server = PrusaStubServer()
            let service = await ready(server)
            let stranger = PrusaTestData.spool(5, "PETG Black", "000000")
            #expect(await service.assign(stranger, to: "0") == .notSameSpoolman)
            #expect(!server.entries.contains { $0.method == "POST" })
        }

        @Test func withoutSpoolmanConnectAssignSaysWhy() async {
            let server = PrusaStubServer()
            server.connectInstalled = false
            let service = await ready(server)
            #expect(service.availability == .unavailable(PrusaAssignAvailability.installReason))
            #expect(await service.assign(PrusaTestData.backendSpools[0], to: "0") == .unavailable(PrusaAssignAvailability.installReason))
        }

        @Test func clearWritesZeroAndIsConfirmed() async {
            let server = PrusaStubServer(spools: ["0": 4])
            let service = await ready(server)
            #expect(await service.clear("0") == .confirmed)
            #expect(server.spool(at: "0") == 0)
        }

        @Test func loadSendsTheMaterialAndSaysSent() async {
            let server = PrusaStubServer()
            let service = await ready(server)
            #expect(await service.load(material: "PETG-CF15") == .sent)
            let command = server.entries.last { $0.path.hasSuffix("/commands") }?.body ?? ""
            #expect(command.contains(#""verb":"core.command.load_filament""#))
            #expect(command.contains(#""filament":"PETG-CF""#))
            server.commandReply = #"{"ok":false}"#
            if case .refused = await service.unload() {} else { Issue.record("an ok:false reply must be refused") }
        }

        @Test func anAwayPrinterTakesNoCommands() async {
            let server = PrusaStubServer()
            server.deviceJSON = PrusaFixture.deviceXL.replacingOccurrences(of: #""connected":true"#, with: #""connected":false"#)
            let service = await ready(server)
            #expect(service.connection == .printerAway)
            #expect(await service.unload() == .printerOffline)
            #expect(!server.entries.contains { $0.path.hasSuffix("/commands") })
        }
    }
}

// MARK: - Registry

@MainActor
struct PrinterRegistryPrusaTests {
    private final class Vault: @unchecked Sendable {
        var items: [String: String] = [:]
        var keychain: PrinterKeychain {
            PrinterKeychain(read: { [self] in items[$0] }, save: { [self] in items[$0] = $1; return true }, delete: { [self] in items[$0] = nil; return true })
        }
    }

    private func registry(_ defaults: UserDefaults, _ vault: Vault) -> PrinterRegistry {
        PrinterRegistry(defaults: defaults, keychain: vault.keychain, makeService: { PrinterService(printer: $0) },
                        makePrusa: { printer, token in
                            PrusaConnectPrinterService(printer: printer, client: PrusaConnectClient(address: printer.address, token: token))
                        })
    }

    @Test func addingAPrusaPrinterStoresTheTokenAndBuildsItsService() throws {
        let defaults = UserDefaults(suiteName: UUID().uuidString)!
        let vault = Vault()
        let registry = registry(defaults, vault)
        let device = try PrusaTestData.device()
        guard case .added(let id) = registry.addPrusa(name: "", address: "http://pcl.test:8080", token: "pcl_t", device: device, instanceID: "inst") else {
            Issue.record("not added"); return
        }
        #expect(registry.selected?.name == "XL SIMXL-0000")
        #expect(registry.selected?.prusaConnect?.deviceID == PrusaFixture.deviceID)
        #expect(registry.prusaConnect?.printer.id == id)
        #expect(registry.bambuddy == nil)
        #expect(registry.service.printer == nil)
        #expect(vault.items.values.contains { $0.contains("pcl_t") })
        // The same printer of the same install, typed another way, is a duplicate.
        #expect(registry.addPrusa(name: "", address: "http://10.0.0.9:8080", token: "x", device: device, instanceID: "inst") == .duplicateAddress)
    }

    @Test func olderSavedListsDecodeWithoutAPrusaLink() throws {
        let json = #"[{"id":"3B0C3B54-5A47-4E35-B6B3-3C6E1C0F0F0F","name":"U1","address":"http://u1","model":"snapmakerU1","aceFirstSide":"left","aceFillOrder":"acrossFirst"}]"#
        let printers = try JSONDecoder().decode([SavedPrinter].self, from: Data(json.utf8))
        #expect(printers.first?.prusaConnect == nil)
        #expect(printers.first?.usesMoonraker == true)
    }
}

// MARK: - Connect and pairing

@Suite struct PrusaConnectVersionTests {
    @Test func preReleasesOrderBeforeTheRelease() {
        #expect(PrusaConnectConnect.compare("0.1.0-beta.3", "0.1.0-beta.10") == .orderedAscending)
        #expect(PrusaConnectConnect.compare("0.1.0-beta.3", "0.1.0") == .orderedAscending)
        #expect(PrusaConnectConnect.compare("0.2.0", "0.1.0-beta.3") == .orderedDescending)
        #expect(PrusaConnectConnect.isSupported("0.1.0-beta.3"))
        #expect(!PrusaConnectConnect.isSupported("0.1.0-beta.2"))
        #expect(!PrusaConnectConnect.isSupported("0.0.9"))
    }
}

extension ServerWebPageWiringTests {
    @Suite struct PrusaConnectConnectTests {
        private func pairing(interval: Int = 1) throws -> PCLPairing {
            let json = #"{"device_code":"dc","user_code":"ABCD-EFGH","verification_uri":"http://x/pair","verification_uri_complete":"http://x/pair?c=ABCD-EFGH","expires_in":600,"interval":"# + String(interval) + "}"
            return try JSONDecoder().decode(PCLPairing.self, from: Data(json.utf8))
        }

        @Test func pairingWaitsThroughPendingAndSlowDownThenReturnsTheToken() async throws {
            let answers = Locked(["APP_PAIRING_PENDING", "APP_PAIRING_SLOW_DOWN", "ok"])
            StubURLProtocol.handler = { _ in
                let next = answers.withLock { $0.removeFirst() }
                if next == "ok" { return PrusaStubServer.json(#"{"token":"pcl_new"}"#) }
                return .init(status: 400, contentType: "application/problem+json", body: #"{"code":"core.auth/"# + next + #"","trace_id":"t"}"#)
            }
            let slept = Locked([Duration]())
            let result = await PrusaConnectConnect.waitForToken(PrusaTestData.client(token: ""), pairing: try pairing()) { duration in
                slept.withLock { $0.append(duration) }
            }
            #expect(result == .success("pcl_new"))
            // SLOW_DOWN adds five seconds to the interval.
            #expect(slept.withLock { $0 } == [.seconds(1), .seconds(1), .seconds(6)])
        }

        @Test func aDeniedPairingSaysSo() async throws {
            StubURLProtocol.handler = { _ in
                .init(status: 400, contentType: "application/problem+json", body: #"{"code":"core.auth/APP_PAIRING_DENIED","trace_id":"t"}"#)
            }
            let result = await PrusaConnectConnect.waitForToken(PrusaTestData.client(token: ""), pairing: try pairing()) { _ in }
            #expect(result == .failure(.pairingDenied))
        }

        @Test func anOldServerAndARefusedTokenHaveTheirOwnFailures() async {
            StubURLProtocol.handler = { _ in PrusaStubServer.json(#"{"status":"ok","version":"0.1.0-beta.2","instance_id":"i"}"#) }
            #expect(await PrusaConnectConnect.server(PrusaTestData.client()) == .failure(.tooOld("0.1.0-beta.2")))
            StubURLProtocol.handler = { _ in .init(status: 401, contentType: "application/problem+json", body: #"{"code":"core.auth/UNAUTHENTICATED","trace_id":"t"}"#) }
            #expect(await PrusaConnectConnect.printers(PrusaTestData.client()) == .failure(.signInNeeded))
        }
    }
}

/// A value shared with a stub handler that runs off the test's task.
nonisolated final class Locked<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Value
    init(_ value: Value) { self.value = value }
    func withLock<T>(_ body: (inout Value) -> T) -> T { lock.withLock { body(&value) } }
}

@MainActor
struct SpoolmanConnectSetupTests {
    private let connect = [PCLResource(type: "x/spoolman-connect", namespace: "ns", enabled: true, state: "ready")]
    private let rows = [PCLPosition(device: "d", tool: "0", spoolID: 0, version: 1)]
    private let remote = [PCLSpool(id: 4, filamentName: "PLA Matte HS ROSY", material: "PLA", colorHex: "d3c1c0", vendor: "AzureFilm"),
                          PCLSpool(id: 5, filamentName: "PLA Matte HS OFF-WHITE", material: "PLA", colorHex: "C9C2BC", vendor: "AzureFilm"),
                          PCLSpool(id: 6, filamentName: "PLA Matte HS SAGE", material: "PLA", colorHex: "ADAFA4FF", vendor: "AzureFilm")]

    private func problem(sinks: [PCLResource]? = nil, positions: [PCLPosition]? = nil, backend: [Spool]? = nil,
                         remote: [PCLSpool]? = nil) -> SpoolmanConnectSetup? {
        SpoolmanConnectSetup.problem(sinks: sinks, positions: positions, deviceID: "d",
                                     backendSpools: backend ?? PrusaTestData.backendSpools, connectSpools: remote)
    }

    @Test func eachSetupProblemPointsAtItsStep() {
        #expect(problem(sinks: []) == .notInstalled)
        #expect(SpoolmanConnectSetup.notInstalled.step == .install)
        let stopped = [PCLResource(type: "x/spoolman-connect", namespace: "ns", enabled: false, state: "ready")]
        #expect(problem(sinks: stopped) == .notRunning)
        #expect(SpoolmanConnectSetup.notRunning.step == .connect)
        var other = remote
        other[2] = PCLSpool(id: 6, filamentName: "PETG Black", material: "PETG", colorHex: "000000", vendor: "Other")
        #expect(problem(sinks: connect, positions: rows, remote: other) == .otherSpoolman)
        #expect(SpoolmanConnectSetup.otherSpoolman.step == .connect)
        #expect(problem(sinks: connect, positions: [], remote: remote) == .printerNotListed)
        #expect(SpoolmanConnectSetup.printerNotListed.step == .printer)
    }

    @Test func nothingToSetUpWhileReadingOrWhenAssignWorks() {
        #expect(problem() == nil)
        #expect(problem(sinks: connect) == nil)
        #expect(problem(sinks: connect, positions: rows, remote: remote) == nil)
        // No spools is not a setup problem: the guide can't fix it.
        #expect(problem(sinks: connect, positions: rows, backend: [], remote: remote) == nil)
    }

    @Test func theReasonsAreAssignsReasons() {
        #expect(SpoolmanConnectSetup.notInstalled.reason == PrusaAssignAvailability.installReason)
        #expect(SpoolmanConnectSetup.notRunning.reason == PrusaAssignAvailability.notRunningReason)
        #expect(SpoolmanConnectSetup.otherSpoolman.reason == PrusaAssignAvailability.otherSpoolmanReason)
        #expect(SpoolmanConnectSetup.printerNotListed.reason == PrusaAssignAvailability.printerNotListedReason)
    }

    @Test func addPrinterChecksOnlyTheExtension() {
        #expect(SpoolmanConnectSetup.problem(sinks: []) == .notInstalled)
        #expect(SpoolmanConnectSetup.problem(sinks: [PCLResource(type: "x/spoolman-connect", namespace: "ns", enabled: true, state: "failed")]) == .notRunning)
        #expect(SpoolmanConnectSetup.problem(sinks: connect) == nil)
    }

    @Test func extensionsPageIsOnThePrusaConnectAddress() {
        #expect(SpoolmanConnectSetup.extensionsURL(prusaConnect: "http://192.168.1.20:8080")?.absoluteString == "http://192.168.1.20:8080/settings/extensions")
        #expect(SpoolmanConnectSetup.extensionsURL(prusaConnect: "prusaconnect.doma/")?.absoluteString.hasSuffix("prusaconnect.doma/settings/extensions") == true)
        #expect(SpoolmanConnectSetup.extensionsURL(prusaConnect: "") == nil)
    }

    @Test func spoolKidsServerAddressComesFromTheConnectionTarget() {
        #expect(SpoolmanConnectSetup.serverAddress(connectionTarget: "spoolman|http://192.168.1.10:7912") == "http://192.168.1.10:7912")
        #expect(SpoolmanConnectSetup.serverAddress(connectionTarget: "local") == nil)
    }
}
