//
//  BambuFixture.swift
//  SpoolKid
//
//  Purpose: Debug-only Bambu printer for UI tests and simulator checks, with no server. Launch with -bambu_fixture. The printer lives in a throwaway UserDefaults suite and an in-memory Keychain stand-in, so nothing reaches the user's saved printers or the Keychain, and a URLProtocol answers every request with canned BamBuddy JSON, so nothing reaches the network.
//

//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

#if DEBUG
import Foundation

enum BambuFixture {
    private static let argument = "-bambu_fixture"
    private static let suiteName = "com.markopraprotnik.SpoolKid.bambuFixture"
    private static let address = "http://bambu-fixture.test"

    static var isOn: Bool { ProcessInfo.processInfo.arguments.contains(argument) }

    /// A registry holding the one fixture printer, or nil when the launch argument is absent.
    @MainActor
    static func registry() -> PrinterRegistry? {
        guard isOn, let defaults = UserDefaults(suiteName: suiteName) else { return nil }
        defaults.removePersistentDomain(forName: suiteName)
        let printer = SavedPrinter(
            id: UUID(), name: "Fixture X1C", address: address,
            model: .bambuLab, aceFirstSide: .left, aceFillOrder: .acrossFirst,
            bambuddy: BambuddyLink(printerID: 1, serial: "FIXTURE0001", modelName: "X1C"))
        SavedPrinterStore.save([printer], to: defaults)
        SavedPrinterStore.setSelectedID(printer.id, in: defaults)
        let keychain = PrinterKeychain(read: { _ in "fixture-key" }, save: { _, _ in true }, delete: { _ in true })
        let session = makeSession()
        return PrinterRegistry(
            defaults: defaults, keychain: keychain,
            makeBambuddy: { printer, key in
                BamBuddyPrinterService(printer: printer, client: BamBuddyClient(address: printer.address, apiKey: key, session: session))
            },
            makeBambuddyClient: { address, key in BamBuddyClient(address: address, apiKey: key, session: session) })
    }

    private static func makeSession() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [BambuFixtureProtocol.self]
        return URLSession(configuration: configuration)
    }

    /// Idle, one AMS, slots 1 to 3 filled (PLA red, PETG black, PLA blue), the third loaded; Spoolman mode on.
    nonisolated static let status = #"""
        {"connected": true, "state": "IDLE", "progress": 0, "remaining_time": 0, "layer_num": 0, "total_layers": 0,
         "subtask_name": "", "firmware_version": "01.08.05.00",
         "temperatures": {"bed": 25.0, "bed_target": 0.0, "nozzle": 26.0, "nozzle_target": 0.0, "chamber": 28.0},
         "ams": [{"id": 0, "humidity": 23, "temp": 26.0, "is_ams_ht": false, "ams_type": 1, "dry_status": 0,
           "tray": [
            {"id": 0, "tray_color": "E53935FF", "tray_type": "PLA", "tray_sub_brands": "", "exists": true},
            {"id": 1, "tray_color": "111111FF", "tray_type": "PETG", "tray_sub_brands": "", "exists": true},
            {"id": 2, "tray_color": "1E88E5FF", "tray_type": "PLA", "tray_sub_brands": "", "exists": true},
            {"id": 3, "tray_color": "", "tray_type": "", "tray_sub_brands": "", "exists": false}]}],
         "vt_tray": [{"id": 254, "tray_color": "", "tray_type": "", "tray_sub_brands": "", "exists": false}],
         "tray_now": 2, "supports_drying": false, "supports_drying_while_printing": false}
        """#
}

/// Answers every BamBuddy request with canned JSON; nothing leaves the process.
nonisolated final class BambuFixtureProtocol: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let path = request.url?.path ?? ""
        let method = request.httpMethod ?? "GET"
        let (code, body): (Int, String)
        switch (method, path) {
        case ("GET", let p) where p.hasSuffix("/status") && p.contains("/printers/"): (code, body) = (200, BambuFixture.status)
        case ("GET", let p) where p.hasSuffix("/spoolman/status"): (code, body) = (200, #"{"enabled": true, "connected": true}"#)
        case ("GET", let p) where p.hasSuffix("/slot-assignments/all"): (code, body) = (200, "[]")
        case ("GET", let p) where p.contains("/spoolman/inventory/spools/"): (code, body) = (404, #"{"detail": "Not found"}"#)
        case ("GET", let p) where p.hasSuffix("/printers/"): (code, body) = (200, #"[{"id": 1, "name": "Fixture X1C", "serial_number": "FIXTURE0001", "model": "X1C", "is_active": true}]"#)
        case ("GET", _): (code, body) = (404, #"{"detail": "Not found"}"#)
        default: (code, body) = (200, "{}")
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
