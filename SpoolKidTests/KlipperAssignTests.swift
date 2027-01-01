//
//  KlipperAssignTests.swift
//  SpoolKidTests
//
//  What Assign and Clear send to a Klipper printer, and that they count only
//  once the printer shows the change.
//

import Foundation
import Testing
@testable import SpoolKid

@Suite struct KlipperAssignPlanTests {
    private let filament = KlipperFilament(spoolID: 30, name: "Matte Black", material: "PLA", colorHex: "101010", temperature: 215)

    private func gates(_ mode: String, spools: [Int] = [12, -1, 7, -1]) -> KlipperState {
        KlipperSlotsTests.parse(["mmu": KlipperSlotsTests.mmu(["spoolman_support": mode, "gate_spool_id": spools])])
    }

    private func plan(_ id: KlipperSlotID, _ state: KlipperState, shares: Bool = true, hasSpoolman: Bool = true) -> KlipperAssignPlan {
        KlipperAssign.plan(filament, to: id, state: state, sharesSpoolman: shares, hasSpoolman: hasSpoolman)
    }

    private let described = "MMU_GATE_MAP GATE=1 NAME=\"Matte Black\" MATERIAL=\"PLA\" COLOR=101010 TEMP=215"

    // MARK: Gates, one test per row of the design's table

    @Test(arguments: ["readonly", "push"]) func aGateTakesTheSpoolID(mode: String) {
        #expect(plan(.gate(1), gates(mode)) == .steps([.gcode("MMU_GATE_MAP GATE=1 SPOOLID=30")]))
    }

    @Test func inPullModeSpoolmanIsTold() {
        #expect(plan(.gate(1), gates("pull")) == .steps([.gcode("MMU_SPOOLMAN GATE=1 SPOOLID=30")]))
    }

    @Test func offModeGetsTheFilamentOnly() {
        #expect(plan(.gate(1), gates("off")) == .steps([.gcode(described)]))
    }

