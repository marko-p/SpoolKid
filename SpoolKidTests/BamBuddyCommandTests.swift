//
//  BamBuddyCommandTests.swift
//  SpoolKidTests
//
//  Purpose: Load, Unload, RFID re-read, drying and unassign against
//  StubURLProtocol: each is confirmed from the printer's own status read back
//  afterwards; a sent command is never reported as confirmed.
//
//  Nested in `ServerWebPageWiringTests` so these share its serialization:
//  `StubURLProtocol.handler` is one global.
//

import Foundation
import Testing
@testable import SpoolKid

nonisolated private final class CommandLog: @unchecked Sendable {
    private let lock = NSLock()
    private var _requests: [String] = []
    private var _statusCalls = 0
    /// "METHOD path?query" of every request that is not a status or assignments poll, in order.
    var requests: [String] { lock.withLock { _requests } }
    func add(_ request: String) { lock.withLock { _requests.append(request) } }
    func nextStatusCall() -> Int { lock.withLock { _statusCalls += 1; return _statusCalls } }
}

nonisolated private final class CommandClock: @unchecked Sendable {
    private let lock = NSLock()
    private let start = ContinuousClock.now
    private var elapsed: Duration = .zero
    func now() -> ContinuousClock.Instant { lock.withLock { start + elapsed } }
    func advance(_ by: Duration) { lock.withLock { elapsed += by } }
}

nonisolated private enum CommandStub {
    static let statusPath = "/api/v1/printers/2/status"
    static let assignmentsPath = "/api/v1/spoolman/inventory/slot-assignments/all"

    static func json(_ body: String, status: Int = 200) -> StubURLProtocol.Reply {
        .init(status: status, contentType: "application/json", body: body)
    }

    /// Unit 0 (two filled trays), unit 128 (an AMS HT, one tray), `tray_now` as given.
    static func status(connected: Bool = true, trayNow: Int? = 255, dryStatus: Int = 0, htDrying: Int = 0) -> String {
        #"{"connected": \#(connected), "state": "IDLE", "tray_now": \#(trayNow.map(String.init) ?? "null"), "ams": [{"id": 0, "humidity": 20, "is_ams_ht": false, "ams_type": 1, "dry_status": \#(dryStatus), "tray": [{"id": 0, "tray_color": "F95959FF", "tray_type": "PLA", "exists": true}, {"id": 1, "tray_color": "2850E0FF", "tray_type": "PETG", "exists": true}, {"id": 2, "tray_color": "", "tray_type": "", "exists": false}]}, {"id": 128, "humidity": 30, "is_ams_ht": true, "ams_type": 4, "dry_status": \#(htDrying), "dry_target_temp": 45, "tray": [{"id": 0, "tray_color": "00FF00FF", "tray_type": "PLA", "exists": true}]}], "vt_tray": [{"id": 254, "tray_color": "00000000", "tray_type": "", "exists": null}]}"#
    }

    static let slotOne = #"[{"printer_id": 2, "ams_id": 0, "tray_id": 1, "spoolman_spool_id": 48}]"#

    /// Routes polls (status asked with the 1-based call number) and records every command request.
    static func route(log: CommandLog, status: @escaping @Sendable (Int) -> String,
                      assignments: @escaping @Sendable (Int) -> String = { _ in "[]" },
                      command: @escaping @Sendable (String) -> StubURLProtocol.Reply = { _ in json("{}") }) {
        StubURLProtocol.handler = { request in
            let url = request.url
            let path = url?.path ?? ""
            if path == statusPath && request.httpMethod == "GET" { return json(status(log.nextStatusCall())) }
            if path == assignmentsPath { return json(assignments(log.nextStatusCall())) }
            let query = url?.query.map { "?" + $0 } ?? ""
            let line = "\(request.httpMethod ?? "GET") \(path)\(query)"
            log.add(line)
            return command(line)
        }
    }
}

