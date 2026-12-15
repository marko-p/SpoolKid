//
//  PrusaHeads.swift
//  SpoolKid
//
//  Purpose: A Prusa printer's heads and MMU slots, read from the tool tree
//  Prusa Connect Local reports, and which Spoolman Connect row belongs to
//  each. Pure: the Printer tab and the service only draw and act on this.
//

//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

import Foundation

/// One slot of a head's feeder (an MMU), tool id "X.k".
nonisolated struct PrusaSlot: Equatable, Sendable, Identifiable {
    /// 0-based; shown as "Slot 1".
    let index: Int
    let toolID: String
    let material: String?
    let isActive: Bool

    var id: String { toolID }
    var name: String {
        String(localized: "Slot \(index + 1)", comment: "Prusa printer: one slot of a head's MMU feeder, 1-based, such as Slot 3.")
    }
}

/// One print head, tool id "X".
nonisolated struct PrusaHead: Equatable, Sendable, Identifiable {
    /// 0-based; shown as "Head 1".
    let index: Int
    let toolID: String
    let material: String?
    let isActive: Bool
    let nozzleTemp: Int?
    let nozzleTarget: Int?
    let nozzleDiameter: Double?
    let slots: [PrusaSlot]

    var id: String { toolID }
    var name: String { Self.name(index) }

    static func name(_ index: Int) -> String {
        String(localized: "Head \(index + 1)", comment: "Prusa printer: one print head, 1-based, such as Head 2.")
    }
}

/// Where a spool can be assigned: a head without a feeder, or one slot of a feeder.
nonisolated struct PrusaTarget: Equatable, Sendable, Identifiable, Hashable {
    let toolID: String
    let head: Int
    /// Nil for the head itself.
    let slot: Int?

    var id: String { toolID }

    var name: String {
        guard let slot else { return PrusaHead.name(head) }
        return String(localized: "Head \(head + 1) · Slot \(slot + 1)",
                      comment: "Prusa printer: one MMU slot of one head, both 1-based, such as Head 1 · Slot 3.")
    }
}

nonisolated enum PrusaHeads {
    /// Heads from the tool tree, numbered by their key; a disabled (null) tool
    /// is left out. Slots "X.k" go under head X. Without a tool tree, the flat
    /// state's "/tools/N/…" paths stand in for it.
    static func make(device: PCLDevice) -> [PrusaHead] {
        guard let tree = device.tools?.tools, !tree.isEmpty else { return fromState(device.state) }
        var heads: [PrusaHead] = []
        for (key, tool) in tree {
            guard let tool, let index = Int(key) else { continue }
            let slots: [PrusaSlot] = tree.compactMap { slotKey, slotTool in
                guard let slotTool, let slot = slotIndex(slotKey, head: key) else { return nil }
                return PrusaSlot(index: slot, toolID: slotKey, material: slotTool.material, isActive: slotTool.active == true)
            }
            .sorted { $0.index < $1.index }
            heads.append(PrusaHead(
                index: index, toolID: key, material: tool.material, isActive: tool.active == true,
                nozzleTemp: tool.nozzleTemp.map { Int($0.rounded()) } ?? device.state["/tools/\(key)/nozzle_temp"]?.number.map { Int($0.rounded()) },
                nozzleTarget: tool.nozzleTargetTemp.map { Int($0.rounded()) } ?? device.state["/tools/\(key)/nozzle_target_temp"]?.number.map { Int($0.rounded()) },
                nozzleDiameter: tool.nozzleDiameter, slots: slots))
        }
        return heads.sorted { $0.index < $1.index }
    }

    /// The places a spool can be assigned, in order: each slot of a head with a
    /// feeder, else the head itself.
    static func targets(_ heads: [PrusaHead]) -> [PrusaTarget] {
        heads.flatMap { head in
            head.slots.isEmpty
                ? [PrusaTarget(toolID: head.toolID, head: head.index, slot: nil)]
                : head.slots.map { PrusaTarget(toolID: $0.toolID, head: head.index, slot: $0.index) }
        }
    }

    /// The head that prints now: the one the printer marks active.
    static func activeHead(_ heads: [PrusaHead]) -> PrusaHead? {
        heads.first { $0.isActive } ?? (heads.count == 1 ? heads.first : nil)
    }

    /// The material the printer reports at a tool.
    static func material(at toolID: String, in heads: [PrusaHead]) -> String? {
        for head in heads {
            if head.toolID == toolID { return head.material }
            if let slot = head.slots.first(where: { $0.toolID == toolID }) { return slot.material }
        }
        return nil
    }

    private static func slotIndex(_ key: String, head: String) -> Int? {
        let parts = key.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 2, parts[0] == head else { return nil }
        return Int(parts[1])
    }

    private static func fromState(_ state: [String: PCLValue]) -> [PrusaHead] {
        let count = state["/tool_count"]?.number.map { Int($0) } ?? 0
        return (0..<count).compactMap { index in
            if state["/tools/\(index)/enabled"]?.bool == false { return nil }
            return PrusaHead(
                index: index, toolID: String(index),
                material: state["/tools/\(index)/material_package_instance/package/material/abbreviation"]?.string,
                isActive: state["/tools/\(index)/active"]?.bool == true,
                nozzleTemp: state["/tools/\(index)/nozzle_temp"]?.number.map { Int($0.rounded()) },
                nozzleTarget: state["/tools/\(index)/nozzle_target_temp"]?.number.map { Int($0.rounded()) },
                nozzleDiameter: state["/tools/\(index)/features/nozzle_diameter"]?.number,
                slots: [])
        }
    }
}

nonisolated enum PrusaPositions {
    /// This printer's row for a tool.
    static func row(_ toolID: String, device: String, in positions: [PCLPosition]) -> PCLPosition? {
        positions.first { $0.device == device && $0.tool == toolID }
    }

    /// Where on this printer a spool is assigned now, other than `except`.
    static func tool(holding spoolID: Int, device: String, in positions: [PCLPosition], except: String? = nil) -> String? {
        positions.first { $0.device == device && $0.spoolID == spoolID && $0.tool != except }?.tool
    }
}

/// How far SpoolKid reaches a Prusa printer through PCL.
nonisolated enum PrusaConnection: Equatable, Sendable {
    case connecting
    case online
    /// PCL itself does not answer, with the reason.
    case offline(String)
    /// PCL answers, but the printer is not connected to it.
    case printerAway
    /// PCL refused SpoolKid's token: pair again.
    case tokenRefused
}
