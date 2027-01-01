//
//  AceStatus.swift
//  SpoolKid
//
//  Purpose: The Anycubic ACE 2 Pro units that an ace2k-firmware printer reports
//  over Moonraker: each unit's chamber readings, dryer and four bays (filament
//  present, motion, tag, and the toolhead it feeds). Field shapes were read
//  from a live U1 on 2026-11-30.
//

//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

import Foundation

nonisolated struct AceStatus: Equatable, Sendable {
    var units: [AceUnit]
    /// The multiACE state when the printer reports the `ace` object; nil for ace2k.
    var multiAce: MultiAceState? = nil

    /// The objects to subscribe to: the units list, the adapter and each unit.
    static func subscription(objects: [String]) -> [String] {
        objects.filter { $0 == "ace2k_units" || $0 == "ace2k_u1" || $0 == "ace" || isUnitObject($0) }
    }

    /// The bay that feeds `toolhead`. The adapter maps a head to a list of
    /// lanes, so several bays can: the one whose lane is active or following
    /// wins, else the one holding filament. Nil when none feeds it, or when
    /// that still leaves more than one (no guess).
    func bay(feeding toolhead: Int) -> AceBay? {
        guard let key = feeder(of: toolhead) else { return nil }
        return units.first { $0.object == key.unit }?.bays.first { $0.lane == key.lane }
    }

    /// The key of the bay that feeds `toolhead`, by the rules of `bay(feeding:)`.
    func feeder(of toolhead: Int) -> AceBayKey? {
        let candidates: [(key: AceBayKey, bay: AceBay)] = units.flatMap { unit in
            unit.bays.filter { $0.toolhead == toolhead }.map { (AceBayKey(unit: unit.object, lane: $0.lane), $0) }
        }
        if candidates.count <= 1 { return candidates.first?.key }
        let active = candidates.filter { candidate in
            switch candidate.bay.motion {
            case .following, .loading, .feeding, .unloading, .rollingBack: true
            case .idle, .other: false
            }
        }
        if active.count == 1 { return active[0].key }
        let holding = (active.isEmpty ? candidates : active).filter(\.bay.hasFilament)
        return holding.count == 1 ? holding[0].key : nil
    }

    /// The Spoolman spool multiACE has bound to the bay feeding `toolhead`,
    /// while the toolhead shows that spool's color. Data set by hand since, or
    /// refilled from the bay's tag, is not that spool's.
    func boundSpoolID(for toolhead: ToolheadState) -> Int? {
        guard let multi = multiAce, let key = feeder(of: toolhead.index),
              let unit = units.first(where: { $0.object == key.unit })?.multiAce,
              let spool = multi.binding["\(unit.index)_\(key.lane - 1)"].flatMap({ multi.spools[$0] }),
              let color = spool.colorHex, let shown = toolhead.colorHexes.first,
              shown.caseInsensitiveCompare(color) == .orderedSame else { return nil }
        return spool.spoolmanID
    }

    /// Whether another bay feeds the same toolhead as `bay`.
    func sharesHead(_ bay: AceBay) -> Bool {
        guard let toolhead = bay.toolhead else { return false }
        return units.flatMap(\.bays).filter { $0.toolhead == toolhead }.count > 1
    }

    static func parse(status: [String: [String: Any]]) -> AceStatus {
        if let ace = status["ace"] { return MultiAceStatus.parse(ace) }
        let listed = status["ace2k_units"]?["units"] as? [String]
        let objects = listed ?? status.keys.filter(isUnitObject).sorted()
        let adapterHeads = status["ace2k_u1"]?["heads"] as? [[[String: Any]]] ?? []
        let adapterLanes = status["ace2k_u1"]?["lanes"] as? [String: [String: Any]]

        var toolheadOf: [String: Int] = [:]
        for (head, entries) in adapterHeads.enumerated() {
            for entry in entries {
                guard let unit = entry["unit"] as? String, let lane = whole(entry["lane"]) else { continue }
                toolheadOf["\(unit):\(lane)"] = head
            }
        }

        let units: [AceUnit] = objects.compactMap { object in
            guard let fields = status[object] else { return nil }
            let name = unitName(object)
            let linked = fields["link_proven"] as? Bool == true
            let readings = linked && chamberValid(fields["env_valid"])
            let laneFields = fields["lanes"] as? [[String: Any]] ?? []
            let bays: [AceBay] = laneFields.enumerated().map { index, lane in
                let number = index + 1
                let key = "\(name ?? ""):\(number)"
                let adapterLane = adapterLanes?[key]
                return bay(lane: number, fields: lane, adapterLane: adapterLane, toolhead: toolheadOf[key])
            }
            return AceUnit(
                object: object,
                name: name,
                isLinked: linked,
                chamberC: readings ? number(fields["chamber"]) : nil,
                humidity: readings ? number(fields["humidity"]) : nil,
                dryer: dryer(fields["dryer"] as? [String: Any] ?? [:]),
                bays: bays
            )
        }
        return AceStatus(units: units)
    }

    /// `env_valid` is either a flag or the list of sensors now valid. The chamber
    /// sensor supplies both the chamber and the humidity readings.
    private static func chamberValid(_ value: Any?) -> Bool {
        if let flag = value as? Bool { return flag }
        if let sensors = value as? [String] { return sensors.contains("chamber") }
        return false
    }

    private static func isUnitObject(_ object: String) -> Bool {
        object == "ace2k" || object.hasPrefix("ace2k ")
    }

    private static func unitName(_ object: String) -> String? {
        guard object.hasPrefix("ace2k ") else { return nil }
        return String(object.dropFirst("ace2k ".count))
    }

    private static func dryer(_ fields: [String: Any]) -> AceDryer {
        let profile = fields["profile"] as? [String: Any]
        return AceDryer(
            state: dryerState(fields["state"] as? String ?? ""),
            targetC: whole(fields["target"]),
            remainingMinutes: whole(fields["remaining"]),
            durationMinutes: whole(fields["duration"]),
            fault: fields["fault"] as? String,
            mode: (fields["mode"] as? String).flatMap(AceDryerMode.init(rawValue:)),
            humidityAllowed: fields["humidity_allowed"] as? Bool ?? false,
            lastTempC: whole(profile?["temp"]),
            lastMinutes: whole(profile?["minutes"])
        )
    }

    static func dryerState(_ raw: String) -> AceDryerState {
        switch raw {
        case "idle": .idle
        case "starting": .starting
        case "heating": .heating
        case "drying": .drying
        case "cooldown": .cooldown
        case "fault": .fault
        default: .other(raw)
        }
    }

    private static func bay(lane: Int, fields: [String: Any], adapterLane: [String: Any]?, toolhead: Int?) -> AceBay {
        let tag = fields["tag"] as? [String: Any]
        let record = tag?["record"] as? [String: Any]
        let lastEvent = fields["last_event"] as? [String: Any]
        return AceBay(
            lane: lane,
            hasFilament: fields["insert"] as? Bool == true,
            motion: bayMotion(fields["mode"] as? String ?? ""),
            isBlocked: lastEvent?["kind"] as? String == "blocked" || adapterLane?["push_end"] as? String == "blocked",
            error: (fields["error"] as? String).flatMap { $0.isEmpty ? nil : $0 },
            tagUID: (tag?["uid"] as? String).map(SpoolMappingService.normalizeUID).flatMap { $0.isEmpty ? nil : $0 },
            tagMaterial: record?["material"] as? String,
            tagBrand: record?["brand"] as? String,
            tagColorHex: (record?["color_rgba"] as? String).flatMap(FilamentColors.normalizedHex).map { String($0.prefix(6)) },
            materialSet: adapterLane?["material_set"] as? Bool,
            toolhead: toolhead
        )
    }

    private static func bayMotion(_ raw: String) -> AceBayMotion {
        switch raw {
        case "idle": .idle
        case "loading": .loading
        case "feeding": .feeding
        case "following": .following
        case "unloading": .unloading
        case "rolling_back": .rollingBack
        default: .other(raw)
        }
    }

    /// JSON numbers arrive as either integers or doubles. JSON booleans bridge
    /// to NSNumber too, so they are rejected here.
    static func number(_ value: Any?) -> Double? {
        guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else { return nil }
        return number.doubleValue
    }

    /// Nil for values outside Int's range, such as 1e300, rather than trapping.
    static func whole(_ value: Any?) -> Int? {
        number(value).flatMap { Int(exactly: $0.rounded()) }
    }
}