extension ServerWebPageWiringTests {
    @MainActor @Suite struct BamBuddyCommandTests {
        private func service(clock: CommandClock = CommandClock()) -> BamBuddyPrinterService {
            let printer = SavedPrinter(
                id: UUID(), name: "X1C", address: StubURLProtocol.baseUrl, model: .snapmakerU1,
                aceFirstSide: .left, aceFillOrder: .acrossFirst,
                bambuddy: BambuddyLink(printerID: 2, serial: "S", modelName: "X1C"))
            let client = BamBuddyClient(address: StubURLProtocol.baseUrl, apiKey: "bb_test", session: StubURLProtocol.session())
            return BamBuddyPrinterService(printer: printer, client: client,
                                          timing: .init(sleep: { clock.advance($0) }, now: { clock.now() }))
        }

        private let slotOne = BambuSlot(ams: 0, tray: 1)

        @Test func loadConfirmedWhenTrayNowNamesTheSlot() async {
            let log = CommandLog()
            CommandStub.route(log: log, status: { $0 == 1 ? CommandStub.status() : CommandStub.status(trayNow: 1) })
            let svc = service()
            let outcome = await svc.load(slotOne)
            #expect(outcome == .confirmed)
            #expect(log.requests == ["POST /api/v1/printers/2/ams/load?tray_id=1"])
            #expect(svc.runningCommand == nil)
        }

        @Test func loadNotConfirmedWhenTrayNowNeverChanges() async {
            let log = CommandLog()
            CommandStub.route(log: log, status: { _ in CommandStub.status() })
            #expect(await service().load(slotOne) == .notConfirmed)
            #expect(log.requests.count == 1)
        }

        @Test func loadOfflineDuringReadBackIsNotConfirmed() async {
            let log = CommandLog()
            CommandStub.route(log: log, status: { $0 == 1 ? CommandStub.status() : CommandStub.status(connected: false, trayNow: 1) })
            #expect(await service().load(slotOne) == .printerOffline)
        }

        @Test func loadUnloadsTheLoadedSlotFirst() async {
            let log = CommandLog()
            // Call 1 the pre-check (slot 0 loaded), call 2 the unload read-back (none), call 3 the load read-back.
            CommandStub.route(log: log, status: { n in
                switch n { case 1: CommandStub.status(trayNow: 0)
                case 2: CommandStub.status()
                default: CommandStub.status(trayNow: 1) }
            })
            #expect(await service().load(slotOne) == .confirmed)
            #expect(log.requests == ["POST /api/v1/printers/2/ams/unload", "POST /api/v1/printers/2/ams/load?tray_id=1"])
        }

        @Test func loadStopsWhenTheUnloadIsNotConfirmed() async {
            let log = CommandLog()
            CommandStub.route(log: log, status: { _ in CommandStub.status(trayNow: 0) })
            #expect(await service().load(slotOne) == .notConfirmed)
            #expect(log.requests == ["POST /api/v1/printers/2/ams/unload"])
        }

        @Test func unloadConfirmedWhenNothingLoaded() async {
            let log = CommandLog()
            CommandStub.route(log: log, status: { $0 == 1 ? CommandStub.status(trayNow: 0) : CommandStub.status() })
            #expect(await service().unload() == .confirmed)
            #expect(log.requests == ["POST /api/v1/printers/2/ams/unload"])
        }

        @Test func unloadIsNotConfirmedWhenTrayNowIsUnknownDuringTheReadBack() async {
            let log = CommandLog()
            CommandStub.route(log: log, status: { $0 == 1 ? CommandStub.status(trayNow: 0) : CommandStub.status(trayNow: nil) })
            #expect(await service().unload() == .notConfirmed)
        }

        @Test func unloadWithNothingLoadedIsRefusedAndSendsNothing() async {
            let log = CommandLog()
            CommandStub.route(log: log, status: { _ in CommandStub.status() })
            #expect(await service().unload() == .refused("Nothing is loaded."))
            #expect(log.requests.isEmpty)
        }

        @Test func loadsUnloadFirstIsNotConfirmedWhenTrayNowIsUnknown() async {
            let log = CommandLog()
            CommandStub.route(log: log, status: { $0 == 1 ? CommandStub.status(trayNow: 0) : CommandStub.status(trayNow: nil) })
            #expect(await service().load(slotOne) == .notConfirmed)
            #expect(log.requests == ["POST /api/v1/printers/2/ams/unload"])
        }

