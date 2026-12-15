//
//  BamBuddyMountTests.swift
//  SpoolKidTests
//
//  Purpose: Mount's read-back against StubURLProtocol: success only when the
//  printer's status shows the spool and BamBuddy records it; offline, a
//  different Spoolman, a refusal and a silent no-op are never success.
//
//  Nested in `ServerWebPageWiringTests` so these share its serialization:
//  `StubURLProtocol.handler` is one global.
//

import Foundation
import Testing
@testable import SpoolKid

nonisolated private final class MountLog: @unchecked Sendable {
    private let lock = NSLock()
    private var _posts: [String] = []
    private var _statusCalls = 0
    var posts: [String] { lock.withLock { _posts } }
    func addPost(_ body: String) { lock.withLock { _posts.append(body) } }
    func nextStatusCall() -> Int { lock.withLock { _statusCalls += 1; return _statusCalls } }
}

/// A hand-driven clock: the fake sleep and a slow stub request both advance it.
nonisolated private final class FakeClock: @unchecked Sendable {
    private let lock = NSLock()
    private let start = ContinuousClock.now
    private var elapsed: Duration = .zero
    func now() -> ContinuousClock.Instant { lock.withLock { start + elapsed } }
    func advance(_ by: Duration) { lock.withLock { elapsed += by } }
}

