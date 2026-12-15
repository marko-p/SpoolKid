//
//  BamBuddyPrinterService.swift
//  SpoolKid
//
//  Purpose: The live state of one Bambu printer reached through BamBuddy, owned
//  by `PrinterRegistry` while that printer is selected, as `PrinterService` is
//  for a U1. It polls the printer's status and slot assignments and decides
//  whether Mount (write a tag to a slot's spool) is available on this server.
//

//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

import Combine
import Foundation

nonisolated enum BamBuddyConnection: Equatable {
    case connecting
    case online
    case offline(String)
    case keyRefused
}

nonisolated enum MountAvailability: Equatable {
    case checking
    case available
    /// The user-facing reason Mount cannot be offered.
    case unavailable(String)

    /// What a scan or button says while the check has not finished.
    static var checkingNote: String {
        String(localized: "Still checking whether this printer can mount spools. Try again in a moment.", comment: "Note on the Spool page after scanning a Bambu slot tag while the printer's Mount availability is still being checked.")
    }
}

@MainActor
final class BamBuddyPrinterService: ObservableObject {
    /// The waits the service makes, injectable so tests do not sit through them.
    nonisolated struct Timing: Sendable {
        var statusInterval: Duration = .seconds(3)
        var readBackInterval: Duration = .seconds(1)
        var readBackLimit: Duration = .seconds(15)
        /// Load and Unload run the printer's motors and take far longer than a status change.
        var feedReadBackLimit: Duration = .seconds(120)
        var sleep: @Sendable (Duration) async throws -> Void
        /// The clock the read-back deadline is measured on; tests drive it by hand.
        var now: @Sendable () -> ContinuousClock.Instant = { ContinuousClock.now }

        static let live = Timing(sleep: { try await Task.sleep(for: $0) })
    }

    let printer: SavedPrinter
    let client: BamBuddyClient
    let timing: Timing

    @Published private(set) var connection: BamBuddyConnection = .connecting
    @Published private(set) var status: BamBuddyStatus?
    /// This printer's slot assignments only.
    @Published private(set) var assignments: [BamBuddySlotAssignment] = []
    @Published private(set) var mountAvailability: MountAvailability = .checking

    private var pollTask: Task<Void, Never>?

    /// True while a slot's tag or spool is being mounted; the printer must not be switched away then.
    @Published private(set) var isMounting = false

    /// The Load, Unload, re-read, drying or unassign command running now; nil when none.
    @Published private(set) var runningCommand: BambuCommand?

    var isBusy: Bool { isMounting || runningCommand != nil }

    init(printer: SavedPrinter, client: BamBuddyClient, timing: Timing = .live) {
        self.printer = printer
        self.client = client
        self.timing = timing
    }

