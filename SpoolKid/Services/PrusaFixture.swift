//
//  PrusaFixture.swift
//  SpoolKid
//
//  Purpose: DEBUG only. `-prusa_fixture` swaps in one canned Prusa XL reached
//  through Prusa Connect Local, in a throwaway UserDefaults suite and an
//  in-memory Keychain, with every request answered from replies recorded on
//  the owner's PCL test rig (0.1.0-beta.3, simulated XL, Spoolman Connect
//  0.4.0, 2026-12-14). The unit tests use the same recorded replies.
//

//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

#if DEBUG
import Foundation

enum PrusaFixture {
    private static let argument = "-prusa_fixture"
    private static let suiteName = "com.markopraprotnik.SpoolKid.prusaFixture"
    static let address = "http://prusa-fixture.test"
    nonisolated static let deviceID = "6f27ee78-36ac-491a-8e78-ec0e45557f4d"
    nonisolated static let namespace = "com.github.aux.local.spoolman-connect"

    static var isOn: Bool { ProcessInfo.processInfo.arguments.contains(argument) }
    /// `-prusa_fixture_no_connect`: Prusa Connect without Spoolman Connect, for the setup guide.
    nonisolated static var connectMissing: Bool { ProcessInfo.processInfo.arguments.contains("-prusa_fixture_no_connect") }

    /// A registry holding the one fixture printer, or nil when the launch argument is absent.
    @MainActor
    static func registry() -> PrinterRegistry? {
        guard isOn, let defaults = UserDefaults(suiteName: suiteName) else { return nil }
        defaults.removePersistentDomain(forName: suiteName)
        let printer = SavedPrinter(
            id: UUID(), name: "Fixture XL", address: address,
            model: .prusa, aceFirstSide: .left, aceFillOrder: .acrossFirst,
            prusaConnect: PrusaConnectLink(deviceID: deviceID, serial: "SIMXL-0000", modelName: "XL", instanceID: "fixture"))
        SavedPrinterStore.save([printer], to: defaults)
        SavedPrinterStore.setSelectedID(printer.id, in: defaults)
        let keychain = PrinterKeychain(read: { _ in nil }, save: { _, _ in true }, delete: { _ in true })
        let session = makeSession()
        return PrinterRegistry(
            defaults: defaults, keychain: keychain,
            makePrusa: { printer, token in
                PrusaConnectPrinterService(printer: printer, client: PrusaConnectClient(address: printer.address, token: token, session: session))
            },
            makePrusaClient: { address, token in PrusaConnectClient(address: address, token: token, session: session) })
    }

