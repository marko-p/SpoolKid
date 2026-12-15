//
//  PrusaConnectLiveTests.swift
//  SpoolKidTests
//
//  Purpose: An opt-in pass against a real Prusa Connect Local with Spoolman
//  Connect and the simulated XL. Runs only when the test runner has
//  SPOOLKID_PCL_LIVE=1 (pass TEST_RUNNER_SPOOLKID_PCL_LIVE=1 to xcodebuild),
//  with SPOOLKID_PCL_ADDRESS and SPOOLKID_PCL_KEY_FILE (an operator key file).
//  It assigns a spool to the last head, moves it to the one before, clears it,
//  and leaves every position as it found it.
//

//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

import Foundation
import Testing
@testable import SpoolKid

@MainActor
struct PrusaConnectLiveTests {
    nonisolated private static var environment: [String: String] { ProcessInfo.processInfo.environment }
    nonisolated static var isOn: Bool { environment["SPOOLKID_PCL_LIVE"] == "1" }

    private func client() throws -> PrusaConnectClient {
        let address = try #require(Self.environment["SPOOLKID_PCL_ADDRESS"])
        let file = try #require(Self.environment["SPOOLKID_PCL_KEY_FILE"])
        let key = try String(contentsOfFile: file, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)
        return PrusaConnectClient(address: address, token: key)
    }

    private func row(_ client: PrusaConnectClient, _ ns: String, _ device: String, _ tool: String) async throws -> PCLPosition {
        try #require(try await client.positions(namespace: ns).first { $0.device == device && $0.tool == tool })
    }

    @Test(.enabled(if: PrusaConnectLiveTests.isOn))
    func assignMoveClearRoundTrip() async throws {
        let client = try client()
        let server = try await PrusaConnectConnect.server(client).get()
        #expect(PrusaConnectConnect.isSupported(server.version))
        let device = try #require(try await PrusaConnectConnect.printers(client).get().first)
        let ns = try #require(try await client.sinks().first { $0.isSpoolmanConnect && $0.isRunning }?.namespace)
        let spool = try #require(try await client.spools(namespace: ns).first)

        let heads = PrusaHeads.make(device: device).map(\.toolID)
        #expect(heads.count >= 2)
        let last = try #require(heads.last), before = heads[heads.count - 2]
        let original = [last: try await row(client, ns, device.id, last), before: try await row(client, ns, device.id, before)]
        // A spool held elsewhere would make the moves below touch a third head: pick a free one or stop.
        let held = try await client.positions(namespace: ns).contains { $0.device == device.id && $0.assignedSpoolID == spool.id }
        try #require(!held, "Spool \(spool.id) is already assigned; free it first")

        do {
            try await roundTrip(client, ns, device.id, spool.id, last: last, before: before)
        } catch {
            await restore(client, ns, device.id, original)
            throw error
        }
        await restore(client, ns, device.id, original)
    }

    /// Puts every touched head back to what it held before the test.
    private func restore(_ client: PrusaConnectClient, _ ns: String, _ device: String, _ original: [String: PCLPosition]) async {
        for (tool, row) in original {
            guard let now = try? await self.row(client, ns, device, tool), now.assignedSpoolID != row.assignedSpoolID else { continue }
            try? await client.setPosition(namespace: ns, device: device, tool: tool, spoolID: row.assignedSpoolID ?? 0, version: now.version)
        }
    }

    private func roundTrip(_ client: PrusaConnectClient, _ ns: String, _ deviceID: String, _ spoolID: Int, last: String, before: String) async throws {
        // Assign to the last head.
        var lastRow = try await row(client, ns, deviceID, last)
        try await client.setPosition(namespace: ns, device: deviceID, tool: last, spoolID: spoolID, version: lastRow.version)
        lastRow = try await row(client, ns, deviceID, last)
        #expect(lastRow.assignedSpoolID == spoolID)

        // A stale version is refused as a conflict.
        await #expect(throws: PrusaConnectError.conflict) {
            try await client.setPosition(namespace: ns, device: deviceID, tool: last, spoolID: spoolID, version: lastRow.version - 1)
        }

        // Move: clear the last head first, then write the one before.
        try await client.setPosition(namespace: ns, device: deviceID, tool: last, spoolID: 0, version: lastRow.version)
        #expect(try await row(client, ns, deviceID, last).assignedSpoolID == nil)
        var beforeRow = try await row(client, ns, deviceID, before)
        try await client.setPosition(namespace: ns, device: deviceID, tool: before, spoolID: spoolID, version: beforeRow.version)
        beforeRow = try await row(client, ns, deviceID, before)
        #expect(beforeRow.assignedSpoolID == spoolID)

        // Clear.
        try await client.setPosition(namespace: ns, device: deviceID, tool: before, spoolID: 0, version: beforeRow.version)
        #expect(try await row(client, ns, deviceID, before).assignedSpoolID == nil)
    }

    @Test(.enabled(if: PrusaConnectLiveTests.isOn))
    func serviceReadsDeviceAndAvailability() async throws {
        let client = try client()
        let device = try #require(try await PrusaConnectConnect.printers(client).get().first)
        let printer = SavedPrinter(
            id: UUID(), name: "Live", address: "", model: .prusa, aceFirstSide: .left, aceFillOrder: .acrossFirst,
            prusaConnect: PrusaConnectLink(deviceID: device.id, serial: device.serial ?? "", modelName: device.model, instanceID: nil))
        let service = PrusaConnectPrinterService(printer: printer, client: client)
        #expect(await service.refresh() == nil)
        #expect(service.connection == .online)
        #expect(!service.heads.isEmpty)
        await service.checkAvailability()
        // SpoolKid's Library is not this Spoolman here, so the check stops at the Spoolman match, or passes.
        #expect(service.availability != .checking)
    }
}
