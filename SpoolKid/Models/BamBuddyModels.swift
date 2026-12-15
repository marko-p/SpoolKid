//
//  BamBuddyModels.swift
//  SpoolKid
//
//  Purpose: What a BamBuddy server answers for a Bambu printer: the printer
//  list, the printer's status with its AMS units and external spool holder,
//  the Spoolman spool and the slot assignments. Decoding is lenient where the
//  server's data is partial: a unit or tray that does not decode is dropped,
//  never the whole status.
//

//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

import Foundation

nonisolated struct BamBuddyPrinterSummary: Decodable, Equatable, Identifiable, Sendable {
    let id: Int
    let name: String
    let serialNumber: String
    let model: String?
    let isActive: Bool
}

nonisolated struct BamBuddySpoolmanStatus: Decodable, Equatable, Sendable {
    let enabled: Bool
    let connected: Bool
}

nonisolated struct BamBuddyTray: Equatable, Sendable {
    let id: Int
    /// Nil for an empty tray (BamBuddy sends `null` or `""`).
    let material: String?
    let colorHex: String?
    let subBrand: String?
    let isLoaded: Bool
    /// Percent of filament left; nil when the printer reports none (it sends -1 for unknown).
    let remainPercent: Int?
}

/// An AMS unit's dryer, as the printer reports it.
nonisolated struct BambuDryer: Equatable, Sendable {
    let isDrying: Bool
    /// Degrees Celsius; nil when the printer reports none.
    let targetC: Int?
    /// Minutes left while drying; nil when the printer reports none or zero.
    let minutesLeft: Int?
}

nonisolated struct BamBuddyAmsUnit: Equatable, Sendable {
    let id: Int
    let isHT: Bool
    /// Percent, from the printer's humidity_raw.
    let humidity: Int?
    let temperature: Double?
    /// Plain AMS is 1, AMS HT is 4; nil when the unit does not say.
    let amsType: Int?
    /// Nil only when the unit sends no `dry_status`.
    let dryer: BambuDryer?
    let trays: [BamBuddyTray]

    /// Every unit type but plain AMS dries; a unit of unknown type does not.
    var canDry: Bool { amsType != nil && amsType != 1 }
}

nonisolated struct BamBuddyStatus: Equatable, Sendable {
    let connected: Bool
    let state: String?
    let progress: Double?
    /// Minutes, as the printer reports `remaining_time`; BamBuddy passes it through unchanged.
    let remainingMinutes: Int?
    let layer: Int?
    let totalLayers: Int?
    let jobName: String?
    let nozzle: Double?
    let nozzleTarget: Double?
    let bed: Double?
    let bedTarget: Double?
    let chamber: Double?
    let firmwareVersion: String?
    let units: [BamBuddyAmsUnit]
    /// The external spool holder: the first `vt_tray` entry.
    let external: BamBuddyTray?
    /// The printer's `tray_now`: the tray loaded now, 255 when none.
    let trayNow: Int?
    let supportsDrying: Bool
    let supportsDryingWhilePrinting: Bool
}

nonisolated struct BamBuddySpool: Decodable, Equatable, Sendable {
    let id: Int
    let material: String?
    let rgba: String?
    let createdAt: Date?
}

nonisolated struct BamBuddySlotAssignment: Decodable, Equatable, Sendable {
    let printerId: Int
    let amsId: Int
    let trayId: Int
    let spoolmanSpoolId: Int
}