    private static func makeSession() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [PrusaFixtureProtocol.self]
        return URLSession(configuration: configuration)
    }

    // MARK: - Recorded replies

    nonisolated static let health = #"{"status":"ok","version":"0.1.0-beta.3","instance_id":"6d159413-c77f-4720-ac51-dae024d8e3ab"}"#

    nonisolated static let setup = #"{"state":"done","mode":"required","version":"0.1.0-beta.3","admission":"ask"}"#

    /// The simulated XL, idle, five heads (PLA, PETG, ASA, PLA, PVA), head 1 active; state trimmed.
    nonisolated static let deviceXL = #"""
        {"kind":"printer","id":"6f27ee78-36ac-491a-8e78-ec0e45557f4d","name":"XL SIMXL-0000","vendor":"Prusa","model":"XL","firmware":"6.4.0-0","serial":"SIMXL-0000","connected":true,"verbs":["core.command.load_filament","core.command.unload_filament","core.command.pause_print"],"state":{"/state":"IDLE","/temperature/bed":25,"/temperature/bed_target":0,"/tool_count":5,"/tools/0/active":true,"/tools/0/nozzle_temp":25,"/tools/1/nozzle_temp":26,"/tools/2/nozzle_temp":27,"/tools/3/nozzle_temp":28,"/tools/4/nozzle_temp":29},"tools":{"tool_count":5,"tools":{"0":{"type":"FFF_PRINT_HEAD","active":true,"features":{"nozzle_diameter":0.4,"nozzle_high_flow":false,"nozzle_hardened":false},"feeder":null,"material_package_instance":{"package":{"material":{"abbreviation":"PLA"}}},"nozzle_temp":25,"nozzle_target_temp":null},"1":{"type":"FFF_PRINT_HEAD","active":false,"features":{"nozzle_diameter":0.4,"nozzle_high_flow":true,"nozzle_hardened":true},"feeder":null,"material_package_instance":{"package":{"material":{"abbreviation":"PETG"}}},"nozzle_temp":26},"2":{"type":"FFF_PRINT_HEAD","active":false,"features":{"nozzle_diameter":0.4},"feeder":null,"material_package_instance":{"package":{"material":{"abbreviation":"ASA"}}},"nozzle_temp":27},"3":{"type":"FFF_PRINT_HEAD","active":false,"features":{"nozzle_diameter":0.4},"feeder":null,"material_package_instance":{"package":{"material":{"abbreviation":"PLA"}}},"nozzle_temp":28},"4":{"type":"FFF_PRINT_HEAD","active":false,"features":{"nozzle_diameter":0.4},"feeder":null,"material_package_instance":{"package":{"material":{"abbreviation":"PVA"}}},"nozzle_temp":29}}}}
        """#

    nonisolated static let devicesList = #"{"items":["# + deviceXL + #"],"total":1,"limit":50,"offset":0}"#

    /// Spoolman Connect installed and running.
    nonisolated static let sinks = #"""
        {"items":[{"type":"com.github.aux.local.spoolman-connect/spoolman-connect","enabled":true,"config":{"spoolman_url":"http://192.168.1.10:7912"},"kind":"sink","name":"spoolman-connect","namespace":"com.github.aux.local.spoolman-connect","status":{"state":"ready","serving":true}}]}
        """#

    /// One row per head, nothing assigned.
    nonisolated static func positions(spools: [String: Int] = [:], versions: [String: Int] = [:]) -> String {
        let rows = (0..<5).map { tool -> String in
            let id = String(tool)
            return #"{"device":"6f27ee78-36ac-491a-8e78-ec0e45557f4d","name":"XL SIMXL-0000","model":"XL","tool":""# + id
                + #"","connected":true,"gcode_tools":["# + id + #"],"has_odometer":false,"printing":false,"spool_id":"#
                + String(spools[id] ?? 0) + #","pending_mm":0,"pending_spool_id":0,"unassigned_mm":0,"version":"#
                + String(versions[id] ?? 2) + "}"
        }
        return "[" + rows.joined(separator: ",") + "]"
    }

    /// Three spools of the old test Spoolman, as Spoolman Connect lists them.
    nonisolated static let spools = #"""
        [{"id":4,"archived":false,"remaining_weight":0,"initial_weight":1000,"location":"","comment":"","filament":{"id":72,"name":"PLA Matte HS ROSY","material":"PLA","color_hex":"D3C1C0","diameter":1.75,"density":1.35,"vendor":{"name":"AzureFilm"}}},{"id":5,"archived":false,"remaining_weight":1000,"initial_weight":1000,"location":"","comment":"","filament":{"id":69,"name":"PLA Matte HS OFF-WHITE","material":"PLA","color_hex":"C9C2BC","diameter":1.75,"density":1.35,"vendor":{"name":"AzureFilm"}}},{"id":6,"archived":false,"remaining_weight":1000,"initial_weight":1000,"location":"","comment":"","filament":{"id":71,"name":"PLA Matte HS SAGE","material":"PLA","color_hex":"ADAFA4","diameter":1.75,"density":1.35,"vendor":{"name":"AzureFilm"}}}]
        """#

    nonisolated static let cameras = #"{"items":[{"name":"simcam","type":"generic","device_id":"6f27ee78-36ac-491a-8e78-ec0e45557f4d","formats":["jpeg","mjpeg"],"serving":true,"snapshot":true,"stream":true}]}"#

    nonisolated static let commandOK = #"{"ok":true,"command_id":"cmd-1","answer":"ok"}"#

    /// A refusal shaped like Spoolman Connect's (its code is measured; its detail, German on the rig, is never shown).
    nonisolated static func refusal(_ status: Int) -> String {
        #"{"code":"spoolman-connect/REQUEST_FAILED","title":"Request failed","detail":"Anfrage abgelehnt","status":"# + String(status) + #","trace_id":"t"# + String(status) + #""}"#
    }
}

nonisolated final class PrusaFixtureProtocol: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let path = request.url?.path ?? ""
        let method = request.httpMethod ?? "GET"
        let (code, body): (Int, String)
        switch (method, path) {
        case ("GET", "/api/v1/health"): (code, body) = (200, PrusaFixture.health)
        case ("GET", "/api/v1/setup"): (code, body) = (200, PrusaFixture.setup)
        case ("GET", "/api/v1/devices"): (code, body) = (200, PrusaFixture.devicesList)
        case ("GET", let p) where p.hasPrefix("/api/v1/devices/"): (code, body) = (200, PrusaFixture.deviceXL)
        case ("GET", "/api/v1/resources"): (code, body) = (200, PrusaFixture.connectMissing ? #"{"items":[]}"# : PrusaFixture.sinks)
        case ("GET", let p) where p.hasSuffix("/positions"): (code, body) = (200, PrusaFixture.positions())
        case ("GET", let p) where p.hasSuffix("/spools"): (code, body) = (200, PrusaFixture.spools)
        case ("GET", "/api/v1/cameras"): (code, body) = (200, #"{"items":[]}"#)
        case ("POST", let p) where p.hasSuffix("/commands"): (code, body) = (200, PrusaFixture.commandOK)
        case ("POST", let p) where p.hasSuffix("/positions"): (code, body) = (200, #"{"saved":true}"#)
        default: (code, body) = (404, #"{"code":"core/NOT_FOUND","status":404}"#)
        }
        guard let url = request.url,
              let response = HTTPURLResponse(url: url, statusCode: code, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": "application/json"])
        else { return }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}
#endif
