//
//  PrusaConnectPrinterService.swift
//  SpoolKid
//
//  Purpose: One Prusa printer reached through Prusa Connect Local, for the
//  Printer tab: polls the printer and Spoolman Connect's assignment record,
//  assigns and clears spools (confirmed only by reading the record back),
//  sends Load and Unload, and feeds the camera card. Built by
//  PrinterRegistry for the selected Prusa printer only.
//

//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

import Combine
import Foundation
import os

@MainActor
final class PrusaConnectPrinterService: ObservableObject {
    private static let logger = Logger(subsystem: "com.markopraprotnik.SpoolKid", category: "PrusaConnectPrinterService")

    nonisolated struct Timing: Sendable {
        var statusInterval: Duration = .seconds(3)
        var readBackInterval: Duration = .seconds(1)
        /// Spoolman Connect's record answers at once; this is room for a slow network.
        var readBackLimit: Duration = .seconds(10)
        var sleep: @Sendable (Duration) async throws -> Void
        var now: @Sendable () -> ContinuousClock.Instant = { ContinuousClock.now }

        static let live = Timing(sleep: { try await Task.sleep(for: $0) })
    }

    /// The printer commands SpoolKid sends.
    nonisolated enum Command: Equatable, Sendable {
        case load, unload
    }

    let printer: SavedPrinter
    let client: PrusaConnectClient
    let timing: Timing

    @Published private(set) var connection: PrusaConnection = .connecting
    @Published private(set) var device: PCLDevice?
    @Published private(set) var heads: [PrusaHead] = []
    /// This printer's rows of Spoolman Connect's record.
    @Published private(set) var positions: [PCLPosition] = []
    @Published private(set) var availability: PrusaAssignAvailability = .checking
    /// What to set up in Prusa Connect for Assign to work; nil when nothing is, or it isn't known.
    @Published private(set) var setupProblem: SpoolmanConnectSetup?
    @Published private(set) var cameras: [PrinterCamera] = []
    /// The tool whose assignment is being written now.
    @Published private(set) var assigningTool: String?
    @Published private(set) var runningCommand: Command?

    private var pollTask: Task<Void, Never>?
    private var sinks: [PCLResource]?
    private var connectSpools: [PCLSpool]?
    private var positionsRead = false
    private var backendSpools: [Spool] = []
    private var camerasRead = false
    private var cameraFeeds: [String: CameraFeed] = [:]
    private let makeCameraFeed: @MainActor () -> CameraFeed

    init(printer: SavedPrinter, client: PrusaConnectClient, timing: Timing = .live,
         makeCameraFeed: @escaping @MainActor () -> CameraFeed = { CameraFeed() }) {
        self.printer = printer
        self.client = client
        self.timing = timing
        self.makeCameraFeed = makeCameraFeed
    }

    var deviceID: String { printer.prusaConnect?.deviceID ?? "" }
    var isBusy: Bool { assigningTool != nil || runningCommand != nil }
    var isOnline: Bool { connection == .online }
    /// Printing or paused: the heads are in use.
    var isPrinting: Bool {
        if let state = device?.printerState, state == "PRINTING" || state == "PAUSED" { return true }
        return positions.contains { $0.printing }
    }
    var targets: [PrusaTarget] { PrusaHeads.targets(heads) }
    var activeHead: PrusaHead? { PrusaHeads.activeHead(heads) }

    func assignedSpoolID(_ toolID: String) -> Int? {
        PrusaPositions.row(toolID, device: deviceID, in: positions)?.assignedSpoolID
    }

    // MARK: - Polling

