//
//  KlipperSlots.swift
//  SpoolKid
//
//  Purpose: The places on a Klipper printer that hold a spool: the one spool
//  Moonraker tracks, a tool macro's `spool_id` (the setup Mainsail and Fluidd
//  document for toolchangers), a gate of a Happy Hare unit, or a lane of an AFC
//  unit (`AfcLanes`). Built from Moonraker status objects. Happy Hare's `mmu` and `mmu_machine` are read as
//  its documentation describes them (v4; v3's names from its older wiki).
//

//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

import Foundation

nonisolated enum KlipperSlotID: Hashable, Sendable {
    /// Moonraker's active spool, the one its usage is booked to.
    case active
    /// `gcode_macro T<n>`.
    case tool(Int)
    /// A Happy Hare gate, by its number across all units.
    case gate(Int)
    /// An AFC lane, by the name AFC's commands use.
    case lane(String)
    /// One of several extruders fed by AFC lanes. It shows a lane's spool and takes none itself.
    case head(Int)
}

nonisolated enum KlipperSlotFill: Equatable, Sendable {
    case unknown, empty, ready, loaded
}

nonisolated struct KlipperSlot: Equatable, Identifiable, Sendable {
    let id: KlipperSlotID
    /// The Spoolman spool there, nil without one.
    var spoolID: Int?
    /// What the printer says about the filament; gates and lanes only.
    var material: String? = nil
    var filamentName: String? = nil
    var colorHex: String? = nil
    var fill: KlipperSlotFill = .unknown
    /// The extruder it feeds, where the printer says so; AFC lanes only.
    var extruder: Int? = nil

    var name: String {
        switch id {
        case .active: String(localized: "Print Head", comment: "Name of a Klipper printer's only print head, on its sheet and in Assign Spool.")
        case .tool(let number): "T\(number)"
        case .gate(let number): String(localized: "Gate \(number)", comment: "Name of one gate (filament slot) of a multi-material unit run by Happy Hare on a Klipper printer. %lld is Happy Hare's own gate number, starting at 0.")
        case .lane(let name): name
        case .head(let number): String(localized: "Print Head \(number)", comment: "Name of one of a Klipper printer's print heads, on its sheet. %lld is Klipper's own extruder number, starting at 0.")
        }
    }
}

nonisolated extension KlipperSlot {
    /// The tool's or gate's own number; nil for the only head and for a lane, which has a name.
    var number: Int? {
        switch id {
        case .active, .lane: nil
        case .tool(let number), .gate(let number), .head(let number): number
        }
    }
}

/// One multi-material unit, such as an ERCF.
nonisolated struct MmuUnit: Equatable, Identifiable, Sendable {
    let id: Int
    let name: String
    let gates: [KlipperSlot]
}

/// Happy Hare's `spoolman_support`: who owns the gate map.
nonisolated enum MmuSpoolmanMode: String, Sendable {
    case off, readonly, push, pull
}