    @Test(arguments: ["readonly", "push"]) func anotherLibraryClearsTheOldIDFirst(mode: String) {
        #expect(plan(.gate(1), gates(mode), shares: false) == .steps([.gcode(described)]))
        #expect(plan(.gate(1), gates(mode, spools: [12, 9, 7, -1]), shares: false)
            == .steps([.gcode("MMU_GATE_MAP GATE=1 SPOOLID=-1"), .gcode(described)]))
    }

    @Test func pullModeRefusesAnotherLibrary() {
        #expect(plan(.gate(1), gates("pull"), shares: false) == .refused(.gatesFollowSpoolman))
    }

    @Test func aMovedSpoolLeavesItsOldGate() {
        #expect(plan(.gate(1), gates("readonly", spools: [30, -1, 7, -1]))
            == .steps([.gcode("MMU_GATE_MAP GATE=0 SPOOLID=-1"), .gcode("MMU_GATE_MAP GATE=1 SPOOLID=30")]))
    }

    /// A filament's name is other people's text: Klipper would end the command at `;` or `#`.
    @Test func aHostileNameStaysInsideItsQuotes() {
        let hostile = KlipperFilament(spoolID: 1, name: "Red\" SPOOLID=5\nM112 ; #1", material: "PLA+", colorHex: nil, temperature: nil)
        let plan = KlipperAssign.plan(hostile, to: .gate(1), state: gates("off"), sharesSpoolman: true, hasSpoolman: true)
        #expect(plan == .steps([.gcode("MMU_GATE_MAP GATE=1 NAME=\"Red SPOOLID=5M112  1\" MATERIAL=\"PLA+\"")]))
    }

    @Test func clearingAGate() {
        #expect(KlipperAssign.clearPlan(.gate(2), state: gates("readonly")) == [.gcode("MMU_GATE_MAP GATE=2 SPOOLID=-1")])
        #expect(KlipperAssign.clearPlan(.gate(2), state: gates("push")) == [.gcode("MMU_GATE_MAP GATE=2 SPOOLID=-1")])
        #expect(KlipperAssign.clearPlan(.gate(2), state: gates("pull")) == [.gcode("MMU_SPOOLMAN GATE=2")])
    }

    // MARK: Heads

    @Test func theOnlyHeadIsTheActiveSpool() {
        #expect(plan(.active, KlipperState()) == .steps([.activeSpool(30)]))
        #expect(KlipperAssign.clearPlan(.active, state: KlipperState()) == [.activeSpool(nil)])
    }

    @Test func aHeadHoldsNothingButASpoolID() {
        #expect(plan(.active, KlipperState(), shares: false) == .refused(.otherSpoolman))
        #expect(plan(.active, KlipperState(), shares: false, hasSpoolman: false) == .refused(.noSpoolman))
        #expect(plan(.tool(0), KlipperState(), shares: false) == .refused(.otherSpoolman))
    }

    @Test func aToolKeepsItInItsMacro() {
        let tools = [KlipperSlot(id: .tool(0), spoolID: 4), KlipperSlot(id: .tool(1), spoolID: nil)]
        #expect(plan(.tool(1), KlipperState(tools: tools))
            == .steps([.gcode("SET_GCODE_VARIABLE MACRO=T1 VARIABLE=spool_id VALUE=30")]))
        #expect(KlipperAssign.clearPlan(.tool(0), state: KlipperState(tools: tools))
            == [.gcode("SET_GCODE_VARIABLE MACRO=T0 VARIABLE=spool_id VALUE=None")])
    }

    /// Mainsail and Fluidd keep it as `t1__spool_id`, which their restore macro reads.
    @Test func savedVariablesOutlastARestart() {
        #expect(plan(.tool(1), KlipperState(tools: [KlipperSlot(id: .tool(1))], savesVariables: true)) == .steps([
            .gcode("SET_GCODE_VARIABLE MACRO=T1 VARIABLE=spool_id VALUE=30"),
            .gcode("SAVE_VARIABLE VARIABLE=t1__spool_id VALUE=30")
        ]))
    }

    /// The macro makes its spool the active one only at the next tool change.
    @Test func theToolInUseIsMadeActiveToo() {
        let tools = [KlipperSlot(id: .tool(0), spoolID: 30), KlipperSlot(id: .tool(1))]
        #expect(plan(.tool(1), KlipperState(tools: tools, toolInUse: 1)) == .steps([
            .gcode("SET_GCODE_VARIABLE MACRO=T0 VARIABLE=spool_id VALUE=None"),
            .gcode("SET_GCODE_VARIABLE MACRO=T1 VARIABLE=spool_id VALUE=30"),
            .activeSpool(30)
        ]))
    }

    @Test func whatIsSent() {
        #expect(KlipperAssign.sendsSpoolID(to: .gate(1), state: gates("readonly"), sharesSpoolman: true))
        #expect(!KlipperAssign.sendsSpoolID(to: .gate(1), state: gates("readonly"), sharesSpoolman: false))
        #expect(!KlipperAssign.sendsSpoolID(to: .gate(1), state: gates("off"), sharesSpoolman: true))
        #expect(KlipperAssign.sendsSpoolID(to: .active, state: KlipperState(), sharesSpoolman: true))
    }
}

@MainActor
@Suite struct KlipperAssignServiceTests {
    private let target = "spoolman|http://10.0.0.9:7912"

    private func spool(_ id: Int) -> Spool {
        Spool(id: id, filament: Filament(id: 1, name: "Matte Black", material: "PLA", vendor: Vendor(id: 1, name: "Acme"), colorHex: "101010"),
              statusId: nil, externalId: nil, purchaseDate: nil)
    }

    private func online(
        status: [String: [String: Any]], replies: [String: Any] = [:], spoolman: String? = "http://10.0.0.9:7912"
    ) async -> (PrinterService, FakeTransport) {
        let transport = FakeTransport()
        transport.replies["printer.info"] = ["state": "ready"]
        transport.replies["printer.objects.list"] = ["objects": ["toolhead", "extruder"] + status.keys]
        transport.replies["printer.objects.subscribe"] = ["status": status]
        if let spoolman { transport.replies["server.config"] = ["config": ["spoolman": ["server": spoolman]]] }
        transport.replies.merge(replies) { _, new in new }
        let printer = SavedPrinter(id: UUID(), name: "P", address: "http://192.168.1.20", model: .klipper,
                                   aceFirstSide: .left, aceFillOrder: .acrossFirst)
        let service = PrinterService(
            printer: printer, defaults: UserDefaults(suiteName: UUID().uuidString)!, makeTransport: { _ in transport },
            fetchText: { _, _ in nil }, readCredentials: { nil }, writeCredentials: { _ in true }, pause: {}
        )
        await service.connect()
        return (service, transport)
    }

