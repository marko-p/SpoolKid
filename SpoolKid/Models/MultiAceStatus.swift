//
//  MultiAceStatus.swift
//  SpoolKid
//
//  Purpose: The multiACE state a Snapmaker U1 reports as its `ace` Moonraker
//  object: the Anycubic ACE units it drives, their slots and tags, which head
//  each slot feeds, and the spool binding. Parsed into the same `AceStatus`
//  model the ace2k path fills. Field shapes were read from a live U1 on
//  2026-12-16 (api_version 1). Everything on the wire is 0-based.
//

//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

import Foundation

/// The multiACE `ace` object, the state beside the units.
nonisolated struct MultiAceState: Equatable, Sendable {
    /// "multi", "head" or "normal", as the firmware reports it; "" when absent.
    let mode: String
    /// The bay that feeds each 0-based head. Heads with no source (unloaded) are absent.
    let headSource: [Int: AceBayKey]
    /// The 0-based heads a load is running for.
    let headLoading: Set<Int>
    /// The 0-based heads wired as manual or feeder heads: no bay feeds them, so a spool binds by head.
    let headManual: Set<Int>
    let headFeeder: Set<Int>
    let swapInProgress: Bool
    let unloadAllActive: Bool
    let spoolMode: String?
    let spoolmanURL: String?
    /// Keyed by multiACE's own spool id.
    let spools: [String: MultiAceSpool]
    /// `"<ace>_<slot>"` (0-based) to the multiACE spool id bound there.
    let binding: [String: String]
    /// The API version when it isn't 1 (0 when the field is absent). No units are shown for it.
    let unsupportedVersion: Int?

    /// Whether an ACE feeds this head. A manual or feeder head, or any head in
    /// normal mode (stock feeders), is not fed by one.
    func feeds(_ toolhead: Int) -> Bool {
        if headSource[toolhead] != nil { return true }
        return mode != "normal" && !headManual.contains(toolhead) && !headFeeder.contains(toolhead)
    }
}

/// A spool multiACE knows about. `id` is multiACE's own id.
nonisolated struct MultiAceSpool: Equatable, Sendable {
    let id: String
    /// The Spoolman id the spool is linked to, parsed from multiACE's string; nil when absent.
    let spoolmanID: Int?
    /// Six hex digits, as multiACE stores them; nil when absent.
    var colorHex: String? = nil
}

/// The multiACE-only parts of one unit.
nonisolated struct MultiAceUnit: Equatable, Sendable {
    /// The unit's 0-based place; the `ACE=` value in commands.
    let index: Int
    /// Nil unless the unit has humidity sensing.
    let autoDry: AceAutoDry?
    let maxDryTempC: Int
}

/// A unit's auto-dry settings: dry at `tempC` while humidity is between the thresholds.
nonisolated struct AceAutoDry: Equatable, Sendable {
    let enabled: Bool
    let running: Bool
    let rhStart: Double
    let rhEnd: Double
    let tempC: Int
}

