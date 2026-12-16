//
//  LocationTagPayload.swift
//  SpoolKid
//
//  Purpose: What a SpoolKid location tag carries — a stable uuid plus the
//  location's name at the time of writing.
//
//  Deliberately NOT a `TagFormat` case and never a `FilamentTagData`: the four
//  filament formats and their round-trip tests are a hard invariant, and the
//  cheapest way to protect them is to stay outside their blast radius. A tag
//  holds either a location record or filament data, never both — an NDEF write
//  replaces the whole message.
//
//  The uuid, not the name, is the identity: a location renamed after its tag
//  was written still resolves, and the on-tag name is a cached label.
//
//  A printer slot tag (issue #1) is the same record plus a `slot` object
//  naming a Bambu printer slot in BamBuddy. It stays version 1 on purpose: an
//  older SpoolKid ignores the extra key and still refuses the tag as a spool
//  tag, reading it as a location named after the slot. Every recognising path
//  checks `slot` first, so a slot tag never sets a Spoolman location.
//

//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

import Foundation

nonisolated struct LocationTagPayload: Equatable, Sendable {
    static let mimeType = "application/vnd.spoolkid.location"
    static let protocolName = "spoolkid-location"
    static let version = 1

    let uuid: UUID
    let name: String
    /// Set on a printer slot tag: the BamBuddy slot a spool is mounted into.
    let slot: BambuSlot?

    init(uuid: UUID, name: String, slot: BambuSlot? = nil) {
        self.uuid = uuid
        self.name = name
        self.slot = slot
    }

    /// A slot tag. Its uuid is derived from the slot, so every tag written
    /// for one slot carries the same identity.
    static func printerSlot(_ slot: BambuSlot, name: String) -> LocationTagPayload {
        let uuid = UUID(uuidString: String(
            format: "534B4242-%04llX-4%03llX-8%03llX-%012llX",
            slot.printerId & 0xFFFF, slot.amsId & 0xFFF, slot.trayId & 0xFFF, slot.printerId & 0xFFFF_FFFF_FFFF
        )) ?? UUID()
        return LocationTagPayload(uuid: uuid, name: name, slot: slot)
    }

    /// Written as a well-known Text record BEFORE the MIME record, so a
    /// generic NFC reader shows something a person can act on.
    var textRecordString: String {
        slot == nil ? "SpoolKid location: \(name)" : "SpoolKid printer slot: \(name)"
    }

    func encoded() -> Data? {
        var object: [String: Any] = [
            "protocol": Self.protocolName,
            "version": Self.version,
            "id": uuid.uuidString,
            "name": name
        ]
        if let slot {
            object["slot"] = ["printer_id": slot.printerId, "ams_id": slot.amsId, "tray_id": slot.trayId]
        }
        return try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
    }

    /// Strict on purpose. A foreign MIME type, an unknown `version`, a
    /// protocol that is not ours, a malformed id or a blank name are all
    /// refused outright rather than best-effort parsed — a refused payload
    /// falls through to the existing scan paths, so an unrecognised tag is
    /// never silently treated as a location.
    static func decode(payload: Data, mimeType: String?) -> LocationTagPayload? {
        guard mimeType == Self.mimeType else { return nil }
        guard let object = try? JSONSerialization.jsonObject(with: payload) as? [String: Any] else { return nil }
        guard object["protocol"] as? String == Self.protocolName else { return nil }
        guard let version = object["version"] as? Int, version == Self.version else { return nil }
        guard let idString = object["id"] as? String, let uuid = UUID(uuidString: idString) else { return nil }

        let name = LocationName.trimmed(object["name"] as? String ?? "")
        guard !name.isEmpty else { return nil }

        var slot: BambuSlot?
        if let value = object["slot"] {
            // Present but unreadable is refused, like every other bad field.
            guard let fields = value as? [String: Any],
                  let printerId = fields["printer_id"] as? Int, printerId > 0,
                  let amsId = fields["ams_id"] as? Int, amsId >= 0,
                  let trayId = fields["tray_id"] as? Int, trayId >= 0 else { return nil }
            slot = BambuSlot(printerId: printerId, amsId: amsId, trayId: trayId)
        }

        return LocationTagPayload(uuid: uuid, name: name, slot: slot)
    }
}
