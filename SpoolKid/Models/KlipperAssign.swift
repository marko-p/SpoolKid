//
//  KlipperAssign.swift
//  SpoolKid
//
//  Purpose: What Assign and Clear send to a Klipper printer, by the place the
//  spool goes to and Happy Hare's Spoolman mode. The commands are from Happy
//  Hare's Command Reference, Klipper's G-Codes page and Moonraker's API docs.
//

//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

import Foundation

/// What a gate can be told about a filament.
nonisolated struct KlipperFilament: Equatable, Sendable {
    let spoolID: Int
    var name: String? = nil
    var vendor: String? = nil
    var material: String? = nil
    var colorHex: String? = nil
    var temperature: Int? = nil
}

extension KlipperFilament {
    @MainActor init(spool: Spool) {
        let hex = spool.filament.colors.primaryHex.flatMap(FilamentColors.normalizedHex)
        self.init(
            spoolID: spool.id, name: spool.filament.name, vendor: spool.filament.vendor?.name, material: spool.filament.material,
            colorHex: hex.map { String($0.prefix(6)) }, temperature: spool.filament.settingsExtruderTemp
        )
    }
}

nonisolated enum KlipperAssignStep: Equatable, Sendable {
    case gcode(String)
    /// Moonraker's active spool; nil for none.
    case activeSpool(Int?)
}

nonisolated enum KlipperAssignRefusal: Equatable, Sendable {
    case offline, printing, noSpoolman, otherSpoolman, gatesFollowSpoolman

    var message: String {
        switch self {
        case .offline:
            String(localized: "The printer is not connected.", comment: "Printer error: no connection to the printer is open.")
        case .printing: PrinterService.busyMessage
        case .noSpoolman:
            String(localized: "This printer isn't connected to Spoolman, so it can't keep a spool. Add [spoolman] to its Moonraker settings.", comment: "Why Assign Spool is off on a Klipper printer: its Moonraker has no Spoolman server. [spoolman] is the name of a section in moonraker.conf; keep it. Spoolman and Moonraker are product names.")
        case .otherSpoolman:
            String(localized: "This printer uses another Spoolman than SpoolKid, so it wouldn't know this spool.", comment: "Why Assign Spool is off on a Klipper printer: a spool number only means something to the Spoolman that gave it. Spoolman and SpoolKid are product names.")
        case .gatesFollowSpoolman:
            String(localized: "Happy Hare takes its gates from another Spoolman than SpoolKid's, so they can't be changed here.", comment: "Why Assign Spool is off on a gate of a Happy Hare unit: its spoolman_support is set to pull, and that Spoolman is not the one SpoolKid uses. Happy Hare, Spoolman and SpoolKid are product names.")
        }
    }
}

nonisolated enum KlipperAssignPlan: Equatable, Sendable {
    case steps([KlipperAssignStep])
    case refused(KlipperAssignRefusal)
}

nonisolated enum KlipperAssignOutcome: Equatable, Sendable {
    case confirmed
    case notConfirmed
    case refused(String)

    var alertTitle: String {
        switch self {
        case .notConfirmed:
            String(localized: "Couldn't Confirm", comment: "Alert title: a Prusa printer's spool assignment was sent, but reading it back never showed it.")
        default:
            String(localized: "Couldn't Assign", comment: "Alert title: a spool could not be assigned to a printer toolhead.")
        }
    }

    var message: String? {
        switch self {
        case .confirmed: nil
        case .notConfirmed:
            String(localized: "The printer took the change but doesn't show it. Check it on the printer.", comment: "Why a spool assignment on a Klipper printer counts as failed: the command was accepted, but the printer's state never showed the spool.")
        case .refused(let reason): reason
        }
    }
}