/// Names one bay: its unit's Moonraker object and its lane.
nonisolated struct AceBayKey: Hashable, Sendable {
    /// The unit's object, such as "ace2k a" (`AceUnit.object`).
    let unit: String
    /// 1 to 4.
    let lane: Int
}

nonisolated struct AceUnit: Equatable, Sendable, Identifiable {
    /// The Moonraker object, such as "ace2k a".
    let object: String
    /// The unit's letter, such as "a"; nil for the single unnamed object "ace2k".
    let name: String?
    /// Whether the printer has proven the link to this unit.
    let isLinked: Bool
    /// Readings are nil until the link is proven and the environment is valid.
    let chamberC: Double?
    let humidity: Double?
    let dryer: AceDryer
    let bays: [AceBay]
    /// Set for a multiACE unit; nil for ace2k.
    var multiAce: MultiAceUnit? = nil

    var id: String { object }

    /// multiACE has no per-lane stop and no dryer fault clear, so those controls stay hidden.
    var canStopLane: Bool { multiAce == nil }
    var canClearDryerFault: Bool { multiAce == nil }

    /// multiACE clears a dryer fault itself when drying starts (seen on a U1,
    /// 2026-12-29), so Start is the way out of one there.
    var offersDryStart: Bool { dryer.state == .idle || (dryer.state == .fault && !canClearDryerFault) }

    var dryTempRange: ClosedRange<Int> {
        multiAce.map { 15...$0.maxDryTempC } ?? PrinterCommands.dryTempRange
    }
}

