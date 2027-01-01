//
//  AfcLanesTests.swift
//  SpoolKidTests
//
//  Lanes of units run by AFC, as its documentation and its users describe them.
//

import Foundation
import Testing
@testable import SpoolKid

@Suite struct AfcLanesTests {
    /// A Box Turtle on the first extruder and two HTLF lanes on the second.
    static let config: [String: Any] = [
        "AFC_BoxTurtle Turtle_1": ["extruder": "extruder", "hub": "Turtle_1"],
        "AFC_hub Turtle_1": ["switch_pin": "x"],
        "AFC_HTLF HTLF_1": ["hub": "direct"],
        "AFC_stepper lane1": ["unit": "Turtle_1:1"], "AFC_stepper lane2": ["unit": "Turtle_1:2"],
        "AFC_lane lane10": ["unit": "HTLF_1:2", "extruder": "extruder1"],
        "AFC_lane lane9": ["unit": "HTLF_1:1", "extruder": "extruder1"]
    ]
    static let status: [String: [String: Any]] = [
        "AFC_stepper lane1": ["spool_id": 12, "material": "PLA", "color": "#101010", "filament_name": "Matte Black", "prep": true, "load": true, "tool_loaded": true],
        "AFC_stepper lane2": ["spool_id": NSNull(), "material": "PETG", "color": "#FECB3E", "prep": true, "load": false, "tool_loaded": false],
        "AFC_lane lane9": ["spool_id": NSNull(), "material": "", "color": "#000000", "prep": false, "load": false, "tool_loaded": false],
        "AFC_lane lane10": ["spool_id": 7, "material": "ASA", "color": "", "prep": true, "load": true, "tool_loaded": true]
    ]

    static func parse(
        _ status: [String: [String: Any]] = status, config: [String: Any] = config, extra: [String] = ["AFC", "extruder"]
    ) -> KlipperState {
        KlipperState.parse(status: status, objects: Array(status.keys) + extra, lanePlaces: AfcLanes.places(config: config))
    }

    // MARK: Reading

    @Test func readsTheLanes() {
        let lanes = Self.parse().gates
        #expect(lanes.map(\.id) == [.lane("lane9"), .lane("lane10"), .lane("lane1"), .lane("lane2")])
        #expect(lanes.map(\.name) == ["lane9", "lane10", "lane1", "lane2"])
        #expect(lanes.map(\.spoolID) == [nil, 7, 12, nil])
        #expect(lanes.map(\.material) == [nil, "ASA", "PLA", "PETG"])
        #expect(lanes.map(\.filamentName) == [nil, nil, "Matte Black", nil])
        #expect(lanes.map(\.fill) == [.empty, .loaded, .loaded, .ready])
    }

    /// An empty lane reports black, which is no color.
    @Test func readsTheColors() {
        #expect(Self.parse().gates.map(\.colorHex) == [nil, nil, "101010", "FECB3E"])
    }

    @Test func theConfigurationSaysWhichUnitAndExtruder() {
        let state = Self.parse()
        #expect(state.units.map(\.name) == ["HTLF_1", "Turtle_1"])
        #expect(state.units.map { $0.gates.map(\.name) } == [["lane9", "lane10"], ["lane1", "lane2"]])
        #expect(state.gates.map(\.extruder) == [1, 1, 0, 0])
    }

    @Test func aLaneNamesItsOwnExtruderOverItsUnits() {
        let places = AfcLanes.places(config: [
            "AFC_BoxTurtle T": ["extruder": "extruder"], "AFC_stepper a": ["unit": "T:1"], "AFC_stepper b": ["unit": "T:2", "extruder": "extruder3"]
        ])
        #expect(places["a"] == AfcLanePlace(unit: "T", position: 1, extruder: 0))
        #expect(places["b"] == AfcLanePlace(unit: "T", position: 2, extruder: 3))
    }

    /// Without a lane feeding it, a toolchanger's toolhead is a lane of the toolchanger itself.
    @Test func aToolheadWithoutAUnitIsALane() {
        let places = AfcLanes.places(config: [
            "AFC_Toolchanger Tools": [:], "AFC_extruder extruder2": ["toolchanger_unit": "Tools"], "AFC_extruder extruder": ["pin_tool_start": "x"]
        ])
        #expect(places == ["extruder2": AfcLanePlace(unit: "Tools", extruder: 2)])
    }

    /// AFC lets an extruder have a name of its own.
    @Test func anExtruderCanHaveItsOwnName() {
        let places = AfcLanes.places(config: [
            "AFC_extruder e0": ["extruder_name": "extruder", "toolchanger_unit": "Tools"],
            "AFC_extruder e3": ["extruder_name": "extruder3", "toolchanger_unit": "Tools"],
            "AFC_ACE Ace_1": ["extruder": "e3"], "AFC_lane lane1": ["unit": "Ace_1:1"]
        ])
        #expect(places["e0"] == AfcLanePlace(unit: "Tools", extruder: 0))
        #expect(places["lane1"] == AfcLanePlace(unit: "Ace_1", position: 1, extruder: 3))
    }

    @Test func withoutTheConfigurationThereIsOneUnit() {
        let state = Self.parse(config: [:])
        #expect(state.units.map(\.name) == ["AFC"])
        #expect(state.gates.map(\.name) == ["lane1", "lane2", "lane9", "lane10"])
    }

    @Test func laneNamesThatSayNothingYetAreUnknown() {
        let state = KlipperState.parse(status: [:], objects: ["AFC_stepper lane1"])
        #expect(state.gates == [KlipperSlot(id: .lane("lane1"), spoolID: nil, fill: .unknown)])
    }