nonisolated private enum MountStub {
    static let statusPath = "/api/v1/printers/2/status"
    static let assignmentsPath = "/api/v1/spoolman/inventory/slot-assignments/all"
    static let assignPath = "/api/v1/spoolman/inventory/slot-assignments"
    static let spoolPath = "/api/v1/spoolman/inventory/spools/48"

    static func json(_ body: String, status: Int = 200) -> StubURLProtocol.Reply {
        .init(status: status, contentType: "application/json", body: body)
    }

    /// A status with tray 2 holding `type` in `color` (or empty when nil) and the given connection.
    static func status(connected: Bool = true, type: String? = nil, color: String = "") -> String {
        #"{"connected": \#(connected), "state": "IDLE", "ams": [{"id": 0, "humidity": null, "temp": 24.0, "is_ams_ht": false, "tray": [{"id": 2, "tray_color": "\#(color)", "tray_type": "\#(type ?? "")", "tray_sub_brands": "", "exists": \#(type != nil)}]}], "vt_tray": [{"id": 254, "tray_color": "00000000", "tray_type": "", "exists": null}]}"#
    }

    static let slotTwo = #"[{"printer_id": 2, "ams_id": 0, "tray_id": 2, "spoolman_spool_id": 48}]"#

    static func spool(rgba: String = "33CC66FF", created: String = "2026-12-11T00:30:16Z") -> String {
        #"{"id": 48, "material": "PLA", "rgba": "\#(rgba)", "created_at": "\#(created)"}"#
    }

    /// Routes the endpoints; `status` is asked with the 1-based status call number.
    static func route(log: MountLog, status: @escaping @Sendable (Int) -> String,
                      spool: StubURLProtocol.Reply = json(spool()),
                      assign: StubURLProtocol.Reply = json("{}"),
                      assignments: @escaping @Sendable (Int) -> String = { _ in slotTwo }) {
        StubURLProtocol.handler = { request in
            let url = request.url?.absoluteString ?? ""
            switch url.replacingOccurrences(of: StubURLProtocol.baseUrl, with: "") {
            case statusPath:
                return json(status(log.nextStatusCall()))
            case assignmentsPath:
                return json(assignments(log.nextStatusCall()))
            case spoolPath:
                return spool
            case assignPath where request.httpMethod == "POST":
                let body = request.httpBody ?? request.httpBodyStream.map { stream -> Data in
                    stream.open(); defer { stream.close() }
                    var data = Data(); var buffer = [UInt8](repeating: 0, count: 1024)
                    while stream.hasBytesAvailable {
                        let n = stream.read(&buffer, maxLength: buffer.count)
                        if n <= 0 { break }
                        data.append(buffer, count: n)
                    }
                    return data
                } ?? Data()
                log.addPost(String(decoding: body, as: UTF8.self))
                return assign
            default:
                return json(#"{"detail":"no route"}"#, status: 404)
            }
        }
    }
}

extension ServerWebPageWiringTests {
    @MainActor @Suite struct BamBuddyMountTests {
        private let slot = BambuSlot(ams: 0, tray: 2)
        private let created = Date(timeIntervalSince1970: 1_796_949_016)

        private func service(clock: FakeClock = FakeClock()) -> BamBuddyPrinterService {
            let printer = SavedPrinter(
                id: UUID(), name: "X1C", address: StubURLProtocol.baseUrl, model: .snapmakerU1,
                aceFirstSide: .left, aceFillOrder: .acrossFirst,
                bambuddy: BambuddyLink(printerID: 2, serial: "S", modelName: "X1C"))
            let client = BamBuddyClient(address: StubURLProtocol.baseUrl, apiKey: "bb_test", session: StubURLProtocol.session())
            return BamBuddyPrinterService(printer: printer, client: client, timing: .init(sleep: { clock.advance($0) }, now: { clock.now() }))
        }

        private func spool(registered: Date? = nil) -> Spool {
            Spool(id: 48, filament: Filament(id: 1, name: "F", material: "PLA", vendor: nil, colorHex: "33CC66"),
                  registered: registered ?? created, extra: [:], statusId: nil, externalId: nil, purchaseDate: nil)
        }

        private let taken = MountStub.status(type: "PLA", color: "33CC66FF")

        @Test func confirmedOnReadBack() async {
            let log = MountLog()
            let taken = taken
            MountStub.route(log: log, status: { $0 == 1 ? MountStub.status() : taken })
            let svc = service()
            let outcome = await svc.mount(spool: spool(), into: slot)
            #expect(outcome == .confirmed)
            #expect(outcome.message == nil)
            #expect(log.posts.count == 1)
            #expect(svc.status?.tray(at: slot)?.material == "PLA")
            #expect(svc.assignments.map(\.spoolmanSpoolId) == [48])
            #expect(!svc.isMounting)
        }

        @Test func alphaIgnoredInColour() async {
            let log = MountLog()
            MountStub.route(log: log, status: { $0 == 1 ? MountStub.status() : MountStub.status(type: "pla", color: "33cc6600") })
            #expect(await service().mount(spool: spool(), into: slot) == .confirmed)
        }

        @Test func alreadyMatchingSlotConfirmsOnRecord() async {
            let log = MountLog()
            let taken = taken
            MountStub.route(log: log, status: { _ in taken })
            #expect(await service().mount(spool: spool(), into: slot) == .confirmed)
            #expect(log.posts.count == 1)
        }

        @Test func offlineBeforeSendsNothing() async {
            let log = MountLog()
            MountStub.route(log: log, status: { _ in MountStub.status(connected: false) })
            let svc = service()
            let outcome = await svc.mount(spool: spool(), into: slot)
            #expect(outcome == .printerOffline)
            #expect(outcome.message?.isEmpty == false)
            #expect(log.posts.isEmpty)
            #expect(!svc.isMounting)
        }

        @Test func offlineDuringReadBackIsNotConfirmed() async {
            let log = MountLog()
            let taken = MountStub.status(connected: false, type: "PLA", color: "33CC66FF")
            MountStub.route(log: log, status: { $0 == 1 ? MountStub.status() : taken })
            let outcome = await service().mount(spool: spool(), into: slot)
            #expect(outcome == .notConfirmed)
            #expect(log.posts.count == 1)
        }

        @Test func notConfirmedAfterLimit() async {
            let log = MountLog()
            MountStub.route(log: log, status: { _ in MountStub.status() })
            let svc = service()
            let outcome = await svc.mount(spool: spool(), into: slot)
            #expect(outcome == .notConfirmed)
            #expect(outcome.message?.isEmpty == false)
            #expect(!svc.isMounting)
        }

        @Test func readBackStopsAtDeadline() async {
            let log = MountLog()
            let clock = FakeClock()
            let counter = MountLog()
            let spoolReply = MountStub.json(MountStub.spool())
            StubURLProtocol.handler = { request in
                let path = (request.url?.absoluteString ?? "").replacingOccurrences(of: StubURLProtocol.baseUrl, with: "")
                switch path {
                case MountStub.statusPath where counter.nextStatusCall() == 1:
                    return MountStub.json(MountStub.status())
                case MountStub.spoolPath:
                    return spoolReply
                case MountStub.assignPath where request.httpMethod == "POST":
                    log.addPost("post")
                    return MountStub.json("{}")
                default:
                    clock.advance(.seconds(10))
                    log.addPost("failed")
                    return MountStub.json(#"{"detail":"down"}"#, status: 500)
                }
            }
            let outcome = await service(clock: clock).mount(spool: spool(), into: slot)
            #expect(outcome == .notConfirmed)
            #expect(log.posts.filter { $0 == "failed" }.count <= 2)
        }

        @Test func wrongMaterialOrMissingColourIsNotConfirmed() async {
            let log = MountLog()
            MountStub.route(log: log, status: { _ in MountStub.status(type: "PETG", color: "33CC66FF") })
            #expect(await service().mount(spool: spool(), into: slot) == .notConfirmed)
            MountStub.route(log: MountLog(), status: { _ in MountStub.status(type: "PLA", color: "") })
            #expect(await service().mount(spool: spool(), into: slot) == .notConfirmed)
        }

        @Test func unknownSpoolIsNotSameSpoolman() async {
            let log = MountLog()
            MountStub.route(log: log, status: { _ in MountStub.status() },
                            spool: MountStub.json(#"{"detail":"Spool not found"}"#, status: 404))
            #expect(await service().mount(spool: spool(), into: slot) == .notSameSpoolman)
            #expect(log.posts.isEmpty)
        }

        @Test func differentRegisteredIsNotSameSpoolman() async {
            let log = MountLog()
            MountStub.route(log: log, status: { _ in MountStub.status() })
            let outcome = await service().mount(spool: spool(registered: created.addingTimeInterval(60)), into: slot)
            #expect(outcome == .notSameSpoolman)
            #expect(log.posts.isEmpty)
        }

        @Test func forbiddenMountIsRefusedWithText() async {
            let log = MountLog()
            MountStub.route(log: log, status: { _ in MountStub.status() },
                            assign: MountStub.json(#"{"detail":"Missing permission: printers:control"}"#, status: 403))
            let svc = service()
            let outcome = await svc.mount(spool: spool(), into: slot)
            guard case .refused(let text) = outcome else { Issue.record("expected refused, got \(outcome)"); return }
            #expect(text.contains("printers:control"))
            #expect(outcome.message == text)
            #expect(svc.status != nil)
            #expect(!svc.isMounting)
        }

        @Test func alwaysSendsMoveTrue() async {
            let log = MountLog()
            let taken = taken
            MountStub.route(log: log, status: { _ in taken })
            _ = await service().mount(spool: spool(), into: slot)
            #expect(log.posts.first?.contains(#""move":true"#) == true)
        }

        @Test func isBusyDuringMount() async {
            let svc = service()
            svc.setMountingForTesting(true)
            let log = MountLog()
            MountStub.route(log: log, status: { _ in MountStub.status() })
            #expect(svc.isBusy)
            let outcome = await svc.mount(spool: spool(), into: slot)
            guard case .refused(let text) = outcome else { Issue.record("expected refused"); return }
            #expect(!text.isEmpty)
            #expect(log.posts.isEmpty)
            #expect(svc.isMounting)
        }

        @Test func theAlertTitleSaysMountNotConfirmOnlyWhenTheReadBackFailed() {
            #expect(MountOutcome.notConfirmed.alertTitle != MountOutcome.printerOffline.alertTitle)
            #expect(MountOutcome.printerOffline.alertTitle == MountOutcome.refused("x").alertTitle)
            #expect(MountOutcome.notSameSpoolman.alertTitle == MountOutcome.printerOffline.alertTitle)
        }

        @Test func everyOutcomeHasANoticeThatSurvivesNavigation() {
            let confirmed = MountOutcome.confirmed.notice(spool: "PLA Red", slot: "AMS 1 · Slot 3")
            #expect(confirmed.contains("PLA Red") && confirmed.contains("AMS 1 · Slot 3"))
            #expect(MountOutcome.printerOffline.notice(spool: "PLA Red", slot: "AMS 1 · Slot 3").contains(MountOutcome.printerOffline.message ?? "?"))
            #expect(MountOutcome.refused("Nope").notice(spool: "PLA Red", slot: "AMS 1 · Slot 3").contains("Nope"))
        }
    }
}