/// One slot on a Bambu printer: an AMS tray, or the external spool holder.
nonisolated struct BambuSlot: Codable, Hashable, Sendable {
    /// The `ams` value of the external spool holder.
    static let externalAMS = 255
    static let external = BambuSlot(ams: externalAMS, tray: 0)
    /// The printer's tray number for the external spool holder.
    static let externalTrayID = 254

    /// The printer's tray number, as `tray_now` and the load command use it:
    /// `unit × 4 + slot` for a regular AMS, the unit's own id for an AMS HT,
    /// 254 for the external holder.
    func trayID(in units: [BamBuddyAmsUnit]) -> Int {
        if isExternal { return Self.externalTrayID }
        if units.first(where: { $0.id == ams })?.isHT == true { return ams }
        return ams * 4 + tray
    }

    /// The slot the printer reports loaded in `tray_now`. Nil for no tray (255)
    /// and for a tray of a unit that is not in `units`.
    static func loaded(trayNow: Int?, units: [BamBuddyAmsUnit]) -> BambuSlot? {
        guard let trayNow else { return nil }
        if trayNow == externalTrayID { return .external }
        let slot: BambuSlot
        switch trayNow {
        case 128...135: slot = BambuSlot(ams: trayNow, tray: 0)
        case 0...15: slot = BambuSlot(ams: trayNow / 4, tray: trayNow % 4)
        default: return nil
        }
        return units.contains { $0.id == slot.ams } ? slot : nil
    }

    let ams: Int
    let tray: Int

    var isExternal: Bool { ams == Self.externalAMS }

    /// "AMS 1 · Slot 3" for a regular unit, "AMS HT 1" for an HT unit (one
    /// tray, so no slot), "External" for the holder. Numbers count units of
    /// the same kind in the order the printer lists them.
    func name(in units: [BamBuddyAmsUnit]) -> String {
        if isExternal {
            return String(localized: "External (Bambu slot)", defaultValue: "External",
                          comment: "Bambu printer slot: the external spool holder, which has no AMS unit.")
        }
        let htUnits = units.filter(\.isHT)
        if let index = htUnits.firstIndex(where: { $0.id == ams }) {
            let number = index + 1
            return String(localized: "AMS HT \(number)",
                          comment: "Bambu printer slot name for an AMS HT unit. %lld is its 1-based number among HT units.")
        }
        let regularUnits = units.filter { !$0.isHT }
        let unitNumber = (regularUnits.firstIndex(where: { $0.id == ams }) ?? ams) + 1
        let slotNumber = tray + 1
        return String(localized: "AMS \(unitNumber) · Slot \(slotNumber)",
                      comment: "Bambu printer slot name. The first %lld is the AMS unit's 1-based number, the second is the tray's 1-based slot number.")
    }
}

nonisolated extension BamBuddyStatus {
    func tray(at slot: BambuSlot) -> BamBuddyTray? {
        if slot.isExternal { return external }
        return units.first { $0.id == slot.ams }?.trays.first { $0.id == slot.tray }
    }

    /// True while the printer is printing, preparing, slicing or paused.
    var isPrinting: Bool {
        guard let state else { return false }
        return ["RUNNING", "PAUSE", "PREPARE", "SLICING"].contains(state)
    }

    /// True only when the printer itself says no tray is loaded (`tray_now` 255); a missing or unreadable `tray_now` is not proof.
    var isNothingLoaded: Bool { trayNow == 255 }

    /// The slot holding the filament the printer has loaded now.
    var loadedSlot: BambuSlot? {
        BambuSlot.loaded(trayNow: trayNow, units: units)
    }

    /// Every AMS and HT slot that holds filament, in printer order. The external holder is never included.
    func rereadSlots() -> [BambuSlot] {
        units.flatMap { unit in
            unit.trays.filter(\.isLoaded).map { BambuSlot(ams: unit.id, tray: $0.id) }
        }
    }
}

// MARK: - Decoding

extension BamBuddyTray: Decodable {
    private enum CodingKeys: String, CodingKey {
        case id, trayType, trayColor, traySubBrands, exists, remain
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(Int.self, forKey: .id)
        material = c.lenient(String.self, .trayType).flatMap { $0.nonEmpty }
        colorHex = c.lenient(String.self, .trayColor).flatMap { $0.nonEmpty }
        subBrand = c.lenient(String.self, .traySubBrands).flatMap { $0.nonEmpty }
        isLoaded = c.lenient(Bool.self, .exists) == true || material != nil
        remainPercent = c.lenient(Int.self, .remain).flatMap { $0 >= 0 ? $0 : nil }
    }
}

