//
//  KlipperSlotsTests.swift
//  SpoolKidTests
//
//  Where a Klipper printer keeps its spools: tool macros, Happy Hare gates or
//  Moonraker's one active spool.
//

import Foundation
import Testing
@testable import SpoolKid

@Suite struct KlipperSlotsTests {
    /// A nine-gate ERCF as Happy Hare's documentation describes `printer.mmu`.
    static func mmu(_ changes: [String: Any] = [:]) -> [String: Any] {
        [
            "num_gates": 4, "gate": 2, "tool": 2, "filament": "Loaded", "spoolman_support": "readonly",
            "gate_status": [1, 2, 1, 0], "gate_material": ["PLA", "PETG", "PLA", ""],
            "gate_filament_name": ["Matte Black", "Clear", "", ""],
            "gate_color": ["101010", "red", "aabbccff", ""],
            "gate_color_rgb": [[0.06, 0.06, 0.06], [1.0, 0.0, 0.0], [0.6, 0.7, 0.8], [0, 0, 0]],
            "gate_spool_id": [12, -1, 7, -1]
        ].merging(changes) { _, new in new }
    }

    static func parse(_ status: [String: [String: Any]], extra: [String] = []) -> KlipperState {
        KlipperState.parse(status: status, objects: Array(status.keys) + extra)
    }

    // MARK: Gates

    @Test func aPrinterWithoutAnMmuHasNoUnits() {
        #expect(Self.parse(["extruder": [:]]).units.isEmpty)
        #expect(Self.parse(["mmu": ["num_gates": 0]]).units.isEmpty)
        #expect(Self.parse(["mmu": [:]]).units.isEmpty)
    }

    @Test func readsTheGates() {
        let state = Self.parse(["mmu": Self.mmu()])
        #expect(state.mode == .readonly)
        #expect(state.units.map(\.name) == ["MMU"])
        let gates = state.gates
        #expect(gates.map(\.id) == [.gate(0), .gate(1), .gate(2), .gate(3)])
        #expect(gates.map(\.spoolID) == [12, nil, 7, nil])
        #expect(gates.map(\.material) == ["PLA", "PETG", "PLA", nil])
        #expect(gates.map(\.filamentName) == ["Matte Black", "Clear", nil, nil])
        #expect(gates.map(\.fill) == [.ready, .ready, .loaded, .empty])
        #expect(state.loaded(at: .active)?.id == .gate(2))
    }

    /// A named color comes from the RGB list; a gate without a color has none, though its RGB reads black.
    @Test func readsTheColors() {
        #expect(Self.parse(["mmu": Self.mmu()]).gates.map(\.colorHex) == ["101010", "FF0000", "AABBCC", nil])
    }

    @Test func aGateIsLoadedOnlyWhileFilamentIsLoaded() {
        #expect(Self.parse(["mmu": Self.mmu(["filament": "Unloaded"])]).loaded(at: .active) == nil)
        #expect(Self.parse(["mmu": Self.mmu(["gate": -1])]).loaded(at: .active) == nil)
        #expect(Self.parse(["mmu": Self.mmu(["filament": "Unloaded"])]).gates[2].fill == .ready)
    }

    /// Moonraker sends changed fields one by one, so a list can lag behind the gate count.
    @Test func shortOrMissingListsReadAsUnknown() {
        let gates = Self.parse(["mmu": ["num_gates": 3, "gate_status": [1], "gate_spool_id": NSNull()]]).gates
        #expect(gates.map(\.fill) == [.ready, .unknown, .unknown])
        #expect(gates.map(\.spoolID) == [nil, nil, nil])
    }

    @Test func theOlderNameIsReadToo() {
        var mmu = Self.mmu(["gate_name": ["Old", "", "", ""]])
        mmu["gate_filament_name"] = nil
        #expect(Self.parse(["mmu": mmu]).gates[0].filamentName == "Old")
    }

    /// With Spoolman support off, Happy Hare neither shows nor uses the ids.
    @Test func offModeHasNoSpools() {
        let state = Self.parse(["mmu": Self.mmu(["spoolman_support": "off"])])
        #expect(state.mode == .off)
        #expect(state.gates.allSatisfy { $0.spoolID == nil })
        #expect(Self.parse(["mmu": Self.mmu(["spoolman_support": "new-mode"])]).mode == .off)
    }