    func start() {
        guard pollTask == nil else { return }
        let interval = timing.statusInterval
        let sleep = timing.sleep
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                _ = await self.refresh()
                do { try await sleep(interval) } catch { return }
            }
        }
    }

    func stop() {
        pollTask?.cancel()
        pollTask = nil
    }

    func close() {
        stop()
        stopCameras()
    }

    /// Reads the printer and its assignment rows; the problem to show, or nil.
    @discardableResult
    func refresh() async -> String? {
        let wasOnline = connection == .online
        do {
            let fresh = try await client.device(id: deviceID)
            apply(fresh)
            setConnection(fresh.connected ? .online : .printerAway)
        } catch {
            guard !Task.isCancelled, !(error is CancellationError) else { return nil }
            switch error {
            case PrusaConnectError.tokenRefused: setConnection(.tokenRefused)
            case let error as PrusaConnectError: setConnection(.offline(error.message))
            default: setConnection(.offline(PrusaConnectError.unreachable.message))
            }
            return Self.reason(for: error)
        }
        if let namespace = await spoolmanConnectNamespace(), let all = try? await client.positions(namespace: namespace) {
            setPositions(all)
        }
        if !camerasRead { await readCameras() }
        // Back online: an availability decided while PCL was away is stale.
        if !wasOnline, connection == .online, availability != .checking { await checkAvailability() }
        return nil
    }

    private func apply(_ fresh: PCLDevice) {
        // A poll that finds nothing new must not redraw every observer.
        if device != fresh { device = fresh }
        let newHeads = PrusaHeads.make(device: fresh)
        if heads != newHeads { heads = newHeads }
    }

    private func setConnection(_ new: PrusaConnection) {
        if connection != new { connection = new }
    }

    private func setPositions(_ all: [PCLPosition]) {
        let mine = all.filter { $0.device == deviceID }
        if positions != mine { positions = mine }
    }

    // MARK: - Assign availability

    /// For the Printer tab, the Spool page and the scan flow: reads the
    /// printer when nothing has arrived yet and decides whether Assign is
    /// available against `spools`, the backend's spools now.
    func ensureAssignReady(spools: [Spool]) async {
        backendSpools = spools
        if device == nil { await refresh() }
        await checkAvailability()
    }

    func checkAvailability() async {
        do {
            sinks = try await client.sinks()
            guard let namespace = spoolmanConnectNamespace(in: sinks) else {
                setAvailability(decide())
                return
            }
            setPositions(try await client.positions(namespace: namespace))
            positionsRead = true
            connectSpools = try await client.spools(namespace: namespace)
            setAvailability(decide())
        } catch {
            setAvailability(.unavailable(Self.reason(for: error)))
            // A failed read says nothing about the extension: no stale guide.
            if setupProblem != nil { setupProblem = nil }
        }
    }

    private func decide() -> PrusaAssignAvailability {
        PrusaAssignAvailability.decide(
            sinks: sinks, positions: positionsRead ? positions : nil, deviceID: deviceID,
            backendSpools: backendSpools, connectSpools: connectSpools)
    }

    private func setAvailability(_ new: PrusaAssignAvailability) {
        if availability != new { availability = new }
        let problem: SpoolmanConnectSetup? = if case .unavailable = new {
            SpoolmanConnectSetup.problem(
                sinks: sinks, positions: positionsRead ? positions : nil, deviceID: deviceID,
                backendSpools: backendSpools, connectSpools: connectSpools)
        } else {
            nil
        }
        if setupProblem != problem { setupProblem = problem }
    }

    private func spoolmanConnectNamespace() async -> String? {
        if sinks == nil { sinks = try? await client.sinks() }
        return spoolmanConnectNamespace(in: sinks)
    }

    private func spoolmanConnectNamespace(in sinks: [PCLResource]?) -> String? {
        guard let sink = sinks?.first(where: \.isSpoolmanConnect), sink.isRunning else { return nil }
        return sink.namespace
    }

    // MARK: - Assign and clear

    /// Assigns `spool` to `toolID` and reports `.confirmed` only once
    /// Spoolman Connect's record shows it there (and no longer at the head it
    /// came from). A spool assigned elsewhere on this printer is cleared there
    /// first: the record would otherwise hold it twice.
    func assign(_ spool: Spool, to toolID: String) async -> PrusaAssignOutcome {
        await write(spoolID: spool.id, to: toolID, checking: spool)
    }

    /// Clears what `toolID` holds, confirmed the same way.
    func clear(_ toolID: String) async -> PrusaAssignOutcome {
        await write(spoolID: 0, to: toolID, checking: nil)
    }

    private func write(spoolID: Int, to toolID: String, checking spool: Spool?) async -> PrusaAssignOutcome {
        guard !isBusy else { return .refused(Self.busyReason) }
        assigningTool = toolID
        defer { assigningTool = nil }

        // A fresh look: the availability and the rows' versions must be current.
        await checkAvailability()
        if case .unavailable(let reason) = availability { return .unavailable(reason) }
        guard availability == .available, let namespace = spoolmanConnectNamespace(in: sinks) else {
            return .unavailable(PrusaAssignAvailability.installReason)
        }
        if let spool {
            guard let remote = connectSpools?.first(where: { $0.id == spool.id }),
                  PrusaAssignAvailability.sameSpoolman([spool], [remote]) else { return .notSameSpoolman }
        }
        if isPrinting { return .unavailable(PrusaAssignAvailability.printingReason) }
        guard let row = PrusaPositions.row(toolID, device: deviceID, in: positions) else {
            return .unavailable(PrusaAssignAvailability.printerNotListedReason)
        }

        var movedFrom: String?
        if spoolID > 0, let other = PrusaPositions.tool(holding: spoolID, device: deviceID, in: positions, except: toolID),
           let otherRow = PrusaPositions.row(other, device: deviceID, in: positions) {
            if let failure = await send(namespace: namespace, tool: other, spoolID: 0, version: otherRow.version) { return failure }
            let cleared = await readBack(namespace: namespace) { rows in
                PrusaPositions.row(other, device: self.deviceID, in: rows)?.spoolID == 0
            }
            guard cleared else { return .notConfirmed }
            movedFrom = other
        }

        // The version may have moved with the clear when both rows share it.
        let version = PrusaPositions.row(toolID, device: deviceID, in: positions)?.version ?? row.version
        if let failure = await send(namespace: namespace, tool: toolID, spoolID: spoolID, version: version) { return failure }
        let confirmed = await readBack(namespace: namespace) { rows in
            guard PrusaPositions.row(toolID, device: self.deviceID, in: rows)?.spoolID == spoolID else { return false }
            guard let movedFrom else { return true }
            return PrusaPositions.row(movedFrom, device: self.deviceID, in: rows)?.spoolID == 0
        }
        return confirmed ? .confirmed : .notConfirmed
    }

    /// One write; nil when the record took it, else what went wrong.
    private func send(namespace: String, tool: String, spoolID: Int, version: Int) async -> PrusaAssignOutcome? {
        do {
            try await client.setPosition(namespace: namespace, device: deviceID, tool: tool, spoolID: spoolID, version: version)
            return nil
        } catch PrusaConnectError.conflict {
            if let all = try? await client.positions(namespace: namespace) { setPositions(all) }
            return .changedMeanwhile
        } catch {
            return .refused(Self.reason(for: error))
        }
    }

    /// Reads the record until `isConfirmed` holds or the limit passes. A failed read is not fatal.
    private func readBack(namespace: String, isConfirmed: ([PCLPosition]) -> Bool) async -> Bool {
        let deadline = timing.now() + timing.readBackLimit
        while true {
            if let all = try? await client.positions(namespace: namespace) {
                setPositions(all)
                if isConfirmed(positions) { return true }
            }
            guard timing.now() < deadline else { return false }
            do { try await timing.sleep(timing.readBackInterval) } catch { return false }
        }
    }

    // MARK: - Load and Unload

    /// Loads filament into the active head, naming `material` (cut to PCL's limit).
    /// PCL takes the command; the printer reports no result for it, so `.sent` is all this says.
    func load(material: String?) async -> PrusaCommandOutcome {
        var args: [String: String] = [:]
        if let material, !material.isEmpty { args["filament"] = String(material.prefix(PrusaLoadText.materialLimit)) }
        return await perform(.load, verb: "core.command.load_filament", args: args)
    }

    func unload() async -> PrusaCommandOutcome {
        await perform(.unload, verb: "core.command.unload_filament", args: [:])
    }

    private func perform(_ command: Command, verb: String, args: [String: String]) async -> PrusaCommandOutcome {
        guard !isBusy else { return .refused(Self.busyReason) }
        runningCommand = command
        defer { runningCommand = nil }
        await refresh()
        guard connection == .online, device?.connected == true else { return .printerOffline }
        if isPrinting {
            return .refused(String(localized: "The printer is printing.", comment: "Why Load or Unload was refused on a Prusa printer: a print is running or paused."))
        }
        do {
            let reply = try await client.command(device: deviceID, verb: verb, args: args)
            guard reply.ok else {
                return .refused(String(localized: "The printer refused the command.", comment: "Why Load or Unload failed on a Prusa printer: Prusa Connect sent it and the printer said no."))
            }
            return .sent
        } catch {
            return .refused(Self.reason(for: error))
        }
    }

    // MARK: - Camera

    private func readCameras() async {
        guard let listed = try? await client.cameras() else { return }
        camerasRead = true
        let mine = listed.filter { $0.deviceID == deviceID }.map { camera in
            PrinterCamera(
                id: camera.name, name: camera.name, kind: .camera,
                snapshotPath: PrusaConnectClient.cameraPath(camera.name, stream: false), touchPath: nil, needsWake: false,
                streamPath: camera.stream == false ? nil : PrusaConnectClient.cameraPath(camera.name, stream: true))
        }
        if cameras != mine { cameras = mine }
    }

    func cameraFeed(for camera: PrinterCamera) -> CameraFeed {
        if let feed = cameraFeeds[camera.id] { return feed }
        let feed = makeCameraFeed()
        cameraFeeds[camera.id] = feed
        return feed
    }

    /// Shows exactly `shown`, stopping the rest.
    func showCameras(_ shown: [PrinterCamera]) {
        let ids = Set(shown.map(\.id))
        for (id, feed) in cameraFeeds where !ids.contains(id) { feed.stop() }
        for camera in shown where cameraFeed(for: camera).camera != camera {
            let client = client
            cameraFeed(for: camera).show(camera, request: { client.cameraRequest($0) }, wake: {})
        }
    }

    func stopCameras() {
        for feed in cameraFeeds.values { feed.stop() }
    }

    // MARK: - Reasons

    static var busyReason: String {
        String(localized: "The printer is busy with another command.",
               comment: "Why a command to a Bambu printer was refused: another command or a mount is still running.")
    }

    private static func reason(for error: Error) -> String {
        (error as? PrusaConnectError)?.message ?? PrusaConnectError.unreachable.message
    }
}