nonisolated enum KlipperAssign {
    static func plan(
        _ filament: KlipperFilament, to id: KlipperSlotID, state: KlipperState, sharesSpoolman: Bool, hasSpoolman: Bool
    ) -> KlipperAssignPlan {
        let spoolID = filament.spoolID
        switch id {
        case .active, .tool:
            guard hasSpoolman else { return .refused(.noSpoolman) }
            guard sharesSpoolman else { return .refused(.otherSpoolman) }
            guard case .tool(let number) = id else { return .steps([.activeSpool(spoolID)]) }
            let elsewhere = state.tools.filter { $0.spoolID == spoolID && $0.id != id }.flatMap { slot -> [KlipperAssignStep] in
                if case .tool(let other) = slot.id { linkTool(nil, number: other, state: state) } else { [] }
            }
            let active: [KlipperAssignStep] = state.toolInUse == number ? [.activeSpool(spoolID)] : []
            return .steps(elsewhere + linkTool(spoolID, number: number, state: state) + active)
        case .gate(let gate):
            if state.mode == .pull, !sharesSpoolman { return .refused(.gatesFollowSpoolman) }
            guard sendsSpoolID(to: id, state: state, sharesSpoolman: sharesSpoolman) else {
                let hadSpool = state.gates.first { $0.id == id }?.spoolID != nil
                return .steps((hadSpool ? clearPlan(id, state: state) : []) + [.gcode(describe(filament, gate: gate))])
            }
            // Spoolman moves the spool itself.
            if state.mode == .pull { return .steps([.gcode("MMU_SPOOLMAN GATE=\(gate) SPOOLID=\(spoolID)")]) }
            let elsewhere = state.gates.filter { $0.spoolID == spoolID && $0.id != id }.flatMap { clearPlan($0.id, state: state) }
            return .steps(elsewhere + [.gcode("MMU_GATE_MAP GATE=\(gate) SPOOLID=\(spoolID)")])
        case .lane(let lane):
            guard sharesSpoolman else {
                let hadSpool = state.gates.first { $0.id == id }?.spoolID != nil
                return .steps((hadSpool ? clearPlan(id, state: state) : []) + describe(filament, lane: lane))
            }
            let elsewhere = state.gates.filter { $0.spoolID == spoolID && $0.id != id }.flatMap { clearPlan($0.id, state: state) }
            return .steps(elsewhere + [.gcode("SET_SPOOL_ID LANE=\(lane) SPOOL_ID=\(spoolID)")])
        case .head: return .steps([])
        }
    }

    static func clearPlan(_ id: KlipperSlotID, state: KlipperState) -> [KlipperAssignStep] {
        switch id {
        case .active: [.activeSpool(nil)]
        case .tool(let number): linkTool(nil, number: number, state: state) + (state.toolInUse == number ? [.activeSpool(nil)] : [])
        case .gate(let gate): [.gcode(state.mode == .pull ? "MMU_SPOOLMAN GATE=\(gate)" : "MMU_GATE_MAP GATE=\(gate) SPOOLID=-1")]
        case .lane(let lane): [.gcode("SET_SPOOL_ID LANE=\(lane) SPOOL_ID=")]
        case .head: []
        }
    }

    /// Else a gate or lane gets the filament's name, material and color, and nothing tracks the spool.
    static func sendsSpoolID(to id: KlipperSlotID, state: KlipperState, sharesSpoolman: Bool) -> Bool {
        switch id {
        case .gate: sharesSpoolman && state.mode != .off
        case .lane: sharesSpoolman
        case .active, .tool, .head: true
        }
    }

    /// Whether the printer's state shows `filament` at `id`.
    static func isShown(_ filament: KlipperFilament, at id: KlipperSlotID, slots: [KlipperSlot], bySpoolID: Bool) -> Bool {
        guard let slot = slots.first(where: { $0.id == id }) else { return false }
        func same(_ sent: String?, _ shown: String?) -> Bool {
            sent.map { [$0, PrinterCommands.sanitized($0)].contains { $0.caseInsensitiveCompare(shown ?? "") == .orderedSame } } ?? true
        }
        if bySpoolID {
            guard case .lane = id else { return slot.spoolID == filament.spoolID }
            // AFC asks Spoolman after it took the number. The material shows that Spoolman answered.
            return slot.spoolID == filament.spoolID && same(ToolheadState.stated(filament.material), slot.material)
        }
        return same(filament.material, slot.material) && same(filament.colorHex, slot.colorHex)
    }

    /// The variable Mainsail and Fluidd document. The tool's macro makes its spool the active one at the next
    /// tool change. They restore it after a restart from the saved variable `t<n>__spool_id`.
    private static func linkTool(_ spoolID: Int?, number: Int, state: KlipperState) -> [KlipperAssignStep] {
        let value = spoolID.map(String.init) ?? "None"
        let saved: [KlipperAssignStep] = state.savesVariables ? [.gcode("SAVE_VARIABLE VARIABLE=t\(number)__spool_id VALUE=\(value)")] : []
        return [.gcode(PrinterCommands.linkSpool(spoolID, toolhead: number))] + saved
    }

    /// An empty value clears what an earlier filament left there.
    private static func describe(_ filament: KlipperFilament, lane: String) -> [KlipperAssignStep] {
        func text(_ value: String?) -> String { "\"\(PrinterCommands.sanitized(value ?? ""))\"" }
        var steps: [KlipperAssignStep] = []
        if let material = filament.material { steps.append(.gcode("SET_MATERIAL LANE=\(lane) MATERIAL=\(text(material))")) }
        if let color = filament.colorHex { steps.append(.gcode("SET_COLOR LANE=\(lane) COLOR=\(color)")) }
        return steps + [.gcode("SET_FILAMENT_INFO LANE=\(lane) VENDOR=\(text(filament.vendor)) NAME=\(text(filament.name))")]
    }

    private static func describe(_ filament: KlipperFilament, gate: Int) -> String {
        var parts = ["MMU_GATE_MAP GATE=\(gate)"]
        if let name = filament.name { parts.append("NAME=\"\(PrinterCommands.sanitized(name))\"") }
        if let material = filament.material { parts.append("MATERIAL=\"\(PrinterCommands.sanitized(material))\"") }
        if let color = filament.colorHex { parts.append("COLOR=\(color)") }
        if let temperature = filament.temperature { parts.append("TEMP=\(temperature)") }
        return parts.joined(separator: " ")
    }
}