    /// Starts polling: one refresh now, then one per `statusInterval` until `stop()` or `close()`.
    func start() {
        guard pollTask == nil else { return }
        let sleep = timing.sleep
        let interval = timing.statusInterval
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                await self.refresh()
                do { try await sleep(interval) } catch { return }
            }
        }
    }

    func stop() {
        pollTask?.cancel()
        pollTask = nil
    }

    func close() { stop() }

    func refresh() async {
        guard let link = printer.bambuddy else { return }
        do {
            let newStatus = try await client.status(printerID: link.printerID)
            let all = try await client.assignments()
            let mine = all.filter { $0.printerId == link.printerID }
            // A poll that finds nothing new must not redraw every observer.
            if status != newStatus { status = newStatus }
            if assignments != mine { assignments = mine }
            setConnection(.online)
        } catch {
            // A refresh the poll cancelled (stop, switch) says nothing about the server.
            guard !Task.isCancelled, !(error is CancellationError) else { return }
            switch error {
            case BamBuddyError.keyRefused: setConnection(.keyRefused)
            case let error as BamBuddyError: setConnection(.offline(error.message))
            default: setConnection(.offline(BamBuddyError.unreachable.message))
            }
        }
    }

    private func setConnection(_ new: BamBuddyConnection) {
        if connection != new { connection = new }
    }

    /// For readers other than the Printer tab (the scan hub, the Spool page, a guided session):
    /// fetches the status when none has arrived and runs the availability check when it has not
    /// finished, so a slot tag is never met with a Mount that is waiting for a tab nobody opened.
    func ensureMountReady(spools: [Spool]) async {
        if status == nil { await refresh() }
        if mountAvailability == .checking {
            await checkMountAvailability(newestSpool: BamBuddySpoolMatch.newest(in: spools))
        }
    }

    /// Decides whether Mount is available: BamBuddy must be in Spoolman mode with Spoolman
    /// connected, and its Spoolman must be the one SpoolKid reads (the newest spool here exists
    /// there with the same creation second).
    func checkMountAvailability(newestSpool: Spool?) async {
        if mountAvailability != .checking { mountAvailability = .checking }
        mountAvailability = await availability(newestSpool: newestSpool)
    }

    private func availability(newestSpool: Spool?) async -> MountAvailability {
        let spoolman: BamBuddySpoolmanStatus
        do { spoolman = try await client.spoolmanStatus() } catch {
            return .unavailable(Self.reason(for: error))
        }
        guard spoolman.enabled else {
            return .unavailable(String(localized: "BamBuddy isn't in Spoolman mode.",
                                       comment: "Why Mount is unavailable for a Bambu printer: BamBuddy's Spoolman mode is switched off."))
        }
        guard spoolman.connected else {
            return .unavailable(String(localized: "BamBuddy isn't connected to Spoolman.",
                                       comment: "Why Mount is unavailable for a Bambu printer: BamBuddy has Spoolman mode on but cannot reach its Spoolman."))
        }
        guard let newestSpool else {
            return .unavailable(String(localized: "No spools to check yet.",
                                       comment: "Why Mount is unavailable for a Bambu printer: SpoolKid has no spool to compare against BamBuddy's Spoolman yet."))
        }
        let notSpoolKids = MountAvailability.unavailable(
            String(localized: "BamBuddy's Spoolman isn't SpoolKid's.",
                   comment: "Why Mount is unavailable for a Bambu printer: BamBuddy reads a different Spoolman than the one SpoolKid uses."))
        do {
            let remote = try await client.spool(id: newestSpool.id)
            return BamBuddySpoolMatch.matches(remote, registered: newestSpool.registered) ? .available : notSpoolKids
        } catch BamBuddyError.notFound {
            return notSpoolKids
        } catch {
            return .unavailable(Self.reason(for: error))
        }
    }

    /// Assigns the spool to the slot through BamBuddy and reports `.confirmed` only once the
    /// printer's own status shows the spool's material and color there and BamBuddy records the
    /// assignment: its 200 alone proves nothing. Offline at any point is never success.
    func mount(spool: Spool, into slot: BambuSlot) async -> MountOutcome {
        guard !isBusy else {
            return .refused(String(localized: "The printer is busy with another command.",
                                   comment: "Why a command to a Bambu printer was refused: another command or a mount is still running."))
        }
        guard let link = printer.bambuddy else { return .notConfirmed }
        isMounting = true
        defer { isMounting = false }

        do {
            let fresh = try await client.status(printerID: link.printerID)
            if status != fresh { status = fresh }
            guard fresh.connected else { return .printerOffline }
        } catch {
            return .refused(Self.reason(for: error))
        }

        let remote: BamBuddySpool
        do {
            remote = try await client.spool(id: spool.id)
        } catch BamBuddyError.notFound {
            return .notSameSpoolman
        } catch {
            return .refused(Self.reason(for: error))
        }
        guard BamBuddySpoolMatch.matches(remote, registered: spool.registered) else { return .notSameSpoolman }

        do {
            try await client.assign(spoolID: spool.id, printerID: link.printerID, slot: slot)
        } catch {
            await refresh()
            return .refused(Self.reason(for: error))
        }

        let read = await readBack(printerID: link.printerID, limit: timing.readBackLimit,
                                  stopsWhenOffline: false, needsAssignments: true) { polled, mine in
            MountReadBack.isConfirmed(status: polled, slot: slot, spool: remote, assignments: mine,
                                      spoolID: spool.id, printerID: link.printerID)
        }
        return read == .confirmed ? .confirmed : .notConfirmed
    }

    /// Polls the printer until `isConfirmed` holds, the limit passes, or (when `stopsWhenOffline`)
    /// the printer reports offline. A failed poll is not fatal: the next one may see the printer.
    private func readBack(printerID: Int, limit: Duration, stopsWhenOffline: Bool, needsAssignments: Bool,
                          isConfirmed: (BamBuddyStatus, [BamBuddySlotAssignment]) -> Bool) async -> BambuCommandOutcome {
        let deadline = timing.now() + limit
        while timing.now() < deadline {
            if let polled = try? await client.status(printerID: printerID) {
                if needsAssignments {
                    if let all = try? await client.assignments() {
                        let mine = all.filter { $0.printerId == printerID }
                        status = polled
                        assignments = mine
                        if stopsWhenOffline && !polled.connected { return .printerOffline }
                        if isConfirmed(polled, mine) { return .confirmed }
                    }
                } else {
                    status = polled
                    if stopsWhenOffline && !polled.connected { return .printerOffline }
                    if isConfirmed(polled, assignments) { return .confirmed }
                }
            }
            do { try await timing.sleep(timing.readBackInterval) } catch { return .notConfirmed }
        }
        return .notConfirmed
    }

    // MARK: - Commands

    /// Loads the slot's filament into the extruder; another loaded slot is unloaded first, and
    /// Load is not sent unless that unload is confirmed.
    func load(_ slot: BambuSlot) async -> BambuCommandOutcome {
        await perform(.load(slot)) { link, fresh in
            var unloadedFirst = false
            if let loaded = fresh.loadedSlot, loaded != slot {
                if let failure = await self.send({ try await self.client.unload(printerID: link.printerID) }) { return failure }
                let unloaded = await self.readBack(printerID: link.printerID, limit: self.timing.feedReadBackLimit,
                                                   stopsWhenOffline: true, needsAssignments: false) { polled, _ in polled.isNothingLoaded }
                guard unloaded == .confirmed else { return unloaded }
                unloadedFirst = true
            }
            let trayID = slot.trayID(in: self.status?.units ?? fresh.units)
            if let failure = await self.send({ try await self.client.load(printerID: link.printerID, trayID: trayID) }) {
                // The earlier filament really is out; say so when the Load itself is refused.
                if unloadedFirst, case .refused(let text) = failure {
                    let note = String(localized: "The filament that was loaded before has been unloaded.",
                                      comment: "Added to the message when a Bambu printer's Load is refused after the earlier filament was already unloaded first.")
                    return .refused(text + "\n" + note)
                }
                return failure
            }
            return await self.readBack(printerID: link.printerID, limit: self.timing.feedReadBackLimit,
                                       stopsWhenOffline: true, needsAssignments: false) { polled, _ in polled.loadedSlot == slot }
        }
    }

    func unload() async -> BambuCommandOutcome {
        await perform(.unload) { link, fresh in
            if fresh.isNothingLoaded {
                return .refused(String(localized: "Nothing is loaded.",
                                       comment: "Why Unload on a Bambu printer was refused: the printer reports no filament loaded."))
            }
            if let failure = await self.send({ try await self.client.unload(printerID: link.printerID) }) { return failure }
            return await self.readBack(printerID: link.printerID, limit: self.timing.feedReadBackLimit,
                                       stopsWhenOffline: true, needsAssignments: false) { polled, _ in polled.isNothingLoaded }
        }
    }

    /// Asks the printer to read every filled slot's RFID tag again. The printer gives no signal
    /// that a re-read finished, so success is `.sent`.
    func rereadTags() async -> BambuCommandOutcome {
        await perform(.reread) { link, fresh in
            for slot in fresh.rereadSlots() {
                if let failure = await self.rereadFailure(slot, link: link, units: fresh.units) { return failure }
            }
            if let failure = await self.send({ try await self.client.refreshStatus(printerID: link.printerID) }) { return failure }
            return .sent
        }
    }

    func rereadTag(_ slot: BambuSlot) async -> BambuCommandOutcome {
        guard !slot.isExternal else {
            return .refused(String(localized: "The external spool has no RFID tag to re-read.",
                                   comment: "Why re-reading a tag was refused: the external spool holder of a Bambu printer has no RFID reader."))
        }
        return await perform(.reread) { link, fresh in
            if let failure = await self.rereadFailure(slot, link: link, units: fresh.units) { return failure }
            if let failure = await self.send({ try await self.client.refreshStatus(printerID: link.printerID) }) { return failure }
            return .sent
        }
    }

    private func rereadFailure(_ slot: BambuSlot, link: BambuddyLink, units: [BamBuddyAmsUnit]) async -> BambuCommandOutcome? {
        do {
            try await client.rereadSlot(printerID: link.printerID, ams: slot.ams, slot: slot.tray)
            return nil
        } catch {
            let name = slot.name(in: units)
            let reason = Self.commandReason(error)
            return .refused(String(localized: "Couldn't re-read the tag in \(name): \(reason)",
                                   comment: "Why re-reading a Bambu slot's RFID tag failed. First %@ is the slot, for example AMS 1 · Slot 3; second is the reason."))
        }
    }

    func startDrying(unitID: Int, tempC: Int, hours: Int) async -> BambuCommandOutcome {
        await perform(.drying(unitID: unitID)) { link, _ in
            if let failure = await self.send({ try await self.client.startDrying(printerID: link.printerID, ams: unitID, tempC: tempC, hours: hours) }) { return failure }
            return await self.readBack(printerID: link.printerID, limit: self.timing.readBackLimit,
                                       stopsWhenOffline: true, needsAssignments: false) { polled, _ in
                polled.units.first { $0.id == unitID }?.dryer?.isDrying == true
            }
        }
    }

    func stopDrying(unitID: Int) async -> BambuCommandOutcome {
        await perform(.drying(unitID: unitID)) { link, _ in
            if let failure = await self.send({ try await self.client.stopDrying(printerID: link.printerID, ams: unitID) }) { return failure }
            return await self.readBack(printerID: link.printerID, limit: self.timing.readBackLimit,
                                       stopsWhenOffline: true, needsAssignments: false) { polled, _ in
                polled.units.first { $0.id == unitID }?.dryer?.isDrying == false
            }
        }
    }

    /// Clears the slot's spool record in BamBuddy; confirmed when the record is gone.
    func removeAssignment(_ slot: BambuSlot) async -> BambuCommandOutcome {
        // Only BamBuddy's record changes, so an offline printer does not stop it.
        await perform(.removing(slot), needsPrinter: false) { link, _ in
            guard let record = self.assignments.first(where: { $0.amsId == slot.ams && $0.trayId == slot.tray }) else {
                return .refused(String(localized: "BamBuddy has no spool recorded in this slot.",
                                       comment: "Why removing a spool from a Bambu printer slot was refused: BamBuddy holds no assignment for the slot."))
            }
            if let failure = await self.send({ try await self.client.removeAssignment(spoolID: record.spoolmanSpoolId) }) { return failure }
            return await self.readBack(printerID: link.printerID, limit: self.timing.readBackLimit,
                                       stopsWhenOffline: false, needsAssignments: true) { _, mine in
                !mine.contains { $0.amsId == slot.ams && $0.trayId == slot.tray }
            }
        }
    }

    /// The shared start of every command: refused while another runs, offline stops it before
    /// anything is sent, and `runningCommand` is set for the whole run.
    private func perform(_ command: BambuCommand, needsPrinter: Bool = true,
                         _ body: (BambuddyLink, BamBuddyStatus) async -> BambuCommandOutcome) async -> BambuCommandOutcome {
        guard !isBusy else {
            return .refused(String(localized: "The printer is busy with another command.",
                                   comment: "Why a command to a Bambu printer was refused: another command or a mount is still running."))
        }
        guard let link = printer.bambuddy else {
            return .refused(String(localized: "This printer isn't linked to BamBuddy.",
                                   comment: "Why a command to a Bambu printer was refused: the saved printer has no BamBuddy link."))
        }
        runningCommand = command
        defer { runningCommand = nil }

        let fresh: BamBuddyStatus
        do {
            fresh = try await client.status(printerID: link.printerID)
            if status != fresh { status = fresh }
            guard fresh.connected || !needsPrinter else { return .printerOffline }
        } catch {
            return .refused(Self.reason(for: error))
        }
        return await body(link, fresh)
    }

    /// Runs the request; nil when it went out, else the outcome that ends the command.
    private func send(_ request: () async throws -> Void) async -> BambuCommandOutcome? {
        do { try await request(); return nil } catch {
            await refresh()
            return .refused(Self.commandReason(error))
        }
    }

    private static func commandReason(_ error: Error) -> String {
        if case BamBuddyError.forbidden = error {
            return String(localized: "Your BamBuddy API key isn't allowed to control the printer.",
                          comment: "Why a command to a Bambu printer was refused: BamBuddy answered 403, the API key lacks the printer-control permission.")
        }
        return reason(for: error)
    }

    private static func reason(for error: Error) -> String {
        (error as? BamBuddyError)?.message ?? BamBuddyError.unreachable.message
    }

    #if DEBUG
    func setMountingForTesting(_ value: Bool) { isMounting = value }
    #endif
}
