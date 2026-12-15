//
//  BamBuddyPrinterServiceTests.swift
//  SpoolKidTests
//
//  Purpose: BamBuddyPrinterService refresh, connection state and Mount
//  availability against StubURLProtocol with the recorded BamBuddy replies.
//
//  Nested in `ServerWebPageWiringTests` so these share its serialization:
//  `StubURLProtocol.handler` is one global.
//

import Combine
import Foundation
import Testing
@testable import SpoolKid

nonisolated private enum ServiceStub {
    static func json(_ body: String, status: Int = 200) -> StubURLProtocol.Reply {
        .init(status: status, contentType: "application/json", body: body)
    }

    static func route(_ replies: [String: StubURLProtocol.Reply]) {
        StubURLProtocol.handler = { request in
            let url = request.url?.absoluteString ?? ""
            return replies.first { StubURLProtocol.baseUrl + $0.key == url }?.value ?? json(#"{"detail":"no route"}"#, status: 404)
        }
    }

    static let statusPath = "/api/v1/printers/2/status"
    static let assignmentsPath = "/api/v1/spoolman/inventory/slot-assignments/all"
    static let spoolmanPath = "/api/v1/spoolman/status"
    static let spoolPath = "/api/v1/spoolman/inventory/spools/48"
}

extension ServerWebPageWiringTests {
    @MainActor @Suite struct BamBuddyPrinterServiceTests {
        private func service() -> BamBuddyPrinterService {
            let printer = SavedPrinter(
                id: UUID(), name: "X1C", address: StubURLProtocol.baseUrl, model: .snapmakerU1,
                aceFirstSide: .left, aceFillOrder: .acrossFirst,
                bambuddy: BambuddyLink(printerID: 2, serial: "S", modelName: "X1C"))
            let client = BamBuddyClient(address: StubURLProtocol.baseUrl, apiKey: "bb_test", session: StubURLProtocol.session())
            return BamBuddyPrinterService(printer: printer, client: client,
                                          timing: .init(sleep: { _ in }))
        }

        private func spool(id: Int = 48, registered: Date?) -> Spool {
            Spool(id: id, filament: Filament(id: 1, name: "F", material: "PLA", vendor: nil, colorHex: "33CC66"),
                  registered: registered, extra: [:], statusId: nil, externalId: nil, purchaseDate: nil)
        }

        /// 2026-12-11T00:30:16Z, the recorded spool's `created_at`.
        private let created = Date(timeIntervalSince1970: 1_796_949_016)

        @Test func refreshPublishesStatusAndAssignments() async {
            let other = #"[{"printer_id": 2, "ams_id": 0, "tray_id": 1, "spoolman_spool_id": 48},{"printer_id": 5, "ams_id": 0, "tray_id": 0, "spoolman_spool_id": 9}]"#
            ServiceStub.route([
                ServiceStub.statusPath: ServiceStub.json(BamBuddyFixtures.statusIdle),
                ServiceStub.assignmentsPath: ServiceStub.json(other),
            ])
            let svc = service()
            await svc.refresh()
            #expect(svc.connection == .online)
            #expect(svc.status != nil)
            #expect(svc.assignments.map(\.spoolmanSpoolId) == [48])
        }

        @Test func unreachableKeepsLastStatus() async {
            ServiceStub.route([
                ServiceStub.statusPath: ServiceStub.json(BamBuddyFixtures.statusIdle),
                ServiceStub.assignmentsPath: ServiceStub.json(BamBuddyFixtures.assignments),
            ])
            let svc = service()
            await svc.refresh()
            let kept = svc.status
            #expect(kept != nil)
            StubURLProtocol.handler = nil
            await svc.refresh()
            #expect(svc.connection == .offline(BamBuddyError.unreachable.message))
            #expect(svc.status == kept)
        }

        @Test func keyRefused() async {
            ServiceStub.route([
                ServiceStub.statusPath: ServiceStub.json(BamBuddyFixtures.statusIdle),
                ServiceStub.assignmentsPath: ServiceStub.json(BamBuddyFixtures.assignments),
            ])
            let svc = service()
            await svc.refresh()
            ServiceStub.route([ServiceStub.statusPath: ServiceStub.json(#"{"detail":"no"}"#, status: 401)])
            await svc.refresh()
            #expect(svc.connection == .keyRefused)
            #expect(svc.status != nil)
        }

        @Test func spoolMatch() throws {
            let remote = BamBuddySpool(id: 48, material: "PLA", rgba: nil, createdAt: created)
            #expect(BamBuddySpoolMatch.matches(remote, registered: created.addingTimeInterval(0.4)))
            #expect(!BamBuddySpoolMatch.matches(remote, registered: created.addingTimeInterval(1)))
            #expect(!BamBuddySpoolMatch.matches(remote, registered: nil))
            let undated = BamBuddySpool(id: 48, material: "PLA", rgba: nil, createdAt: nil)
            #expect(!BamBuddySpoolMatch.matches(undated, registered: created))
        }

        @Test func availability() async {
            let svc = service()
            let on = ServiceStub.json(BamBuddyFixtures.spoolmanStatus)

            ServiceStub.route([ServiceStub.spoolmanPath: ServiceStub.json(#"{"enabled": false, "connected": false}"#)])
            await svc.checkMountAvailability(newestSpool: spool(registered: created))
            guard case .unavailable(let off) = svc.mountAvailability else { Issue.record("expected unavailable"); return }
            #expect(!off.isEmpty)

            ServiceStub.route([ServiceStub.spoolmanPath: ServiceStub.json(#"{"enabled": true, "connected": false}"#)])
            await svc.checkMountAvailability(newestSpool: spool(registered: created))
            guard case .unavailable(let notConnected) = svc.mountAvailability else { Issue.record("expected unavailable"); return }
            #expect(notConnected != off)

            ServiceStub.route([ServiceStub.spoolmanPath: on])
            await svc.checkMountAvailability(newestSpool: nil)
            guard case .unavailable(let none) = svc.mountAvailability else { Issue.record("expected unavailable"); return }
            #expect(none.contains("No spools"))

            ServiceStub.route([ServiceStub.spoolmanPath: on])
            await svc.checkMountAvailability(newestSpool: spool(registered: created))
            guard case .unavailable(let missing) = svc.mountAvailability else { Issue.record("expected unavailable"); return }
            #expect(missing.contains("isn't SpoolKid's"))

            ServiceStub.route([ServiceStub.spoolmanPath: on, ServiceStub.spoolPath: ServiceStub.json(BamBuddyFixtures.spool)])
            await svc.checkMountAvailability(newestSpool: spool(registered: created.addingTimeInterval(5)))
            guard case .unavailable(let differs) = svc.mountAvailability else { Issue.record("expected unavailable"); return }
            #expect(differs.contains("isn't SpoolKid's"))

            await svc.checkMountAvailability(newestSpool: spool(registered: created))
            #expect(svc.mountAvailability == .available)
        }

        @Test func newestSpoolIsTheLatestRegistered() {
            let old = spool(id: 1, registered: created)
            let new = spool(id: 2, registered: created.addingTimeInterval(60))
            let undated = spool(id: 3, registered: nil)
            #expect(BamBuddySpoolMatch.newest(in: [old, undated, new])?.id == 2)
            #expect(BamBuddySpoolMatch.newest(in: []) == nil)
        }

        /// Readers other than the Printer tab (the hub, the Spool page) find the printer unchecked.
        @Test func ensureMountReadyFetchesStatusAndChecksAvailability() async {
            ServiceStub.route([
                ServiceStub.statusPath: ServiceStub.json(BamBuddyFixtures.statusIdle),
                ServiceStub.assignmentsPath: ServiceStub.json(BamBuddyFixtures.assignments),
                ServiceStub.spoolmanPath: ServiceStub.json(BamBuddyFixtures.spoolmanStatus),
                ServiceStub.spoolPath: ServiceStub.json(BamBuddyFixtures.spool),
            ])
            let svc = service()
            #expect(svc.status == nil)
            #expect(svc.mountAvailability == .checking)
            await svc.ensureMountReady(spools: [spool(registered: created)])
            #expect(svc.status != nil)
            #expect(svc.mountAvailability == .available)
        }

        @Test func ensureMountReadyLeavesAFinishedCheckAlone() async {
            ServiceStub.route([
                ServiceStub.statusPath: ServiceStub.json(BamBuddyFixtures.statusIdle),
                ServiceStub.assignmentsPath: ServiceStub.json(BamBuddyFixtures.assignments),
                ServiceStub.spoolmanPath: ServiceStub.json(BamBuddyFixtures.spoolmanStatus),
                ServiceStub.spoolPath: ServiceStub.json(BamBuddyFixtures.spool),
            ])
            let svc = service()
            await svc.ensureMountReady(spools: [spool(registered: created)])
            StubURLProtocol.handler = nil
            await svc.ensureMountReady(spools: [spool(registered: created)])
            #expect(svc.mountAvailability == .available)
            #expect(svc.connection == .online)
        }

        /// A refresh the poll cancelled (stop, switch) says nothing about the server.
        @Test func aCancelledRefreshDoesNotGoOffline() async {
            StubURLProtocol.handler = nil
            let svc = service()
            let task = Task { await svc.refresh() }
            task.cancel()
            await task.value
            #expect(svc.connection == .connecting)
        }

        @Test func anUnchangedRefreshPublishesNothing() async {
            ServiceStub.route([
                ServiceStub.statusPath: ServiceStub.json(BamBuddyFixtures.statusIdle),
                ServiceStub.assignmentsPath: ServiceStub.json(BamBuddyFixtures.assignments),
            ])
            let svc = service()
            await svc.refresh()
            var sends = 0
            let watch = svc.objectWillChange.sink { sends += 1 }
            await svc.refresh()
            watch.cancel()
            #expect(sends == 0)
        }

        @Test func closeStopsPolling() async {
            ServiceStub.route([
                ServiceStub.statusPath: ServiceStub.json(BamBuddyFixtures.statusIdle),
                ServiceStub.assignmentsPath: ServiceStub.json(BamBuddyFixtures.assignments),
            ])
            let svc = service()
            svc.start()
            svc.close()
            #expect(!svc.isBusy)
        }
    }
}