    @Test func otherAFCObjectsAreNoLanes() {
        #expect(AfcLanes.objects(["AFC", "AFC_hub Turtle_1", "AFC_extruder extruder", "AFC_stepper lane1", "AFC_lane e0", "tmc2209 AFC_stepper lane1"])
            == ["AFC_stepper lane1", "AFC_lane e0"])
    }

    @Test func happyHareComesFirst() {
        var status = Self.status
        status["mmu"] = KlipperSlotsTests.mmu()
        #expect(Self.parse(status).gates.map(\.id) == [.gate(0), .gate(1), .gate(2), .gate(3)])
    }

    /// A weight and other fields change all through a print.
    @Test func subscribesOnlyToWhatItReads() {
        let wanted = KlipperState.subscription(objects: ["AFC", "AFC_stepper lane1", "AFC_hub Turtle_1"])
        #expect(Set(wanted.keys) == ["AFC_stepper lane1"])
        #expect((wanted["AFC_stepper lane1"] as? [String])?.contains("spool_id") == true)
        #expect((wanted["AFC_stepper lane1"] as? [String])?.contains("weight") == false)
    }

    // MARK: Heads

    @Test func oneHeadShowsTheLoadedLane() {
        var status = Self.status
        status["AFC_lane lane10"]?["tool_loaded"] = false
        let state = Self.parse(status)
        let heads = state.heads(activeSpoolID: 99)
        #expect(heads.map(\.id) == [.active])
        #expect(heads.map(\.spoolID) == [12])
        #expect(state.loaded(at: .active)?.id == .lane("lane1"))
        #expect(state.targets(activeSpoolID: 99).count == 4)
    }

    /// Each extruder keeps its own lane loaded, in use or not.
    @Test func severalExtrudersAreSeveralHeads() {
        let state = Self.parse(extra: ["extruder", "extruder1", "extruder2"])
        let heads = state.heads(activeSpoolID: nil)
        #expect(heads.map(\.id) == [.head(0), .head(1), .head(2)])
        #expect(heads.map(\.number) == [0, 1, 2])
        #expect(heads.map(\.spoolID) == [12, 7, nil])
        #expect(heads.map(\.fill) == [.loaded, .loaded, .empty])
        #expect(state.loaded(at: .head(1))?.id == .lane("lane10"))
        #expect(state.loaded(at: .head(2)) == nil)
    }

    @Test func aHeadThatTakesSpoolsItselfHasNoLoadedSlot() {
        #expect(KlipperSlotsTests.parse(["gcode_macro T0": ["spool_id": 12]]).loaded(at: .tool(0)) == nil)
        #expect(KlipperSlotsTests.parse(["mmu": KlipperSlotsTests.mmu()]).loaded(at: .active)?.id == .gate(2))
    }
}

@Suite struct AfcAssignPlanTests {
    private let filament = KlipperFilament(spoolID: 30, name: "Matte Black", vendor: "Acme", material: "PLA", colorHex: "101010", temperature: 215)

    private func plan(_ lane: String, shares: Bool, hasSpoolman: Bool = true, filament: KlipperFilament? = nil) -> KlipperAssignPlan {
        KlipperAssign.plan(filament ?? self.filament, to: .lane(lane), state: AfcLanesTests.parse(), sharesSpoolman: shares, hasSpoolman: hasSpoolman)
    }

    private let described: [KlipperAssignStep] = [
        .gcode("SET_MATERIAL LANE=lane2 MATERIAL=\"PLA\""), .gcode("SET_COLOR LANE=lane2 COLOR=101010"),
        .gcode("SET_FILAMENT_INFO LANE=lane2 VENDOR=\"Acme\" NAME=\"Matte Black\"")
    ]

    @Test func aLaneTakesTheSpoolID() {
        #expect(plan("lane2", shares: true) == .steps([.gcode("SET_SPOOL_ID LANE=lane2 SPOOL_ID=30")]))
    }

    @Test func aMovedSpoolLeavesItsOldLane() {
        #expect(plan("lane2", shares: true, filament: KlipperFilament(spoolID: 12))
            == .steps([.gcode("SET_SPOOL_ID LANE=lane1 SPOOL_ID="), .gcode("SET_SPOOL_ID LANE=lane2 SPOOL_ID=12")]))
    }

    @Test func anotherLibrarySendsTheFilamentOnly() {
        #expect(plan("lane2", shares: false) == .steps(described))
        #expect(plan("lane2", shares: false, hasSpoolman: false) == .steps(described))
    }

    @Test func anotherLibraryClearsTheOldIDFirst() {
        guard case .steps(let steps) = plan("lane1", shares: false) else { Issue.record("refused"); return }
        #expect(steps.first == .gcode("SET_SPOOL_ID LANE=lane1 SPOOL_ID="))
        #expect(steps.count == 4)
    }

    /// An empty value clears what an earlier spool left there.
    @Test func missingNamesAreSentEmpty() {
        #expect(plan("lane2", shares: false, filament: KlipperFilament(spoolID: 1, material: "PLA"))
            == .steps([.gcode("SET_MATERIAL LANE=lane2 MATERIAL=\"PLA\""), .gcode("SET_FILAMENT_INFO LANE=lane2 VENDOR=\"\" NAME=\"\"")]))
    }

    @Test func clearing() {
        #expect(KlipperAssign.clearPlan(.lane("lane1"), state: AfcLanesTests.parse()) == [.gcode("SET_SPOOL_ID LANE=lane1 SPOOL_ID=")])
    }

    @Test func whatIsSent() {
        #expect(KlipperAssign.sendsSpoolID(to: .lane("lane1"), state: AfcLanesTests.parse(), sharesSpoolman: true))
        #expect(!KlipperAssign.sendsSpoolID(to: .lane("lane1"), state: AfcLanesTests.parse(), sharesSpoolman: false))
    }
}