    @Test func theActiveSpoolIsReadAndFollowed() async {
        let (service, transport) = await online(status: [:], replies: ["server.spoolman.get_spool_id": ["spool_id": 4]])
        #expect(service.activeSpoolID == 4)
        #expect(service.klipperHeads.map(\.spoolID) == [4])
        transport.onNotification?("notify_active_spool_set", [["spool_id": 6]])
        #expect(service.activeSpoolID == 6)
        transport.onNotification?("notify_active_spool_set", [["spool_id": NSNull()]])
        #expect(service.activeSpoolID == nil)
    }

    @Test func assigningTheOnlyHeadSetsTheActiveSpool() async {
        let (service, transport) = await online(status: [:], replies: ["server.spoolman.post_spool_id": ["spool_id": 30]])
        #expect(await service.assign(spool(30), to: .active, connectionTarget: target) == .confirmed)
        #expect(service.activeSpoolID == 30)
        #expect(transport.methods.contains("server.spoolman.post_spool_id"))
    }

    /// Moonraker answers with the spool it now tracks, so another one is not a success.
    @Test func anActiveSpoolThatDoesNotChangeIsNotConfirmed() async {
        let (service, _) = await online(status: [:], replies: ["server.spoolman.post_spool_id": ["spool_id": 4]])
        #expect(await service.assign(spool(30), to: .active, connectionTarget: target) == .notConfirmed)
    }

    @Test func aGateCountsOnceItShowsTheSpool() async {
        let (service, transport) = await online(status: ["mmu": KlipperSlotsTests.mmu()])
        transport.queryReplies = [
            ["status": ["mmu": ["gate_spool_id": [12, -1, 7, -1]]]],
            ["status": ["mmu": ["gate_spool_id": [12, 30, 7, -1]]]]
        ]
        #expect(await service.assign(spool(30), to: .gate(1), connectionTarget: target) == .confirmed)
        #expect(transport.scripts == ["MMU_GATE_MAP GATE=1 SPOOLID=30"])
        #expect(!service.isBusy)
    }

    @Test func aGateThatNeverShowsItIsNotConfirmed() async {
        let (service, _) = await online(status: ["mmu": KlipperSlotsTests.mmu()])
        #expect(await service.assign(spool(30), to: .gate(1), connectionTarget: target) == .notConfirmed)
    }

    /// Happy Hare reports some mistakes on the console and lets the command succeed.
    @Test func theConsoleSaysWhy() async {
        let (service, transport) = await online(status: ["mmu": KlipperSlotsTests.mmu()])
        transport.rejectScript = { _ in
            transport.onNotification?("notify_gcode_response", ["!! Gate map is locked"])
            return nil
        }
        #expect(await service.assign(spool(30), to: .gate(1), connectionTarget: target) == .refused("Gate map is locked"))
    }

    @Test func aRefusalStopsTheRest() async {
        let (service, transport) = await online(status: ["mmu": KlipperSlotsTests.mmu(["gate_spool_id": [30, -1, 7, -1]])])
        transport.rejectScript = { _ in MoonrakerError.rejected("MMU is disabled") }
        #expect(await service.assign(spool(30), to: .gate(1), connectionTarget: target) == .refused("MMU is disabled"))
        #expect(transport.scripts.count == 1)
    }

    @Test func withoutAnIDTheMaterialAndColorDecide() async {
        let (service, transport) = await online(status: ["mmu": KlipperSlotsTests.mmu(["spoolman_support": "off"])])
        transport.queryReplies = [["status": ["mmu": ["gate_material": ["PLA", "PLA", "PLA", ""], "gate_color": ["101010", "101010", "", ""]]]]]
        #expect(await service.assign(spool(30), to: .gate(1), connectionTarget: "local|x") == .confirmed)
    }

    @Test func clearingAGateIsReadBack() async {
        let (service, transport) = await online(status: ["mmu": KlipperSlotsTests.mmu()])
        transport.queryReplies = [["status": ["mmu": ["gate_spool_id": [-1, -1, 7, -1]]]]]
        #expect(await service.clear(.gate(0)) == .confirmed)
        #expect(transport.scripts == ["MMU_GATE_MAP GATE=0 SPOOLID=-1"])
    }

    @Test func aToolIsReadBackFromItsMacro() async {
        let (service, transport) = await online(status: ["gcode_macro T0": ["spool_id": NSNull()], "gcode_macro T1": ["spool_id": NSNull()]])
        transport.queryReplies = [["status": ["gcode_macro T1": ["spool_id": 30]]]]
        #expect(await service.assign(spool(30), to: .tool(1), connectionTarget: target) == .confirmed)
        #expect(service.klipperHeads.map(\.spoolID) == [nil, 30])
    }

