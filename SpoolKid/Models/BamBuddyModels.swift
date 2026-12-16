//
//  BamBuddyModels.swift
//  SpoolKid
//
//  Purpose: What SpoolKid reads from a BamBuddy server (a self-hosted Bambu Lab
//  manager) and the one thing it writes: which Spoolman spool sits in which
//  AMS or external slot. Field names follow BamBuddy's REST API (checked
//  against BamBuddy 1.3.2, maziggy/bambuddy @ d469ee6).
//

//
// Copyright (c) 2026 Greg Stephens. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

import Foundation

/// Which printer integration the Printer tab and Mount use. Either/or (owner,
/// 2026-12-08): choosing BamBuddy hides the U1 setup, and back.
nonisolated enum PrinterKind: String, CaseIterable, Sendable {
    case snapmakerU1
    case bambuddy

    static func stored(in defaults: UserDefaults = .standard) -> PrinterKind {
        PrinterKind(rawValue: defaults.string(forKey: AppConfig.printerKindKey) ?? "") ?? .snapmakerU1
    }

    /// Product names, never translated.
    var displayName: String {
        switch self {
        case .snapmakerU1: "Snapmaker U1"
        case .bambuddy: "BamBuddy"
        }
    }
}

nonisolated struct BamBuddyPrinter: Decodable, Equatable, Identifiable, Sendable {
    let id: Int
    let name: String
    let model: String?
    let isActive: Bool

    init(id: Int, name: String, model: String? = nil, isActive: Bool = true) {
        self.id = id
        self.name = name
        self.model = model
        self.isActive = isActive
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, model
        case isActive = "is_active"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(Int.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        model = try c.decodeIfPresent(String.self, forKey: .model)
        isActive = try c.decodeIfPresent(Bool.self, forKey: .isActive) ?? true
    }
}

nonisolated struct BamBuddyTray: Decodable, Equatable, Sendable {
    let id: Int
    let trayType: String?
    let traySubBrands: String?
    /// "RRGGBBAA", as the printer reports it.
    let trayColor: String?
    /// 9 empty, 10 spool present but not loaded, 11 loaded.
    let state: Int?
    /// The firmware's "spool physically present" bit, when known.
    let exists: Bool?

    init(id: Int, trayType: String? = nil, traySubBrands: String? = nil, trayColor: String? = nil,
         state: Int? = nil, exists: Bool? = nil) {
        self.id = id
        self.trayType = trayType
        self.traySubBrands = traySubBrands
        self.trayColor = trayColor
        self.state = state
        self.exists = exists
    }

    private enum CodingKeys: String, CodingKey {
        case id, state, exists
        case trayType = "tray_type"
        case traySubBrands = "tray_sub_brands"
        case trayColor = "tray_color"
    }

    /// The material the slot is set to, or nil for an empty slot.
    var material: String? {
        let type = (trayType ?? "").trimmingCharacters(in: .whitespaces)
        return type.isEmpty ? nil : type
    }

    /// "PLA Basic" when the printer knows the product, else the bare type.
    var materialLabel: String? {
        let sub = (traySubBrands ?? "").trimmingCharacters(in: .whitespaces)
        return sub.isEmpty ? material : sub
    }

    /// The slot colour as "RRGGBB" (uppercase), or nil when unset.
    var colorHex: String? {
        let hex = (trayColor ?? "").trimmingCharacters(in: .whitespaces).uppercased()
        guard hex.count >= 6, hex.allSatisfy(\.isHexDigit) else { return nil }
        return String(hex.prefix(6))
    }
}

nonisolated struct BamBuddyAMSUnit: Decodable, Equatable, Sendable {
    let id: Int
    let isAmsHt: Bool
    let tray: [BamBuddyTray]

    init(id: Int, isAmsHt: Bool = false, tray: [BamBuddyTray]) {
        self.id = id
        self.isAmsHt = isAmsHt
        self.tray = tray
    }

    private enum CodingKeys: String, CodingKey {
        case id, tray
        case isAmsHt = "is_ams_ht"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(Int.self, forKey: .id)
        isAmsHt = try c.decodeIfPresent(Bool.self, forKey: .isAmsHt) ?? false
        tray = try c.decodeIfPresent([BamBuddyTray].self, forKey: .tray) ?? []
    }
}

nonisolated struct BamBuddyPrinterStatus: Decodable, Equatable, Sendable {
    let connected: Bool
    let state: String?
    let ams: [BamBuddyAMSUnit]
    /// The external spool holder(s): id 254, and 255 on dual-nozzle printers.
    let vtTray: [BamBuddyTray]

    init(connected: Bool, state: String? = nil, ams: [BamBuddyAMSUnit] = [], vtTray: [BamBuddyTray] = []) {
        self.connected = connected
        self.state = state
        self.ams = ams
        self.vtTray = vtTray
    }

    private enum CodingKeys: String, CodingKey {
        case connected, state, ams
        case vtTray = "vt_tray"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        connected = try c.decodeIfPresent(Bool.self, forKey: .connected) ?? false
        state = try c.decodeIfPresent(String.self, forKey: .state)
        ams = try c.decodeIfPresent([BamBuddyAMSUnit].self, forKey: .ams) ?? []
        vtTray = try c.decodeIfPresent([BamBuddyTray].self, forKey: .vtTray) ?? []
    }

    /// Every slot the printer reports, AMS units in id order, then external.
    func slots(printerId: Int) -> [BambuSlot] {
        let units = ams.sorted { $0.id < $1.id }.flatMap { unit in
            unit.tray.sorted { $0.id < $1.id }.map {
                BambuSlot(printerId: printerId, amsId: unit.id, trayId: $0.id)
            }
        }
        let external = vtTray.compactMap { tray -> BambuSlot? in
            guard let index = BambuSlot.externalIndex(vtTrayId: tray.id) else { return nil }
            return BambuSlot(printerId: printerId, amsId: BambuSlot.externalAmsId, trayId: index)
        }.sorted { $0.trayId < $1.trayId }
        return units + external
    }

    /// The tray behind a slot, or nil when the printer does not report it.
    func tray(at slot: BambuSlot) -> BamBuddyTray? {
        if slot.isExternal {
            return vtTray.first { BambuSlot.externalIndex(vtTrayId: $0.id) == slot.trayId }
        }
        return ams.first { $0.id == slot.amsId }?.tray.first { $0.id == slot.trayId }
    }

    /// Whether the printer reports more than one external holder, which is
    /// when "External" needs a number.
    var hasSeveralExternalHolders: Bool { vtTray.count > 1 }
}

/// One filament position on a Bambu printer, as BamBuddy addresses it.
nonisolated struct BambuSlot: Codable, Hashable, Sendable {
    static let externalAmsId = 255
    /// `vt_tray` ids 254 and 255 are external slots 0 and 1.
    private static let firstExternalVtTrayId = 254
    private static let ams3hId = 32

    let printerId: Int
    let amsId: Int
    let trayId: Int

    var isExternal: Bool { amsId == Self.externalAmsId }

    static func externalIndex(vtTrayId: Int) -> Int? {
        let index = vtTrayId - firstExternalVtTrayId
        return (0...1).contains(index) ? index : nil
    }

    /// "AMS 1 · Slot 2", "AMS HT 1", "AMS 3H · Slot 5", "External",
    /// "External 2". AMS is a product name; only the words around it are
    /// translated.
    func displayName(numberExternal: Bool = false) -> String {
        switch amsId {
        case 0...7:
            return String(localized: "AMS \(amsId + 1) · Slot \(trayId + 1)", comment: "Name of a Bambu AMS filament slot. First %lld is the AMS unit number, second the slot number in it.")
        case 128...191:
            return String(localized: "AMS HT \(amsId - 127)", comment: "Name of a Bambu AMS HT unit's single filament slot. %lld is the unit number.")
        case Self.ams3hId:
            return String(localized: "AMS 3H · Slot \(trayId + 1)", comment: "Name of a filament slot in a Bambu AMS 3H. %lld is the slot number.")
        case Self.externalAmsId:
            if numberExternal || trayId > 0 {
                return String(localized: "External \(trayId + 1)", comment: "Name of one of a Bambu printer's external spool holders when it has more than one. %lld is the holder number.")
            }
            return String(localized: "External", comment: "Name of a Bambu printer's external spool holder.")
        default:
            return String(localized: "Slot \(amsId)-\(trayId + 1)", comment: "Fallback name of a Bambu filament slot of an unknown unit type. First %lld is the unit id, second the slot number.")
        }
    }
}

/// A dotted version ("1.3.2", "0.2.4b3") compared numerically, part by part.
/// Anything after the leading digits of a part (a "b3") is ignored, so a beta
/// counts as its release — good enough for a minimum-version gate.
nonisolated enum BamBuddyVersion {
    static let minimum = "1.3.0"

    static func isAtLeast(_ version: String, _ minimum: String = minimum) -> Bool {
        let a = parts(version), b = parts(minimum)
        guard !a.isEmpty else { return false }
        for i in 0..<max(a.count, b.count) {
            let x = i < a.count ? a[i] : 0, y = i < b.count ? b[i] : 0
            if x != y { return x > y }
        }
        return true
    }

    private static func parts(_ text: String) -> [Int] {
        let trimmed = text.trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "vV"))
        return trimmed.split(separator: ".").compactMap { Int($0.prefix(while: \.isNumber)) }
    }
}