nonisolated enum MultiAceStatus {
    /// multiACE's dryer limit. The object does not report `max_dryer_temperature`.
    static let maxDryTempC = 70

    /// Parses the `ace` object. Units are the places that are present and connected.
    static func parse(_ ace: [String: Any]) -> AceStatus {
        // A missing api_version is treated as unsupported (0), never as version 1.
        let version = AceStatus.whole(ace["api_version"]) ?? 0
        let supported = version == 1
        let state = MultiAceState(
            mode: ace["mode"] as? String ?? "",
            headSource: parseHeadSource(ace["head_source"] as? [String: Any] ?? [:]),
            headLoading: parseHeadLoading(ace["head_loading"] as? [String: Any] ?? [:]),
            headManual: parseHeadLoading(ace["head_manual"] as? [String: Any] ?? [:]),
            headFeeder: parseHeadLoading(ace["head_feeder"] as? [String: Any] ?? [:]),
            swapInProgress: ace["swap_in_progress"] as? Bool == true,
            unloadAllActive: ace["unload_all_active"] as? Bool == true,
            spoolMode: ace["spool_mode"] as? String,
            spoolmanURL: ace["spoolman_url"] as? String,
            spools: parseSpools(ace["spools"] as? [String: Any] ?? [:]),
            // Keep only the string values, so one odd entry does not drop the rest.
            binding: (ace["spool_binding"] as? [String: Any] ?? [:]).compactMapValues { $0 as? String },
            unsupportedVersion: supported ? nil : version
        )
        // An unknown version may change any field's meaning, so show nothing rather than guess.
        let units = supported ? (ace["aces"] as? [[String: Any]] ?? []).compactMap { unit($0, state: state) } : []
        return AceStatus(units: units, multiAce: state)
    }

    private static func unit(_ fields: [String: Any], state: MultiAceState) -> AceUnit? {
        guard fields["unit_present"] as? Bool == true, fields["connected"] as? Bool == true,
              let index = AceStatus.whole(fields["idx"]) else { return nil }
        let object = "ace#\(index)"
        let hasHumidity = (fields["caps"] as? [String: Any])?["has_humidity"] as? Bool == true
        let slots = fields["slots"] as? [[String: Any]] ?? []
        return AceUnit(
            object: object,
            name: nonEmpty(fields["unit_name"] as? String),
            isLinked: true,
            chamberC: AceStatus.number(fields["temp"]),
            humidity: hasHumidity ? AceStatus.number(fields["humidity"]) : nil,
            dryer: dryer(fields["dryer_status"] as? [String: Any] ?? [:]),
            bays: slots.enumerated().map { position, slot in
                bay(slot, index: AceStatus.whole(slot["index"]) ?? position, unit: object, state: state)
            },
            multiAce: MultiAceUnit(
                index: index,
                autoDry: autoDry(fields, hasHumidity: hasHumidity),
                maxDryTempC: maxDryTempC
            )
        )
    }

    private static func dryer(_ fields: [String: Any]) -> AceDryer {
        AceDryer(
            state: AceStatus.dryerState(fields["state"] as? String ?? ""),
            // An idle dryer reports 0 where ace2k reports null, so 0 means no target.
            targetC: AceStatus.whole(fields["target_temp"]).flatMap { $0 == 0 ? nil : $0 },
            // remain_time is in seconds; the sheet shows whole minutes.
            remainingMinutes: AceStatus.whole(fields["remain_time"]).map { $0 / 60 },
            durationMinutes: AceStatus.whole(fields["duration"]),
            fault: nonEmpty(fields["fault"] as? String),
            mode: nil,
            humidityAllowed: false,
            lastTempC: nil,
            lastMinutes: nil
        )
    }

    private static func autoDry(_ fields: [String: Any], hasHumidity: Bool) -> AceAutoDry? {
        guard hasHumidity, let auto = fields["auto_dry"] as? [String: Any],
              let rhStart = AceStatus.number(auto["rh_start"]),
              let rhEnd = AceStatus.number(auto["rh_end"]),
              let tempC = AceStatus.whole(auto["temp"]) else { return nil }
        return AceAutoDry(
            enabled: auto["enabled"] as? Bool == true,
            running: fields["auto_dry_running"] as? Bool == true,
            rhStart: rhStart,
            rhEnd: rhEnd,
            tempC: tempC
        )
    }

    /// `hasFilament` is `status != "empty"`. Tag fields need a read tag (`rfid > 0`).
    private static func bay(_ fields: [String: Any], index: Int, unit: String, state: MultiAceState) -> AceBay {
        let status = fields["status"] as? String
        let hasTag = (AceStatus.whole(fields["rfid"]) ?? 0) > 0
        let material = nonEmpty(fields["material"] as? String)
        return AceBay(
            lane: index + 1,
            // A slot with no status reports no filament.
            hasFilament: status.map { $0 != "empty" } ?? false,
            motion: status == nil || status == "ready" || status == "empty" ? .idle : .other(status ?? ""),
            isBlocked: false,
            error: nil,
            tagUID: hasTag ? (fields["uid"] as? String).map(SpoolMappingService.normalizeUID).flatMap { $0.isEmpty ? nil : $0 } : nil,
            tagMaterial: hasTag ? material : nil,
            tagBrand: hasTag ? nonEmpty(fields["brand"] as? String) : nil,
            tagColorHex: material == nil ? nil : hexColor(fields["color"]),
            materialSet: nil,
            toolhead: toolhead(unit: unit, slot: index, state: state),
            slot: index,
            tagFormat: hasTag ? nonEmpty(fields["tag_format"] as? String) : nil,
            sku: nonEmpty(fields["sku"] as? String)
        )
    }

    /// The head a bay feeds. A `head_source` entry names it in multi and head modes. With no
    /// entry for head `slot`, multi mode feeds slot N to head N. Normal mode feeds no head.
    private static func toolhead(unit: String, slot: Int, state: MultiAceState) -> Int? {
        switch state.mode {
        case "multi", "head":
            let key = AceBayKey(unit: unit, lane: slot + 1)
            if let head = state.headSource.filter({ $0.value == key }).keys.min() { return head }
            return state.mode == "multi" && state.headSource[slot] == nil ? slot : nil
        default:
            return nil
        }
    }

    private static func parseHeadSource(_ fields: [String: Any]) -> [Int: AceBayKey] {
        var sources: [Int: AceBayKey] = [:]
        for (key, value) in fields {
            // A null entry means the head is unloaded, so it has no source.
            guard let head = Int(key), let entry = value as? [String: Any],
                  let index = AceStatus.whole(entry["ace_index"]),
                  let slot = AceStatus.whole(entry["slot"]) else { continue }
            sources[head] = AceBayKey(unit: "ace#\(index)", lane: slot + 1)
        }
        return sources
    }

    /// The heads whose flag is true (`head_loading`, `head_manual`, `head_feeder` share this shape).
    private static func parseHeadLoading(_ fields: [String: Any]) -> Set<Int> {
        var heads: Set<Int> = []
        for (key, value) in fields where value as? Bool == true {
            if let head = Int(key) { heads.insert(head) }
        }
        return heads
    }

    private static func parseSpools(_ fields: [String: Any]) -> [String: MultiAceSpool] {
        var spools: [String: MultiAceSpool] = [:]
        for (id, value) in fields {
            let entry = value as? [String: Any] ?? [:]
            let spoolmanID = (entry["spoolman_id"] as? String)
                .flatMap { Int($0.trimmingCharacters(in: .whitespacesAndNewlines)) }
            spools[id] = MultiAceSpool(id: id, spoolmanID: spoolmanID, colorHex: nonEmpty(entry["color"] as? String))
        }
        return spools
    }

    /// Three 0-255 channels as six uppercase hex digits, such as "282D2C"; nil otherwise.
    private static func hexColor(_ value: Any?) -> String? {
        guard let channels = (value as? [Any])?.compactMap({ AceStatus.whole($0) }), channels.count == 3,
              channels.allSatisfy({ (0...255).contains($0) }) else { return nil }
        return channels.map { channel in
            let digits = String(channel, radix: 16, uppercase: true)
            return digits.count == 1 ? "0" + digits : digits
        }.joined()
    }

    private static func nonEmpty(_ value: String?) -> String? {
        value.flatMap { $0.isEmpty ? nil : $0 }
    }
}