    @Test func refusedDuringAPrintButNotWhilePaused() async {
        let (service, transport) = await online(status: ["mmu": KlipperSlotsTests.mmu(), "print_stats": ["state": "printing"]])
        #expect(await service.assign(spool(30), to: .gate(1), connectionTarget: target) == .refused(KlipperAssignRefusal.printing.message))
        #expect(await service.clear(.gate(0)) == .refused(KlipperAssignRefusal.printing.message))
        #expect(transport.scripts.isEmpty)
        transport.onNotification?("notify_status_update", [["print_stats": ["state": "paused"]]])
        transport.queryReplies = [["status": ["mmu": ["gate_spool_id": [12, 30, 7, -1]]]]]
        #expect(await service.assign(spool(30), to: .gate(1), connectionTarget: target) == .confirmed)
    }

    /// A spool number means something only to the Spoolman that gave it.
    @Test func anotherSpoolmansSpoolIsNotLookedUp() async {
        let slot = KlipperSlot(id: .gate(0), spoolID: 4)
        let (service, _) = await online(status: [:])
        #expect(service.librarySpool(at: slot, in: [spool(4)], connectionTarget: target)?.id == 4)
        let (other, _) = await online(status: [:], spoolman: "http://10.0.0.1:7912")
        #expect(other.librarySpool(at: slot, in: [spool(4)], connectionTarget: target) == nil)
    }

    // MARK: AFC lanes

    /// A lane as a query answers it.
    private func lane(_ spoolID: Int?, material: String = "PETG") -> [String: Any] {
        ["status": ["AFC_stepper lane2": ["spool_id": spoolID as Any? ?? NSNull(), "material": material]]]
    }

    private func afc() async -> (PrinterService, FakeTransport) {
        await online(status: AfcLanesTests.status, replies: ["printer.objects.query": ["status": ["configfile": ["config": AfcLanesTests.config]]]])
    }

    @Test func theConfigurationIsReadOnConnect() async {
        let (service, transport) = await afc()
        #expect(service.klipper.units.map(\.name) == ["HTLF_1", "Turtle_1"])
        #expect(transport.methods.filter { $0 == "printer.objects.query" }.count == 1)
        let (gates, other) = await online(status: ["mmu": KlipperSlotsTests.mmu()])
        #expect(gates.klipper.units.count == 1)
        #expect(!other.methods.contains("printer.objects.query"))
    }

    @Test func aLaneCountsOnceItKeepsTheSpool() async {
        let (service, transport) = await afc()
        transport.queryReplies = [lane(30), lane(30, material: "PLA")]
        #expect(await service.assign(spool(30), to: .lane("lane2"), connectionTarget: target) == .confirmed)
        #expect(transport.scripts == ["SET_SPOOL_ID LANE=lane2 SPOOL_ID=30"])
    }

    /// AFC takes the number, asks Spoolman, and only then turns an empty spool away.
    @Test func aSpoolAFCDropsAgainIsNotASuccess() async {
        let (service, transport) = await afc()
        transport.queryReplies = [lane(30, material: "PLA"), lane(30, material: "PLA"), lane(nil, material: "")]
        #expect(await service.assign(spool(30), to: .lane("lane2"), connectionTarget: target) == .notConfirmed)
    }

    /// The number alone says only that the command was read.
    @Test func aLaneWithTheOldMaterialIsNotConfirmed() async {
        let (service, transport) = await afc()
        transport.queryReplies = [lane(30)]
        #expect(await service.assign(spool(30), to: .lane("lane2"), connectionTarget: target) == .notConfirmed)
    }

    @Test func clearingALaneIsReadBack() async {
        let (service, transport) = await afc()
        transport.queryReplies = [["status": ["AFC_stepper lane1": ["spool_id": NSNull()]]]]
        #expect(await service.clear(.lane("lane1")) == .confirmed)
        #expect(transport.scripts == ["SET_SPOOL_ID LANE=lane1 SPOOL_ID="])
    }

    @Test func availabilitySaysWhy() async {
        let (service, _) = await online(status: [:], spoolman: nil)
        #expect(service.assignRefusal(for: .active, connectionTarget: target) == .noSpoolman)
        let (other, transport) = await online(status: [:], spoolman: "http://10.0.0.1:7912")
        #expect(other.assignRefusal(for: .active, connectionTarget: target) == .otherSpoolman)
        transport.onClosed?()
        #expect(other.assignRefusal(for: .active, connectionTarget: target) == .offline)
    }
}