extension BamBuddyAmsUnit: Decodable {
    private enum CodingKeys: String, CodingKey {
        case id, isAmsHt, humidity, temp, tray, amsType, dryStatus, dryTime, dryTargetTemp
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(Int.self, forKey: .id)
        isHT = c.lenient(Bool.self, .isAmsHt) ?? false
        humidity = c.lenient(Int.self, .humidity)
        temperature = c.lenient(Double.self, .temp)
        amsType = c.lenient(Int.self, .amsType)
        if let dryStatus = c.lenient(Int.self, .dryStatus) {
            dryer = BambuDryer(
                isDrying: dryStatus != 0,
                targetC: c.lenient(Int.self, .dryTargetTemp),
                minutesLeft: c.lenient(Int.self, .dryTime).flatMap { $0 > 0 ? $0 : nil }
            )
        } else {
            dryer = nil
        }
        trays = c.lossyArray(BamBuddyTray.self, forKey: .tray)
    }
}

extension BamBuddyStatus: Decodable {
    private enum CodingKeys: String, CodingKey {
        case connected, state, progress, remainingTime, layerNum, totalLayers, subtaskName
        case temperatures, firmwareVersion, ams, vtTray
        case trayNow, supportsDrying, supportsDryingWhilePrinting
    }

    nonisolated private struct Temperatures: Decodable {
        let nozzle: Double?
        let nozzleTarget: Double?
        let bed: Double?
        let bedTarget: Double?
        let chamber: Double?
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let temperatures = c.lenient(Temperatures.self, .temperatures)
        connected = c.lenient(Bool.self, .connected) ?? false
        state = c.lenient(String.self, .state)
        progress = c.lenient(Double.self, .progress)
        remainingMinutes = c.lenient(Int.self, .remainingTime)
        layer = c.lenient(Int.self, .layerNum)
        totalLayers = c.lenient(Int.self, .totalLayers)
        jobName = c.lenient(String.self, .subtaskName)
        nozzle = temperatures?.nozzle
        nozzleTarget = temperatures?.nozzleTarget
        bed = temperatures?.bed
        bedTarget = temperatures?.bedTarget
        chamber = temperatures?.chamber
        firmwareVersion = c.lenient(String.self, .firmwareVersion)
        units = c.lossyArray(BamBuddyAmsUnit.self, forKey: .ams)
        external = c.lossyArray(BamBuddyTray.self, forKey: .vtTray).first
        trayNow = c.lenient(Int.self, .trayNow)
        supportsDrying = c.lenient(Bool.self, .supportsDrying) ?? false
        supportsDryingWhilePrinting = c.lenient(Bool.self, .supportsDryingWhilePrinting) ?? false
    }
}

private extension String {
    /// Nil for the empty string, which BamBuddy sends for an empty tray.
    nonisolated var nonEmpty: String? { isEmpty ? nil : self }
}

private extension KeyedDecodingContainer {
    /// The value when present and decodable; nil when absent, null or the wrong type.
    nonisolated func lenient<T: Decodable>(_ type: T.Type, _ key: Key) -> T? {
        try? decodeIfPresent(T.self, forKey: key)
    }

    /// An array whose undecodable elements are dropped instead of failing the whole array.
    nonisolated func lossyArray<T: Decodable>(_ type: T.Type, forKey key: Key) -> [T] {
        let wrapped = lenient([LossyElement<T>].self, key) ?? []
        return wrapped.compactMap(\.value)
    }
}

nonisolated private struct LossyElement<Wrapped: Decodable>: Decodable {
    let value: Wrapped?

    init(from decoder: Decoder) throws {
        value = try? Wrapped(from: decoder)
    }
}
