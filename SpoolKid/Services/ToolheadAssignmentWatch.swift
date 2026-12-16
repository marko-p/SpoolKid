//
//  ToolheadAssignmentWatch.swift
//  SpoolKid
//
//  Purpose: Notices when something the app put on a toolhead is gone. Stored,
//  because an unload usually happens while the app is closed. Scoped to the
//  printer's address: toolhead 1 of another printer is a different toolhead.
//

//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

import Foundation

nonisolated enum ToolheadNote: Equatable, Sendable {
    case clearedWhenUnloaded
    case clearedOnPrinter
    case replacedByTag
    case changedOnPrinter

    var message: String {
        switch self {
        case .clearedWhenUnloaded: String(localized: "Cleared when unloaded", comment: "Printer tab, note on a toolhead card: the printer forgot the assigned filament when it was unloaded.")
        case .clearedOnPrinter: String(localized: "Cleared on the printer", comment: "Printer tab, note on a toolhead card: someone cleared the toolhead on the printer itself.")
        case .replacedByTag: String(localized: "Replaced when its tag was read", comment: "Printer tab, note on a toolhead card: the printer read the spool's tag and replaced what the app had assigned.")
        case .changedOnPrinter: String(localized: "Changed on the printer", comment: "Printer tab, note on a toolhead card: someone changed the toolhead on the printer itself.")
        }
    }
}

nonisolated struct ToolheadAssignmentWatch: Codable, Equatable, Sendable {
    var address: String
    var assignments: [Int: ToolheadAssignment] = [:]

    /// Nil while the toolhead still shows what was sent.
    static func note(for assignment: ToolheadAssignment, state: ToolheadState) -> ToolheadNote? {
        if !state.hasData { return state.isLoaded ? .clearedOnPrinter : .clearedWhenUnloaded }
        if PrinterCommands.confirms(assignment, state: state) { return nil }
        return state.tagUID == nil ? .changedOnPrinter : .replacedByTag
    }

    func notes(for toolheads: [ToolheadState]) -> [Int: ToolheadNote] {
        var result: [Int: ToolheadNote] = [:]
        for toolhead in toolheads {
            if let assignment = assignments[toolhead.index],
               let note = Self.note(for: assignment, state: toolhead) {
                result[toolhead.index] = note
            }
        }
        return result
    }

    /// The watch for one saved printer, scoped to its address.
    static func load(printerID: UUID, address: String, defaults: UserDefaults) -> ToolheadAssignmentWatch {
        guard let stored = loadAll(defaults)[printerID.uuidString], ServerAddress.identity(of: stored.address) == ServerAddress.identity(of: address) else {
            return ToolheadAssignmentWatch(address: address)
        }
        return stored
    }

    /// False when the watches could not be encoded; the stored watches are left as they were.
    @discardableResult
    func save(printerID: UUID, to defaults: UserDefaults) -> Bool {
        var all = Self.loadAll(defaults)
        all[printerID.uuidString] = self
        return Self.storeAll(all, in: defaults)
    }

    /// False when the watches could not be encoded; the stored watches are left as they were.
    @discardableResult
    static func remove(printerID: UUID, from defaults: UserDefaults) -> Bool {
        var all = loadAll(defaults)
        all[printerID.uuidString] = nil
        return storeAll(all, in: defaults)
    }

    private static func storeAll(_ all: [String: ToolheadAssignmentWatch], in defaults: UserDefaults) -> Bool {
        guard let data = try? JSONEncoder().encode(all) else { return false }
        defaults.set(data, forKey: AppConfig.printerAssignmentWatchesKey)
        return true
    }

    private static func loadAll(_ defaults: UserDefaults) -> [String: ToolheadAssignmentWatch] {
        guard let data = defaults.data(forKey: AppConfig.printerAssignmentWatchesKey),
              let all = try? JSONDecoder().decode([String: ToolheadAssignmentWatch].self, from: data) else {
            return [:]
        }
        return all
    }
}
