//
//  TagInspectionFormatter.swift
//  SpoolKid
//
//  Purpose: Turn the raw facts of a `TagInspection` into what the Inspect Tag
//  screen and its share text show. Pure and testable without a tag.
//
//  Rule for every name here: a chip or maker is named only where the mapping is
//  verified. Anything else shows the raw code, because a guess in this screen
//  would be read as a reading.
//

//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

import Foundation
import CoreNFC

/// One labelled line of the screen.
nonisolated struct InspectorRow: Equatable, Sendable {
    let label: String
    let value: String
}

/// One NDEF record, ready to render.
nonisolated struct InspectorRecord: Equatable, Sendable {
    /// "Record 1 · application/json"
    let title: String
    /// Kind, Language (text records), ID (when present), Size.
    let rows: [InspectorRow]
    /// The payload as stored. Nil for a binary or empty payload; never
    /// reformatted, trimmed or pretty-printed.
    let text: String?
    /// `hexDump` of the payload.
    let hex: String
    /// `bareHex` of the payload: what Copy Hex puts on the clipboard.
    let bareHex: String
}

nonisolated enum TagInspectionFormatter {

    // MARK: - Chip

    /// "UID" is a technical term and is never translated; the screen finds
    /// this row by it.
    static let uidLabel = "UID"

    static func chipRows(_ i: TagInspection, locale: Locale = .current) -> [InspectorRow] {
        var rows = [InspectorRow(label: String(localized: LocalizedStringResource("Chip", locale: locale, comment: "Inspect Tag screen: label of the row naming the tag chip, such as NTAG215.")), value: chipName(i, locale: locale))]
        if let code = manufacturerCode(i) {
            rows.append(InspectorRow(label: String(localized: LocalizedStringResource("Made by", locale: locale, comment: "Inspect Tag screen: label of the row naming the chip maker.")), value: manufacturerName(code: code, locale: locale)))
        }
        let facts = familyFacts(i.family, locale: locale)
        rows.append(InspectorRow(label: String(localized: LocalizedStringResource("Technology", locale: locale, comment: "Inspect Tag screen: label of the row naming the radio technology, such as NFC-A.")), value: facts.technology))
        if let forumType = facts.forumType {
            rows.append(InspectorRow(label: String(localized: LocalizedStringResource("NFC Forum type", locale: locale, comment: "Inspect Tag screen: label of the row giving the NFC Forum tag type, such as Type 2. NFC Forum stays as is.")), value: forumType))
        }
        if !i.uid.isEmpty {
            rows.append(InspectorRow(label: uidLabel, value: hexString(i.uid, separator: "")))
        }
        if let size = memorySize(i, locale: locale) {
            rows.append(InspectorRow(label: String(localized: LocalizedStringResource("Memory size", locale: locale, comment: "Inspect Tag screen: label of the row giving the chip memory size.")), value: size))
        }
        return rows
    }

    /// The code table is deliberately short: only verified codes are named, and
    /// any other shows as the code itself.
    static func manufacturerName(code: Int, locale: Locale = .current) -> String {
        switch code {
        case 0x02: "STMicroelectronics"
        case 0x04: "NXP Semiconductors"
        case 0x05: "Infineon Technologies"
        case 0x07: "Texas Instruments"
        case 0x16: "EM Microelectronic-Marin"
        default:
            // The hex is data; the word around it is not.
            String(localized: LocalizedStringResource("Code 0x\(String(format: "%02lX", code))", locale: locale, comment: "Inspect Tag screen: the chip maker is shown as its numeric code when the code is not in the short table of known makers. %@ is the code in hexadecimal, such as 0F."))
        }
    }

    private struct FamilyFacts {
        let technology: String
        let forumType: String?
        let fallbackChip: String
    }

    private static func familyFacts(_ family: TagInspection.Family, locale: Locale) -> FamilyFacts {
        switch family {
        case .mifareUltralight:
            FamilyFacts(technology: "NFC-A (ISO 14443-3A)", forumType: "Type 2", fallbackChip: String(localized: LocalizedStringResource("MIFARE Ultralight family", locale: locale, comment: "Inspect Tag screen: chip name when only the chip family is known. MIFARE Ultralight is a product name.")))
        case .mifareDESFire:
            FamilyFacts(technology: "NFC-A (ISO 14443-4)", forumType: "Type 4", fallbackChip: "MIFARE DESFire")
        case .mifarePlus:
            FamilyFacts(technology: "NFC-A (ISO 14443-4)", forumType: nil, fallbackChip: "MIFARE Plus")
        case .mifareOther:
            FamilyFacts(technology: "NFC-A (ISO 14443-3A)", forumType: nil, fallbackChip: String(localized: LocalizedStringResource("ISO 14443-A tag", locale: locale, comment: "Inspect Tag screen: chip name when only the standard is known. ISO 14443-A stays as is.")))
        case .iso15693:
            FamilyFacts(technology: "NFC-V (ISO 15693)", forumType: "Type 5", fallbackChip: String(localized: LocalizedStringResource("ISO 15693 tag", locale: locale, comment: "Inspect Tag screen: chip name when only the standard is known. ISO 15693 stays as is.")))
        case .iso7816:
            FamilyFacts(technology: "ISO 14443-4 (ISO 7816)", forumType: "Type 4", fallbackChip: String(localized: LocalizedStringResource("ISO 7816 smart card", locale: locale, comment: "Inspect Tag screen: chip name when only the standard is known. ISO 7816 stays as is.")))
        case .feliCa:
            FamilyFacts(technology: "NFC-F (FeliCa)", forumType: "Type 3", fallbackChip: "FeliCa")
        }
    }

    private static func chipName(_ i: TagInspection, locale: Locale) -> String {
        let fallback = familyFacts(i.family, locale: locale).fallbackChip
        switch i.family {
        case .mifareUltralight:
            guard let reply = i.chip?.getVersion, !reply.isEmpty else { return fallback }
            if let pages = TagDumpWalk.pageCount(forVersionResponse: reply),
               let name = TagDumpWalk.chipName(forPageCount: pages) {
                return name
            }
            return String(localized: LocalizedStringResource("\(fallback) (version \(hexString(reply, separator: " ")))", locale: locale, comment: "Inspect Tag screen: chip name with its version response. First %@ is the chip family name, second %@ is the version bytes in hexadecimal."))
        case .iso15693:
            if let name = TagDumpWalk.icodeName(forUID: i.uid) { return name }
            guard let reference = i.chip?.icReference else { return fallback }
            return TagDumpWalk.describeICReference(reference)
        default:
            return fallback
        }
    }

    /// The first UID byte is the maker only on a 7- or 10-byte NFC-A UID. A
    /// 4-byte UID is often random, and its first byte means nothing.
    private static func manufacturerCode(_ i: TagInspection) -> Int? {
        switch i.family {
        case .iso15693:
            return i.icManufacturerCode
        case .mifareUltralight, .mifareDESFire, .mifarePlus, .mifareOther:
            guard i.uid.count == 7 || i.uid.count == 10, let first = i.uid.first else { return nil }
            return Int(first)
        case .iso7816, .feliCa:
            return nil
        }
    }

    private static func memorySize(_ i: TagInspection, locale: Locale) -> String? {
        switch i.family {
        case .mifareUltralight:
            guard let reply = i.chip?.getVersion,
                  let pages = TagDumpWalk.pageCount(forVersionResponse: reply) else { return nil }
            return String(localized: LocalizedStringResource("\(pages) pages × \(TagSnapshot.bytesPerPage) bytes", locale: locale, comment: "Inspect Tag screen: memory size of an NFC-A tag. First %lld is the number of pages, second %lld is the bytes per page."))
        case .iso15693:
            guard let blocks = i.chip?.totalBlocks, let size = i.chip?.blockSize,
                  blocks > 0, size > 0 else { return nil }
            return String(localized: LocalizedStringResource("\(blocks) blocks × \(size) bytes", locale: locale, comment: "Inspect Tag screen: memory size of an ISO 15693 tag. First %lld is the number of blocks, second %lld is the bytes per block."))
        default:
            return nil
        }
    }

    // MARK: - Memory

    static func memoryRows(_ i: TagInspection, locale: Locale = .current) -> [InspectorRow] {
        guard let ndef = i.ndef else { return [] }
        if ndef.access == .notSupported {
            // An inconclusive status probe that still yielded a message: the
            // tag has records, so it is not unformatted, and the probe's
            // capacity and access are not facts to print.
            if let used = ndef.messageLength {
                return [InspectorRow(label: usedLabel(locale: locale), value: byteCount(used, locale: locale))]
            }
            return [InspectorRow(label: writeAccessLabel(locale: locale), value: String(localized: LocalizedStringResource("Not NDEF-formatted", locale: locale, comment: "Inspect Tag screen: value of the write access row for a tag that does not hold NDEF data. NDEF stays as is.")))]
        }
        var rows: [InspectorRow]
        if let usage = memoryUsage(i) {
            rows = [
                InspectorRow(label: usedLabel(locale: locale), value: String(localized: LocalizedStringResource("\(usage.used) of \(usage.capacity) bytes", locale: locale, comment: "Inspect Tag screen: how much of the tag memory is used. First %lld is the bytes used, second %lld is the capacity in bytes."))),
                InspectorRow(label: String(localized: LocalizedStringResource("Free", locale: locale, comment: "Inspect Tag screen: label of the row giving the unused tag memory.")), value: byteCount(max(0, usage.capacity - usage.used), locale: locale)),
            ]
        } else {
            rows = [InspectorRow(label: String(localized: LocalizedStringResource("Capacity", locale: locale, comment: "Inspect Tag screen: label of the row giving the tag memory capacity.")), value: byteCount(ndef.capacity, locale: locale))]
        }
        let access = ndef.access == .readOnly
            ? String(localized: LocalizedStringResource("Read-only", locale: locale, comment: "Inspect Tag screen: value of the write access row for a locked tag."))
            : String(localized: LocalizedStringResource("Writable", locale: locale, comment: "Inspect Tag screen: value of the write access row for a tag that can be written."))
        rows.append(InspectorRow(label: writeAccessLabel(locale: locale), value: access))
        return rows
    }

    /// Labels the Inspect Tag screen finds a row by. The same helper builds the
    /// row and the screen's check, so they agree in every language.
    static func usedLabel(locale: Locale = .current) -> String {
        String(localized: LocalizedStringResource("Used", locale: locale, comment: "Inspect Tag screen: label of the row giving how much tag memory is used. A progress bar follows it."))
    }

    static func writeAccessLabel(locale: Locale = .current) -> String {
        String(localized: LocalizedStringResource("Write access", locale: locale, comment: "Inspect Tag screen: label of the row saying whether the tag can be written."))
    }

    /// The gauge's numbers: nil unless a message was read from a tag that
    /// reports a capacity.
    static func memoryUsage(_ i: TagInspection) -> (used: Int, capacity: Int)? {
        guard let ndef = i.ndef, ndef.access != .notSupported,
              let used = ndef.messageLength, ndef.capacity > 0 else { return nil }
        return (used, ndef.capacity)
    }

    // MARK: - Content

    static func contentRows(_ i: TagInspection, formatName: String, locale: Locale = .current) -> [InspectorRow] {
        var rows = [InspectorRow(label: String(localized: LocalizedStringResource("Format", locale: locale, comment: "Inspect Tag screen: label of the row naming the tag format, such as OpenSpool.")), value: formatName)]
        if let layout = layout(i, locale: locale) {
            rows.append(InspectorRow(label: String(localized: LocalizedStringResource("Layout", locale: locale, comment: "Inspect Tag screen: label of the row describing how the tag memory is laid out.")), value: layout))
        }
        return rows
    }

    static func formatName(
        format: ScanResult.DetectedFormat?,
        isLocationTag: Bool,
        undecodedNote: String?,
        locale: Locale = .current
    ) -> String {
        if isLocationTag { return String(localized: LocalizedStringResource("SpoolKid location", locale: locale, comment: "Inspect Tag screen: format of a tag that labels a shelf or location. SpoolKid stays as is.")) }
        if let format {
            return format == .webUrl ? String(localized: LocalizedStringResource("Web link", locale: locale, comment: "Inspect Tag screen: format of a tag that holds a web address.")) : format.displayName
        }
        return undecodedNote ?? String(localized: LocalizedStringResource("Unknown tag format", locale: locale, comment: "Inspect Tag screen: format shown when the tag content is not recognised."))
    }

    private static func layout(_ i: TagInspection, locale: Locale) -> String? {
        let recordCount = i.ndef?.records.count ?? 0
        let rawRange = rawRangeText(i, locale: locale)
        switch (recordCount > 0, rawRange) {
        case (true, let raw?):
            return String(localized: LocalizedStringResource("\(ndefLayout(recordCount, locale: locale)) + raw \(raw)", locale: locale, comment: "Inspect Tag screen: layout of a tag with NDEF records and raw memory. First %@ is the NDEF part such as \"NDEF, 2 records\", second %@ is the raw range such as \"pages 4–35\"."))
        case (true, nil):
            return ndefLayout(recordCount, locale: locale)
        case (false, let raw?):
            return String(localized: LocalizedStringResource("Raw \(raw)", locale: locale, comment: "Inspect Tag screen: layout of a tag with raw memory only. %@ is the raw range such as \"pages 4–35\"."))
        case (false, nil):
            return nil
        }
    }

    private static func ndefLayout(_ count: Int, locale: Locale) -> String {
        String(localized: LocalizedStringResource("NDEF, \(count) records", locale: locale, comment: "Inspect Tag screen: layout of a tag holding NDEF records. %lld is the number of records; the catalog has plural forms. NDEF stays as is."))
    }

    /// "pages 4–35" or "blocks 0–79" (en dash); nil without raw memory.
    private static func rawRangeText(_ i: TagInspection, locale: Locale) -> String? {
        guard let raw = i.rawMemory, raw.unitSize > 0, !raw.bytes.isEmpty else { return nil }
        let units = (raw.bytes.count + raw.unitSize - 1) / raw.unitSize
        return String(localized: LocalizedStringResource("\(unitNoun(i, locale: locale)) \(raw.firstUnit)–\(raw.firstUnit + units - 1)", locale: locale, comment: "Inspect Tag screen: range of raw memory read. First %@ is the unit (pages or blocks), then the first and last unit numbers, joined by an en dash."))
    }

    private static func unitNoun(_ i: TagInspection, locale: Locale) -> String {
        i.family == .iso15693
            ? String(localized: LocalizedStringResource("blocks", locale: locale, comment: "Inspect Tag screen: unit of ISO 15693 memory, lowercase, used before a number range."))
            : String(localized: LocalizedStringResource("pages", locale: locale, comment: "Inspect Tag screen: unit of NFC-A memory, lowercase, used before a number range."))
    }

    // MARK: - Records

    static func records(_ i: TagInspection, locale: Locale = .current) -> [InspectorRecord] {
        (i.ndef?.records ?? []).enumerated().map { index, record in
            inspectorRecord(number: index + 1, record, locale: locale)
        }
    }

    /// What a payload turned out to be. Decided once, so the Size row and the
    /// text cannot disagree.
    private enum Body {
        case empty
        case text(String, language: String)
        case link(String)
        case utf8(String)
        case binary
    }

    private static func inspectorRecord(number: Int, _ r: NDEFRecordSnapshot, locale: Locale) -> InspectorRecord {
        let type = String(decoding: r.type, as: UTF8.self)
        let body = body(of: r, type: type)

        var rows = [InspectorRow(label: String(localized: LocalizedStringResource("Kind", locale: locale, comment: "Inspect Tag screen: label of the row giving the NDEF record kind (type name format).")), value: kindName(r.typeNameFormat, locale: locale))]
        var text: String?
        let size: String
        let count = byteCount(r.payload.count, locale: locale)
        switch body {
        case .empty:
            size = count
        case .text(let string, let language):
            rows.append(InspectorRow(label: String(localized: LocalizedStringResource("Language", locale: locale, comment: "Inspect Tag screen: label of the row giving the language code of a text record.")), value: language))
            text = string
            size = String(localized: LocalizedStringResource("\(count) · text", locale: locale, comment: "Inspect Tag screen: size of a text record. %@ is the byte count such as \"12 bytes\"."))
        case .link(let string):
            text = string
            size = String(localized: LocalizedStringResource("\(count) · link", locale: locale, comment: "Inspect Tag screen: size of a web address record. %@ is the byte count such as \"12 bytes\"."))
        case .utf8(let string):
            text = string
            size = String(localized: LocalizedStringResource("\(count) · UTF-8 text", locale: locale, comment: "Inspect Tag screen: size of a record that holds plain text but is not a text record. %@ is the byte count such as \"12 bytes\"."))
        case .binary:
            size = String(localized: LocalizedStringResource("\(count) · binary", locale: locale, comment: "Inspect Tag screen: size of a record that holds binary data. %@ is the byte count such as \"12 bytes\"."))
        }
        if !r.identifier.isEmpty {
            let id = plainText(r.identifier)
                ?? hexString([UInt8](r.identifier), separator: " ")
            rows.append(InspectorRow(label: String(localized: LocalizedStringResource("ID", locale: locale, comment: "Inspect Tag screen: label of the row giving the NDEF record identifier.")), value: id))
        }
        rows.append(InspectorRow(label: String(localized: LocalizedStringResource("Size", locale: locale, comment: "Inspect Tag screen: label of the row giving the record size.")), value: size))

        return InspectorRecord(
            title: String(localized: LocalizedStringResource("Record \(number) · \(label(of: r, type: type, locale: locale))", locale: locale, comment: "Inspect Tag screen: heading of an NDEF record section. %lld is the record number, %@ is its type such as application/json.")),
            rows: rows,
            text: text,
            hex: hexDump([UInt8](r.payload)),
            bareHex: bareHex([UInt8](r.payload))
        )
    }

    /// A well-known `T` record goes through CoreNFC, which handles the text
    /// encodings (UTF-8 and UTF-16); a `U` record is expanded here, because
    /// CoreNFC builds a `URL` that percent-encodes the text and raises an
    /// exception on a remainder that is not UTF-8. A record neither can decode
    /// falls through to the generic rule, so its status or prefix byte then
    /// makes it binary rather than showing a half-decoded string.
    private static func body(of r: NDEFRecordSnapshot, type: String) -> Body {
        guard !r.payload.isEmpty else { return .empty }
        if r.typeNameFormat == NFCTypeNameFormat.nfcWellKnown.rawValue {
            if type == "T", let (string, locale) = textRecord(r) {
                return .text(string, language: locale.identifier)
            }
            if type == "U", let uri = uriString(r.payload) {
                return .link(uri)
            }
        }
        if let string = plainText(r.payload) { return .utf8(string) }
        return .binary
    }

    /// The URI exactly as stored: the prefix code expanded, the rest decoded as
    /// exact UTF-8. Nil for a code past the table or a remainder that is not
    /// UTF-8.
    private static func uriString(_ payload: Data) -> String? {
        guard let code = payload.first, let prefix = NDEFURIRecord.prefix(forCode: code),
              let rest = exactUTF8(payload.dropFirst()) else { return nil }
        return prefix + rest
    }

    private static func textRecord(_ r: NDEFRecordSnapshot) -> (String, Locale)? {
        let decoded = r.record().wellKnownTypeTextPayload()
        guard let string = decoded.0, let locale = decoded.1 else { return nil }
        return (string, locale)
    }

    /// The bytes as a string only if they are valid UTF-8, and then exactly:
    /// `String(data:encoding:)` drops a leading byte-order mark, which would
    /// hide the very byte that makes a parser reject the tag. Decoding with
    /// repair and checking the bytes round-trip keeps it and rejects invalid
    /// input.
    private static func exactUTF8(_ data: Data) -> String? {
        let string = String(decoding: data, as: UTF8.self)
        return Array(string.utf8) == [UInt8](data) ? string : nil
    }

    /// UTF-8 text with no control characters other than tab, CR and LF. The
    /// string is the payload unchanged. A control character is Unicode's general
    /// category Control (C0, DEL and C1), not a scalar below 0x20.
    private static func plainText(_ payload: Data) -> String? {
        guard let string = exactUTF8(payload) else { return nil }
        let allowed = string.unicodeScalars.allSatisfy { scalar in
            switch scalar.value {
            case 0x09, 0x0A, 0x0D: true
            default: scalar.properties.generalCategory != .control
            }
        }
        return allowed ? string : nil
    }

    private static func kindName(_ tnf: UInt8, locale: Locale) -> String {
        switch tnf {
        case 0: String(localized: LocalizedStringResource("Empty", locale: locale, comment: "Inspect Tag screen: NDEF record kind: no content."))
        case 1: String(localized: LocalizedStringResource("Well-known", locale: locale, comment: "Inspect Tag screen: NDEF record kind (type name format) for a standard NFC Forum type."))
        case 2: String(localized: LocalizedStringResource("MIME type", locale: locale, comment: "Inspect Tag screen: NDEF record kind (type name format) for a MIME media type. MIME stays as is."))
        case 3: String(localized: LocalizedStringResource("Absolute URI", locale: locale, comment: "Inspect Tag screen: NDEF record kind (type name format) for an absolute URI."))
        case 4: String(localized: LocalizedStringResource("External", locale: locale, comment: "Inspect Tag screen: NDEF record kind (type name format) for an external type."))
        case 5: String(localized: LocalizedStringResource("Unknown", locale: locale, comment: "Inspect Tag screen: NDEF record kind (type name format) for an unknown type."))
        case 6: String(localized: LocalizedStringResource("Unchanged", locale: locale, comment: "Inspect Tag screen: NDEF record kind (type name format) for a chunked record continuation."))
        default: String(localized: LocalizedStringResource("Reserved", locale: locale, comment: "Inspect Tag screen: NDEF record kind (type name format) reserved by the standard."))
        }
    }

    private static func label(of r: NDEFRecordSnapshot, type: String, locale: Locale) -> String {
        switch r.typeNameFormat {
        case 1:
            switch type {
            case "U": return String(localized: LocalizedStringResource("Link (NDEF record type)", defaultValue: "Link", locale: locale, comment: "Inspect Tag screen: type of a well-known web address record, in the record heading. A noun (a web link), not the Link button."))
            case "T": return String(localized: LocalizedStringResource("Text", locale: locale, comment: "Inspect Tag screen: type of a well-known text record, in the record heading."))
            default: return String(localized: LocalizedStringResource("Well-known “\(type)”", locale: locale, comment: "Inspect Tag screen: type of a well-known record that has no friendly name, in the record heading. %@ is the type code."))
            }
        case 2, 3, 4:
            return type.isEmpty ? kindName(r.typeNameFormat, locale: locale) : type
        default:
            return kindName(r.typeNameFormat, locale: locale)
        }
    }

    private static func byteCount(_ n: Int, locale: Locale) -> String {
        String(localized: LocalizedStringResource("\(n) bytes", locale: locale, comment: "Inspect Tag screen: a size in bytes. %lld is the number of bytes; the catalog has plural forms."))
    }

    // MARK: - Dumps

    static func rawSectionTitle(_ i: TagInspection, locale: Locale = .current) -> String {
        i.family == .iso15693
            ? String(localized: LocalizedStringResource("Raw Blocks", locale: locale, comment: "Inspect Tag screen: section title above the raw memory dump of an ISO 15693 tag."))
            : String(localized: LocalizedStringResource("Raw Pages", locale: locale, comment: "Inspect Tag screen: section title above the raw memory dump of an NFC-A tag."))
    }

    /// One row per page or block: the number, the bytes, the readable column.
    static func rawDump(_ m: TagInspection.RawMemory) -> String {
        guard m.unitSize > 0 else { return "" }
        return stride(from: 0, to: m.bytes.count, by: m.unitSize).map { start in
            let unit = Array(m.bytes[start..<min(start + m.unitSize, m.bytes.count)])
            let number = String(format: "%3ld", m.firstUnit + start / m.unitSize)
            return "\(number)  \(hexString(unit, separator: " "))  \(readable(unit))"
        }
        .joined(separator: "\n")
    }

    /// Eight bytes a row: offset, hex padded to a full row, readable column.
    static func hexDump(_ bytes: [UInt8]) -> String {
        let perRow = 8
        let hexWidth = perRow * 3 - 1
        return stride(from: 0, to: bytes.count, by: perRow).map { start in
            let row = Array(bytes[start..<min(start + perRow, bytes.count)])
            let hex = hexString(row, separator: " ")
                .padding(toLength: hexWidth, withPad: " ", startingAt: 0)
            return String(format: "%04lX", start) + "  \(hex)  \(readable(row))"
        }
        .joined(separator: "\n")
    }

    /// Uppercase bytes separated by single spaces: no offsets, no readable
    /// column. What Copy Hex copies, so it pastes as bytes.
    static func bareHex(_ bytes: [UInt8]) -> String {
        hexString(bytes, separator: " ")
    }

    private static func readable(_ bytes: [UInt8]) -> String {
        String(bytes.map { (0x20...0x7E).contains($0) ? Character(UnicodeScalar($0)) : "." })
    }

    private static func hexString(_ bytes: [UInt8], separator: String) -> String {
        bytes.map { String(format: "%02X", $0) }.joined(separator: separator)
    }

    // MARK: - Caption and share

    static func caption(capturedAt: Date, changedSinceScan: Bool) -> String {
        if changedSinceScan {
            return String(localized: "This tag was changed after this scan. Scan it again to see what's on it now.", comment: "Inspect Tag screen: warning shown when a write or erase may have changed the tag since the scan.")
        }
        return String(localized: "As read at \(capturedAt.formatted(date: .omitted, time: .shortened))", comment: "Inspect Tag screen: caption saying when the tag was read. %@ is the time of day.")
    }

    /// The whole screen as plain text: every row, every record as text and
    /// hex, and the raw dump. This is the dump people send in with a bug
    /// report, so it is always English, whatever language the screen is in
    /// (the format name is whatever the caller passes).
    static func shareText(_ i: TagInspection, formatName: String, appVersion: String) -> String {
        let en = Locale(identifier: "en")
        var blocks: [String] = [
            "Inspect Tag — SpoolKid \(appVersion)\n"
                + "Scanned: \(i.capturedAt.formatted(date: .abbreviated, time: .shortened))"
        ]
        blocks.append(section("Chip", chipRows(i, locale: en)))
        let memory = memoryRows(i, locale: en)
        if !memory.isEmpty { blocks.append(section("Memory", memory)) }
        blocks.append(section("Content", contentRows(i, formatName: formatName, locale: en)))

        for record in records(i, locale: en) {
            var lines = [record.title] + record.rows.map(line)
            if let text = record.text { lines.append("Text:\n\(text)") }
            if !record.hex.isEmpty { lines.append("Hex:\n\(record.hex)") }
            blocks.append(lines.joined(separator: "\n"))
        }
        if let raw = i.rawMemory, !raw.bytes.isEmpty {
            blocks.append("\(rawSectionTitle(i, locale: en))\n\(rawDump(raw))")
        }
        return blocks.joined(separator: "\n\n")
    }

    private static func section(_ title: String, _ rows: [InspectorRow]) -> String {
        ([title] + rows.map(line)).joined(separator: "\n")
    }

    private static func line(_ row: InspectorRow) -> String {
        "\(row.label): \(row.value)"
    }
}