nonisolated struct KlipperState: Equatable, Sendable {
    var tools: [KlipperSlot] = []
    var units: [MmuUnit] = []
    var mode: MmuSpoolmanMode = .off
    /// The number of the tool picked up now, when the printer says so.
    var toolInUse: Int?
    var extruderCount = 0
    /// The printer has `[save_variables]`, so a tool's spool can outlast a restart.
    var savesVariables = false

    var gates: [KlipperSlot] { units.flatMap(\.gates) }

    /// What the head row shows. With units it is the loaded slot, whose spool the head has.
    func heads(activeSpoolID: Int?) -> [KlipperSlot] {
        if !units.isEmpty {
            // AFC keeps a lane loaded in each extruder, in use or not.
            let ids: [KlipperSlotID] = extruderCount > 1 && gates.contains { $0.extruder != nil } ? (0..<extruderCount).map { .head($0) } : [.active]
            return ids.map { id in
                guard let slot = loaded(at: id) else { return KlipperSlot(id: id, fill: .empty) }
                return KlipperSlot(id: id, spoolID: slot.spoolID, material: slot.material,
                                   filamentName: slot.filamentName, colorHex: slot.colorHex, fill: .loaded)
            }
        }
        return tools.isEmpty ? [KlipperSlot(id: .active, spoolID: activeSpoolID)] : tools
    }

    /// Where a spool can be assigned.
    func targets(activeSpoolID: Int?) -> [KlipperSlot] {
        units.isEmpty ? heads(activeSpoolID: activeSpoolID) : gates
    }

    /// The slot whose filament is in `head`; nil when it is empty or takes spools itself.
    func loaded(at head: KlipperSlotID) -> KlipperSlot? {
        switch head {
        case .active: gates.first { $0.fill == .loaded }
        case .head(let number): gates.first { $0.fill == .loaded && $0.extruder == number }
        case .tool, .gate, .lane: nil
        }
    }

    // MARK: Reading

    /// The rest of `mmu` changes with every millimetre of filament.
    private static let mmuFields = [
        "num_gates", "gate", "filament", "spoolman_support", "gate_status", "gate_material", "gate_filament_name",
        "gate_name", "gate_color", "gate_color_rgb", "gate_spool_id"
    ]

    /// Moonraker's `objects` for a subscribe or a query. Tool macros are asked
    /// for whole: a field one doesn't have would come back null, like an empty `spool_id`.
    static func subscription(objects: [String]) -> [String: Any] {
        var wanted: [String: Any] = [:]
        for object in objects where toolNumber(object) != nil || object == "mmu_machine" { wanted[object] = NSNull() }
        if objects.contains("mmu") { wanted["mmu"] = mmuFields }
        for lane in AfcLanes.objects(objects) { wanted[lane] = AfcLanes.fields }
        if objects.contains("toolchanger") { wanted["toolchanger"] = ["tool_number"] }
        return wanted
    }

    static func parse(
        status: [String: [String: Any]], objects: [String], lanePlaces: [String: AfcLanePlace] = [:]
    ) -> KlipperState {
        var state = KlipperState()
        state.savesVariables = objects.contains("save_variables")
        state.extruderCount = KlipperObjects.extruderCount(objects)
        state.toolInUse = toolInUse(status: status, extruders: state.extruderCount)
        if let mmu = status["mmu"], let count = mmu["num_gates"] as? Int, count > 0 {
            state.mode = (mmu["spoolman_support"] as? String).flatMap(MmuSpoolmanMode.init) ?? .off
            let gates = (0..<count).map { gate($0, mmu: mmu, mode: state.mode) }
            state.units = units(status["mmu_machine"], gates: gates)
        } else {
            state.units = AfcLanes.units(status: status, objects: objects, places: lanePlaces)
        }
        if state.units.isEmpty {
            state.tools = status.compactMap { object, fields in
                guard let number = toolNumber(object), let spool = fields["spool_id"] else { return nil }
                return KlipperSlot(id: .tool(number), spoolID: spoolID(spool))
            }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        }
        return state
    }

    /// The number of `gcode_macro T<n>`; nil for any other object.
    private static func toolNumber(_ object: String) -> Int? {
        let prefix = "gcode_macro T"
        guard object.hasPrefix(prefix) else { return nil }
        let digits = object.dropFirst(prefix.count)
        return digits.allSatisfy(\.isASCII) && digits.allSatisfy(\.isNumber) ? Int(digits) : nil
    }

    /// The toolchanger's own answer, else the active extruder's number. A lone
    /// extruder says nothing about which of several tools is picked up.
    private static func toolInUse(status: [String: [String: Any]], extruders: Int) -> Int? {
        if let number = status["toolchanger"]?["tool_number"] as? Int { return number >= 0 ? number : nil }
        guard extruders > 1, let active = status["toolhead"]?["extruder"] as? String else { return nil }
        return (0..<extruders).first { PrinterLiveStatus.extruderObject($0) == active }
    }

    /// Ids start at 1; Happy Hare uses -1 for none, a macro null, "" or 0.
    static func spoolID(_ value: Any?) -> Int? {
        (value as? Int ?? (value as? String).flatMap(Int.init)).flatMap { $0 > 0 ? $0 : nil }
    }

    /// Moonraker sends changed fields one by one, so a list can be missing or
    /// shorter than `num_gates` for a moment: that reads as unknown.
    private static func gate(_ index: Int, mmu: [String: Any], mode: MmuSpoolmanMode) -> KlipperSlot {
        func at(_ key: String) -> Any? {
            guard let list = mmu[key] as? [Any], list.indices.contains(index) else { return nil }
            return list[index]
        }
        var fill: KlipperSlotFill = switch at("gate_status") as? Int {
        case 0: .empty
        case 1, 2: .ready
        default: .unknown
        }
        if mmu["gate"] as? Int == index, mmu["filament"] as? String == "Loaded" { fill = .loaded }
        return KlipperSlot(
            id: .gate(index), spoolID: mode == .off ? nil : spoolID(at("gate_spool_id")),
            material: ToolheadState.stated(at("gate_material")),
            filamentName: ToolheadState.stated(at("gate_filament_name")) ?? ToolheadState.stated(at("gate_name")),
            colorHex: colorHex(name: at("gate_color") as? String, rgb: at("gate_color_rgb") as? [Any]), fill: fill
        )
    }

    /// `gate_color` is a hex or a W3C color name; a name's color is in the RGB
    /// list. Without a name there is no color, though the list then reads black.
    private static func colorHex(name: String?, rgb: [Any]?) -> String? {
        guard let name = ToolheadState.stated(name) else { return nil }
        if let hex = FilamentColors.normalizedHex(name) { return String(hex.prefix(6)) }
        let parts = (rgb ?? []).compactMap { ($0 as? NSNumber)?.doubleValue }
        guard parts.count == 3 else { return nil }
        return parts.map { String(format: "%02X", Int((min(max($0, 0), 1) * 255).rounded())) }.joined()
    }

    /// The units `mmu_machine` lists, when together they cover every gate; else one.
    private static func units(_ machine: [String: Any]?, gates: [KlipperSlot]) -> [MmuUnit] {
        var units: [MmuUnit] = []
        var next = 0
        while let fields = machine?["unit_\(units.count)"] as? [String: Any],
              let first = fields["first_gate"] as? Int, let count = fields["num_gates"] as? Int,
              first == next, count > 0, first + count <= gates.count {
            units.append(MmuUnit(
                id: units.count,
                name: ToolheadState.stated(fields["display_name"]) ?? ToolheadState.stated(fields["name"]) ?? "MMU",
                gates: Array(gates[first..<(first + count)])
            ))
            next = first + count
        }
        return next == gates.count ? units : [MmuUnit(id: 0, name: "MMU", gates: gates)]
    }
}