        @Test func aRefusedLoadAfterAConfirmedUnloadSaysTheOldFilamentIsOut() async {
            let log = CommandLog()
            CommandStub.route(log: log, status: { $0 == 1 ? CommandStub.status(trayNow: 0) : CommandStub.status() },
                              command: { $0.contains("/load") ? CommandStub.json(#"{"detail":"nope"}"#, status: 500) : CommandStub.json("{}") })
            guard case .refused(let text) = await service().load(slotOne) else { Issue.record("expected refused"); return }
            #expect(text.hasSuffix("The filament that was loaded before has been unloaded."))
        }

        @Test func mountIsRefusedWhileACommandRuns() async {
            let log = CommandLog()
            CommandStub.route(log: log, status: { _ in CommandStub.status() })
            let svc = service()
            svc.setMountingForTesting(true)
            let spool = Spool(id: 48, filament: Filament(id: 1, name: "F", material: "PLA", vendor: nil, colorHex: "33CC66"),
                              registered: nil, extra: [:], statusId: nil, externalId: nil, purchaseDate: nil)
            guard case .refused = await svc.mount(spool: spool, into: slotOne) else { Issue.record("expected refused"); return }
            #expect(log.requests.isEmpty)
        }

        @Test func removeAssignmentIsConfirmedWhileThePrinterIsOffline() async {
            let log = CommandLog()
            CommandStub.route(log: log, status: { _ in CommandStub.status(connected: false) },
                              assignments: { $0 <= 2 ? CommandStub.slotOne : "[]" })
            let svc = service()
            await svc.refresh()
            #expect(await svc.removeAssignment(slotOne) == .confirmed)
            #expect(log.requests == ["DELETE /api/v1/spoolman/inventory/slot-assignments/48"])
        }

        @Test func rereadTagsSendsFilledSlotsThenRefreshStatusAndReportsSent() async {
            let log = CommandLog()
            CommandStub.route(log: log, status: { _ in CommandStub.status() })
            let outcome = await service().rereadTags()
            #expect(outcome == .sent)
            #expect(log.requests == [
                "POST /api/v1/printers/2/ams/0/slot/0/refresh",
                "POST /api/v1/printers/2/ams/0/slot/1/refresh",
                "POST /api/v1/printers/2/ams/128/slot/0/refresh",
                "POST /api/v1/printers/2/refresh-status",
            ])
        }

        @Test func rereadTagReportsSentForOneSlot() async {
            let log = CommandLog()
            CommandStub.route(log: log, status: { _ in CommandStub.status() })
            #expect(await service().rereadTag(BambuSlot(ams: 128, tray: 0)) == .sent)
            #expect(log.requests == ["POST /api/v1/printers/2/ams/128/slot/0/refresh", "POST /api/v1/printers/2/refresh-status"])
        }

        @Test func rereadOfTheExternalSlotIsRefused() async {
            let log = CommandLog()
            CommandStub.route(log: log, status: { _ in CommandStub.status() })
            guard case .refused = await service().rereadTag(.external) else { Issue.record("expected refused"); return }
            #expect(log.requests.isEmpty)
        }

        @Test func aForbiddenStatusCheckKeepsBamBuddysOwnText() async {
            StubURLProtocol.handler = { _ in CommandStub.json(#"{"detail":"Missing permission"}"#, status: 403) }
            let outcome = await service().unload()
            #expect(outcome == .refused(BamBuddyError.forbidden("Missing permission").message))
        }

        @Test func loadDoesNotPollAssignments() async {
            let log = CommandLog()
            nonisolated(unsafe) var assignmentPolls = 0
            CommandStub.route(log: log, status: { $0 == 1 ? CommandStub.status() : CommandStub.status(trayNow: 1) },
                              assignments: { _ in assignmentPolls += 1; return "[]" })
            #expect(await service().load(slotOne) == .confirmed)
            #expect(assignmentPolls == 0)
        }

        @Test func rereadOfflineSendsNothing() async {
            let log = CommandLog()
            CommandStub.route(log: log, status: { _ in CommandStub.status(connected: false) })
            #expect(await service().rereadTags() == .printerOffline)
            #expect(log.requests.isEmpty)
        }

        @Test func rereadStopsAtTheFirstRefusalAndNamesTheSlot() async {
            let log = CommandLog()
            CommandStub.route(log: log, status: { _ in CommandStub.status() },
                              command: { $0.contains("/ams/0/slot/1/") ? CommandStub.json(#"{"detail":"nope"}"#, status: 500) : CommandStub.json("{}") })
            let outcome = await service().rereadTags()
            guard case .refused(let text) = outcome else { Issue.record("expected refused, got \(outcome)"); return }
            #expect(text.contains("AMS 1 · Slot 2"))
            #expect(log.requests == ["POST /api/v1/printers/2/ams/0/slot/0/refresh", "POST /api/v1/printers/2/ams/0/slot/1/refresh"])
        }

        @Test func dryingStartConfirmedByDryState() async {
            let log = CommandLog()
            CommandStub.route(log: log, status: { $0 == 1 ? CommandStub.status() : CommandStub.status(htDrying: 2) })
            #expect(await service().startDrying(unitID: 128, tempC: 45, hours: 4) == .confirmed)
            #expect(log.requests == ["POST /api/v1/printers/2/drying/start?ams_id=128&temp=45&duration=4"])
        }

        @Test func dryingStopConfirmedWhenNotDrying() async {
            let log = CommandLog()
            CommandStub.route(log: log, status: { $0 == 1 ? CommandStub.status(htDrying: 2) : CommandStub.status() })
            #expect(await service().stopDrying(unitID: 128) == .confirmed)
            #expect(log.requests == ["POST /api/v1/printers/2/drying/stop?ams_id=128"])
        }

        @Test func dryingNotConfirmedWhenItNeverStarts() async {
            let log = CommandLog()
            CommandStub.route(log: log, status: { _ in CommandStub.status() })
            #expect(await service().startDrying(unitID: 128, tempC: 45, hours: 4) == .notConfirmed)
        }

        @Test func forbiddenNamesPrinterControl() async {
            let log = CommandLog()
            CommandStub.route(log: log, status: { _ in CommandStub.status(trayNow: 0) },
                              command: { _ in CommandStub.json(#"{"detail":"Missing permission"}"#, status: 403) })
            let outcome = await service().unload()
            #expect(outcome == .refused("Your BamBuddy API key isn't allowed to control the printer."))
        }

        @Test func aSecondCommandWhileBusyIsRefused() async {
            let log = CommandLog()
            CommandStub.route(log: log, status: { _ in CommandStub.status() })
            let svc = service()
            svc.setMountingForTesting(true)
            guard case .refused = await svc.unload() else { Issue.record("expected refused"); return }
            #expect(log.requests.isEmpty)
            #expect(svc.isBusy)
        }

        @Test func isBusyWhileACommandRuns() async {
            let log = CommandLog()
            CommandStub.route(log: log, status: { _ in CommandStub.status() })
            let svc = service()
            #expect(!svc.isBusy)
            _ = await svc.unload()
            #expect(!svc.isBusy)
        }

        @Test func removeAssignmentConfirmedWhenTheRecordIsGone() async {
            let log = CommandLog()
            CommandStub.route(log: log, status: { _ in CommandStub.status() },
                              assignments: { $0 <= 2 ? CommandStub.slotOne : "[]" })
            let svc = service()
            await svc.refresh()
            #expect(svc.assignments.count == 1)
            #expect(await svc.removeAssignment(slotOne) == .confirmed)
            #expect(log.requests == ["DELETE /api/v1/spoolman/inventory/slot-assignments/48"])
            #expect(svc.assignments.isEmpty)
        }

        @Test func removeAssignmentWithoutARecordIsRefused() async {
            let log = CommandLog()
            CommandStub.route(log: log, status: { _ in CommandStub.status() })
            guard case .refused = await service().removeAssignment(slotOne) else { Issue.record("expected refused"); return }
            #expect(log.requests.isEmpty)
        }

        @Test func theAlertSaysSentNotConfirmedOnlyWhenNothingShowed() {
            #expect(BambuCommandOutcome.sent.alertTitle != BambuCommandOutcome.notConfirmed.alertTitle)
            #expect(BambuCommandOutcome.confirmed.alertMessage == nil)
            #expect(BambuCommandOutcome.refused("x").alertMessage == "x")
            #expect(BambuCommandOutcome.printerOffline.alertMessage?.isEmpty == false)
        }
    }
}