nonisolated struct AceDryer: Equatable, Sendable {
    let state: AceDryerState
    let targetC: Int?
    let remainingMinutes: Int?
    let durationMinutes: Int?
    let fault: String?
    /// Nil when the printer sent no mode, or one this app doesn't know.
    let mode: AceDryerMode?
    let humidityAllowed: Bool
    /// The last profile the dryer ran.
    let lastTempC: Int?
    let lastMinutes: Int?
}

nonisolated enum AceDryerState: Equatable, Sendable {
    case idle, starting, heating, drying, cooldown, fault
    case other(String)
}

nonisolated enum AceDryerMode: String, Equatable, Sendable {
    case manual, print, humidity
}

nonisolated struct AceBay: Equatable, Sendable, Identifiable {
    /// 1 to 4.
    let lane: Int
    let hasFilament: Bool
    let motion: AceBayMotion
    let isBlocked: Bool
    let error: String?
    let tagUID: String?
    let tagMaterial: String?
    let tagBrand: String?
    /// The first six hex digits of the tag's colour.
    let tagColorHex: String?
    /// Whether the lane's material is set; nil without the adapter.
    let materialSet: Bool?
    /// The 0-based toolhead this bay feeds; nil without the adapter.
    let toolhead: Int?
    /// The 0-based slot a multiACE command names; nil for ace2k.
    var slot: Int? = nil
    /// The tag's format, such as "anycubic"; multiACE only.
    var tagFormat: String? = nil
    /// The SKU, such as "SM30"; multiACE only.
    var sku: String? = nil

    var id: Int { lane }
}

nonisolated enum AceBayMotion: Equatable, Sendable {
    case idle, loading, feeding, following, unloading, rollingBack
    case other(String)
}
