//
//  AfcLanes.swift
//  SpoolKid
//
//  Purpose: The lanes of units run by AFC (Box Turtle, HTLF and others), read
//  as the same units and slots as Happy Hare's gates.
//
//  Clean room: AFC is GPL-3.0. Written from its documentation, its changelog
//  and what people report their printers show.
//

//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

import Foundation

/// Where a lane belongs, from the printer's configuration.
nonisolated struct AfcLanePlace: Equatable, Sendable {
    var unit: String?
    /// Its number in the unit.
    var position: Int?
    /// The number of the extruder it feeds.
    var extruder: Int?
}

nonisolated enum AfcLanes {
    /// The rest of a lane changes all through a print.
    static let fields = ["spool_id", "material", "color", "filament_name", "prep", "load", "tool_loaded"]

    static func objects(_ objects: [String]) -> [String] { objects.filter { name($0) != nil } }

    private static let extruderPrefix = "AFC_extruder "

    /// `AFC_stepper lane1` and `AFC_lane lane1` are both the lane `lane1`.
    private static func name(_ object: String) -> String? {
        ["AFC_stepper ", "AFC_lane "].first { object.hasPrefix($0) }.map { String(object.dropFirst($0.count)) }
    }

    /// Where the lanes belong, by lane name, from Klipper's `configfile.config`:
    /// `unit: Turtle_1:1` on the lane, and `extruder:` on the lane or on its unit.
    /// A toolchanger's toolhead that no lane feeds is itself a lane, named like its `AFC_extruder` section.
    static func places(config: [String: Any]) -> [String: AfcLanePlace] {
        let sections = config.compactMapValues { $0 as? [String: Any] }
        /// An `AFC_extruder` section with a name of its own says which extruder it is.
        func extruder(_ name: String?) -> Int? {
            name.flatMap { number(sections[extruderPrefix + $0]?["extruder_name"] as? String ?? $0) }
        }
        var places: [String: AfcLanePlace] = [:]
        for (section, options) in sections where section.hasPrefix(extruderPrefix) {
            guard let unit = options["toolchanger_unit"] as? String else { continue }
            let name = String(section.dropFirst(extruderPrefix.count))
            places[name] = AfcLanePlace(unit: unit, extruder: extruder(name))
        }
        for (section, options) in sections {
            guard let lane = name(section) else { continue }
            let unit = (options["unit"] as? String)?.split(separator: ":", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) } ?? []
            let shared = sections.first { other, options in
                other.hasPrefix("AFC_") && other.hasSuffix(" " + (unit.first ?? "")) && options["extruder"] != nil
            }
            places[lane] = AfcLanePlace(
                unit: unit.first, position: unit.count > 1 ? Int(unit[1]) : nil,
                extruder: extruder((options["extruder"] ?? shared?.value["extruder"]) as? String)
            )
        }
        return places
    }

    /// `extruder` is number 0, `extruder1` number 1.
    private static func number(_ name: String) -> Int? {
        guard name.hasPrefix("extruder") else { return nil }
        return name == "extruder" ? 0 : Int(name.dropFirst("extruder".count))
    }

    /// One unit per name, and one called AFC for lanes whose unit isn't known.
    static func units(status: [String: [String: Any]], objects: [String], places: [String: AfcLanePlace]) -> [MmuUnit] {
        let lanes = self.objects(objects).compactMap { object in
            name(object).map { lane($0, fields: status[object] ?? [:], place: places[$0]) }
        }
        func before(_ one: String, _ other: String) -> Bool { one.localizedStandardCompare(other) == .orderedAscending }
        let byUnit = Dictionary(grouping: lanes) { places[$0.name]?.unit }
        let names = byUnit.keys.compactMap { $0 }.sorted(by: before) + (byUnit[nil] == nil ? [] : [nil])
        return names.enumerated().map { index, unit in
            let sorted = (byUnit[unit] ?? []).sorted { one, other in
                let (first, second) = (places[one.name]?.position, places[other.name]?.position)
                if let first, let second, first != second { return first < second }
                return before(one.name, other.name)
            }
            return MmuUnit(id: index, name: unit ?? "AFC", gates: sorted)
        }
    }

    private static func lane(_ name: String, fields: [String: Any], place: AfcLanePlace?) -> KlipperSlot {
        let sensors = [fields["prep"], fields["load"]].compactMap { $0 as? Bool }
        let fill: KlipperSlotFill = if fields["tool_loaded"] as? Bool == true {
            .loaded
        } else if sensors.isEmpty {
            .unknown
        } else {
            sensors.contains(true) ? .ready : .empty
        }
        let spoolID = KlipperState.spoolID(fields["spool_id"])
        let material = ToolheadState.stated(fields["material"])
        // An empty lane reports black.
        let color = spoolID == nil && material == nil ? nil : ToolheadState.stated(fields["color"])
        return KlipperSlot(
            id: .lane(name), spoolID: spoolID, material: material, filamentName: ToolheadState.stated(fields["filament_name"]),
            colorHex: color.flatMap(FilamentColors.normalizedHex).map { String($0.prefix(6)) }, fill: fill, extruder: place?.extruder
        )
    }
}
