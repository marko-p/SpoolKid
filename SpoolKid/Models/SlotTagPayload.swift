//
//  SlotTagPayload.swift
//  SpoolKid
//
//  Purpose: What a Bambu slot tag carries: the printer's serial number, the
//  slot on that printer and the slot's name at the time of writing.
//
//  Like the location tag, this is deliberately NOT a `TagFormat` case: the
//  filament formats and their round-trip tests are a hard invariant. A tag
//  holds a slot record or filament data, never both, because an NDEF write
//  replaces the whole message.
//
//  The serial and slot are the identity. The name is a cached label that may
//  be stale once the printer's numbering changes.
//

//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

import Foundation

nonisolated struct SlotTagPayload: Equatable, Sendable {
    static let mimeType = "application/vnd.spoolkid.slot"
    static let protocolName = "spoolkid-slot"
    static let version = 1

    let serial: String
    let slot: BambuSlot
    let name: String

    /// Why a slot tag cannot also be a spool's tag; mirrors the location tag's refusal.
    var linkRefusal: String {
        String(localized: "That tag labels \(name). A slot tag can't also be a spool tag.", comment: "Error when linking a scanned tag that labels a Bambu printer slot. %@ is the slot's name, for example AMS 1 · Slot 2.")
    }

    /// Written as a well-known Text record BEFORE the MIME record, so a
    /// generic NFC reader shows something a person can act on.
    var textRecordString: String { "SpoolKid slot: \(name)" }

    func encoded() -> Data? {
        let object: [String: Any] = [
            "protocol": Self.protocolName,
            "version": Self.version,
            "serial": serial,
            "ams": slot.ams,
            "tray": slot.tray,
            "name": name
        ]
        return try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
    }

    /// Strict, like `LocationTagPayload.decode`: a foreign MIME type, an
    /// unknown `version`, another protocol, an empty serial or a tray outside
    /// 0…3 is refused outright, so an unrecognised tag is never read as a slot.
    static func decode(payload: Data, mimeType: String?) -> SlotTagPayload? {
        guard mimeType == Self.mimeType else { return nil }
        guard let object = try? JSONSerialization.jsonObject(with: payload) as? [String: Any] else { return nil }
        guard object["protocol"] as? String == Self.protocolName else { return nil }
        guard let version = object["version"] as? Int, version == Self.version else { return nil }
        guard let serial = object["serial"] as? String, !serial.isEmpty else { return nil }
        guard let ams = object["ams"] as? Int else { return nil }
        guard let tray = object["tray"] as? Int, (0...3).contains(tray) else { return nil }
        guard let name = object["name"] as? String else { return nil }

        return SlotTagPayload(serial: serial, slot: BambuSlot(ams: ams, tray: tray), name: name)
    }
}