    @Test func unitsSplitTheGates() {
        let state = Self.parse([
            "mmu": Self.mmu(),
            "mmu_machine": [
                "num_units": 2,
                "unit_1": ["name": "tradrack", "first_gate": 3, "num_gates": 1],
                "unit_0": ["name": "ercf", "display_name": "ERCF v2", "first_gate": 0, "num_gates": 3]
            ]
        ])
        #expect(state.units.map(\.name) == ["ERCF v2", "tradrack"])
        #expect(state.units.map { $0.gates.map(\.id) } == [[.gate(0), .gate(1), .gate(2)], [.gate(3)]])
    }

    /// A unit list that doesn't cover the gates would hide some, so it isn't used.
    @Test func anIncompleteUnitListFallsBackToOneUnit() {
        let state = Self.parse(["mmu": Self.mmu(), "mmu_machine": ["unit_0": ["name": "ercf", "first_gate": 0, "num_gates": 2]]])
        #expect(state.units.map(\.name) == ["MMU"])
        #expect(state.gates.count == 4)
    }

    // MARK: Tools

    @Test func readsTheToolMacros() {
        let state = Self.parse([
            "gcode_macro T10": ["spool_id": 3], "gcode_macro T1": ["spool_id": NSNull()], "gcode_macro T0": ["spool_id": 12],
            "gcode_macro START": ["spool_id": 9], "gcode_macro T2": ["other": 1]
        ])
        #expect(state.tools.map(\.id) == [.tool(0), .tool(1), .tool(10)])
        #expect(state.tools.map(\.spoolID) == [12, nil, 3])
        #expect(state.tools.map(\.name) == ["T0", "T1", "T10"])
    }

    /// Happy Hare's own T macros choose a gate, so the gates hold the spools.
    @Test func gatesReplaceTheTools() {
        #expect(Self.parse(["mmu": Self.mmu(), "gcode_macro T0": ["spool_id": 12]]).tools.isEmpty)
    }

    @Test func theToolInUse() {
        #expect(Self.parse(["toolhead": ["extruder": "extruder1"], "extruder": [:], "extruder1": [:]]).toolInUse == 1)
        // One extruder says nothing about which of several tools is picked up.
        #expect(Self.parse(["toolhead": ["extruder": "extruder"], "extruder": [:]]).toolInUse == nil)
        #expect(Self.parse(["toolchanger": ["tool_number": 3], "toolhead": ["extruder": "extruder"], "extruder": [:], "extruder1": [:]]).toolInUse == 3)
        #expect(Self.parse(["toolchanger": ["tool_number": -1], "toolhead": ["extruder": "extruder"], "extruder": [:], "extruder1": [:]]).toolInUse == nil)
    }

    // MARK: What the tab shows

    @Test func oneHeadHoldsTheActiveSpool() {
        let state = Self.parse(["extruder": [:]])
        #expect(state.heads(activeSpoolID: 5) == [KlipperSlot(id: .active, spoolID: 5)])
        #expect(state.targets(activeSpoolID: 5).map(\.id) == [.active])
    }

    @Test func toolsAreTheHeads() {
        let state = Self.parse(["gcode_macro T0": ["spool_id": 12], "gcode_macro T1": ["spool_id": NSNull()]])
        #expect(state.heads(activeSpoolID: 12).map(\.id) == [.tool(0), .tool(1)])
        #expect(state.targets(activeSpoolID: 12).map(\.id) == [.tool(0), .tool(1)])
    }

    @Test func withGatesTheHeadShowsTheLoadedOne() {
        let state = Self.parse(["mmu": Self.mmu()])
        #expect(state.heads(activeSpoolID: 99) == [KlipperSlot(id: .active, spoolID: 7, material: "PLA", colorHex: "AABBCC", fill: .loaded)])
        #expect(state.targets(activeSpoolID: 99).map(\.id) == [.gate(0), .gate(1), .gate(2), .gate(3)])
        let unloaded = Self.parse(["mmu": Self.mmu(["filament": "Unloaded"])])
        #expect(unloaded.heads(activeSpoolID: 99) == [KlipperSlot(id: .active, spoolID: nil, fill: .empty)])
    }

    @Test func subscribesOnlyToWhatThePrinterHas() {
        let wanted = KlipperState.subscription(objects: ["mmu", "mmu_machine", "gcode_macro T0", "gcode_macro PRINT_END", "extruder", "toolchanger"])
        #expect(Set(wanted.keys) == ["mmu", "mmu_machine", "gcode_macro T0", "toolchanger"])
        // The rest of `mmu` changes with every millimetre of filament.
        #expect((wanted["mmu"] as? [String])?.contains("gate_spool_id") == true)
    }
}
