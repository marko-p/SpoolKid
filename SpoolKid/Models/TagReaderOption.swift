//
//  TagReaderOption.swift
//  SpoolKid
//
//  Purpose: The choices the tag reader picker offers, and what each says and
//  allows, from the printer's state. Pure rules; the view only draws them.
//

//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

import Foundation

nonisolated enum TagReaderPurpose: Equatable, Sendable {
    case read
    case write(format: TagFormat?)
}

nonisolated struct TagReaderOption: Equatable, Identifiable, Sendable {
    let reader: TagReader
    let title: String
    let detail: String?
    /// Nil when selectable.
    let disabledReason: String?
    var id: TagReader { reader }

    static var busyNote: String {
        String(localized: "The printer is busy. Tags can be read and written when the print ends.", comment: "Note in the tag reader picker while the printer is printing. The picker chooses the iPhone or a U1 RFID reader.")
    }
    static var iso15693Reason: String {
        String(localized: "This format needs a tag the printer can't write. Use the iPhone.", comment: "Reason an RFID reader cannot write an OpenPrintTag in the tag reader picker. The picker chooses the iPhone or a U1 RFID reader.")
    }
    static var snapmakerReason: String {
        String(localized: "Snapmaker tags can't be rewritten.", comment: "Reason an RFID reader cannot write a Snapmaker tag in the tag reader picker. Snapmaker stays as is.")
    }
    static var unwritableReason: String {
        String(localized: "SpoolKid can't write this type of tag.", comment: "Reason a tag cannot be written with a U1 RFID reader. SpoolKid stays as is.")
    }
    static var goneReason: String {
        String(localized: "The RFID reader is no longer available.", comment: "Reason shown when the chosen RFID reader disappeared from the printer.")
    }
    static var noReportDetail: String {
        String(localized: "No tag read yet", comment: "Detail line of an RFID reader in the tag reader picker when the printer has not reported a tag.")
    }
    /// The printer's own reader read this tag; the plugin that hands SpoolKid
    /// the raw pages did not. A 4-byte UID is MIFARE Classic, which CoreNFC
    /// cannot read at all.
    static func reportedByPrinterNote(uid: String?) -> String {
        isUnwritable(uid: uid)
            ? String(localized: "Read by the printer's RFID reader. iPhones can't read this type of tag.", comment: "Footer note on the Scan Result screen: a U1 RFID reader read this tag, a MIFARE Classic one such as Snapmaker's.")
            : String(localized: "Read by the printer's RFID reader.", comment: "Footer note on the Scan Result screen: a U1 RFID reader read this tag, not the iPhone.")
    }

    /// A tag UID of 4 bytes (8 hex characters) is MIFARE Classic, which the
    /// printer reads but the plugin SpoolKid writes through cannot write.
    /// `isOfficial` alone never decides it.
    static func isUnwritable(uid: String?) -> Bool { uid?.count == 8 }

    /// Empty when the picker must not appear at all.
    static func options(
        plugin: PrinterTagPlugin, isConnected: Bool, isPrinterBusy: Bool,
        toolheads: [ToolheadState], spoolName: (ToolheadState) -> String?,
        purpose: TagReaderPurpose, deviceReadsNFC: Bool
    ) -> [TagReaderOption] {
        guard plugin.isUsable, isConnected else { return [] }
        let iPhone = TagReaderOption(reader: .iPhone, title: "iPhone", detail: nil, disabledReason: nil)
        // Readers count 1 to 4 here; the spool-holder layout belongs to the Printer tab alone.
        // A device without NFC has no iPhone reader to offer.
        return (deviceReadsNFC ? [iPhone] : []) + toolheads.sorted { $0.index < $1.index }.map {
            toolheadOption($0, isPrinterBusy: isPrinterBusy, spoolName: spoolName($0), purpose: purpose)
        }
    }

    private static func toolheadOption(
        _ toolhead: ToolheadState, isPrinterBusy: Bool, spoolName: String?, purpose: TagReaderPurpose
    ) -> TagReaderOption {
        let reader = TagReader.toolhead(toolhead.index)
        let title = String(localized: "RFID reader \(toolhead.index + 1)", comment: "Name of a U1 RFID reader in the tag reader picker. %lld is the reader number, 1 to 4.")
        // The printer reads a tag when filament is loaded, not when a tag is swapped or
        // stuck on a loaded spool, so "nothing reported" does not mean "no tag": the
        // reader stays selectable and the plugin's own read decides.
        let uid = toolhead.tagUID ?? ""
        let unwritable = isUnwritable(uid: uid)
        let detail: String
        if uid.isEmpty {
            detail = noReportDetail
        } else if let spoolName {
            detail = spoolName
        } else if unwritable && toolhead.isOfficial {
            detail = String(localized: "Snapmaker tag", comment: "Detail line of an RFID reader in the tag reader picker: a genuine Snapmaker spool tag. Snapmaker stays as is.")
        } else if let described = described(toolhead) {
            detail = described
        } else if toolhead.hasData || toolhead.tag != nil {
            detail = String(localized: "Tag not in Library", comment: "Detail line of an RFID reader in the tag reader picker: the tag is not linked to any spool in the Library.")
        } else {
            detail = String(localized: "Blank or unknown tag", comment: "Detail line of an RFID reader in the tag reader picker: the tag is empty or not recognised.")
        }
        var reason: String?
        if isPrinterBusy {
            reason = busyNote
        } else if case .write(let format) = purpose {
            if format == .openPrintTag {
                reason = iso15693Reason
            } else if unwritable {
                reason = toolhead.isOfficial ? snapmakerReason : unwritableReason
            }
        }
        return TagReaderOption(reader: reader, title: title, detail: detail, disabledReason: reason)
    }

    /// The vendor and material the printer reports, when it reports either.
    private static func described(_ toolhead: ToolheadState) -> String? {
        func stated(_ text: String?) -> String? {
            let trimmed = text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return trimmed.isEmpty ? nil : trimmed
        }
        let parts = [stated(toolhead.vendor) ?? stated(toolhead.tag?.vendor),
                     stated(toolhead.material) ?? stated(toolhead.tag?.material)].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }

    /// False while the choice must be left alone: the printer is connecting, or
    /// is online with the plugin listed but silent, or online with a usable
    /// plugin and no toolheads yet. Any other not-connected state, and a plugin
    /// known absent or unusable, are settled, so the fallback fires.
    static func isSettled(connection: PrinterConnection, plugin: PrinterTagPlugin,
                          toolheads: [ToolheadState]) -> Bool {
        switch connection {
        case .connecting: return false
        case .online: break
        default: return true
        }
        switch plugin {
        case .notInstalled, .needsAppUpdate: return true
        case .waiting: return false
        default: return !toolheads.isEmpty
        }
    }

    /// The choice to fall back to, with the reason, when `current` stopped being
    /// selectable. Nil while `isSettled` is false.
    static func fallback(for current: TagReader, in options: [TagReaderOption],
                         isSettled: Bool) -> (reader: TagReader, reason: String)? {
        guard isSettled, current != .iPhone else { return nil }
        let option = options.first { $0.reader == current }
        guard option == nil || option?.disabledReason != nil else { return nil }
        let reason = option?.disabledReason ?? goneReason
        return (.iPhone, reason)
    }

    /// An online printer that never reports toolheads keeps the selection, but
    /// this routes it to the iPhone: accepted (only where the device has NFC).
    /// What an operation must use: the selection only while it is on offer and
    /// selectable, else the iPhone. Covers the loading window, where the
    /// selection is kept but the toolhead is not yet known to be usable.
    /// A device without NFC has no iPhone reader to fall back to: nil means no
    /// reader can run the operation now (every printer reader busy or gone),
    /// and the caller must not start anything. With NFC it is never nil.
    static func reader(for selection: TagReader, in options: [TagReaderOption],
                       deviceReadsNFC: Bool = true) -> TagReader? {
        guard let option = options.first(where: { $0.reader == selection }),
              option.disabledReason == nil else {
            guard !deviceReadsNFC else { return .iPhone }
            // Only the untouched iPhone default moves to a printer reader; a chosen
            // reader that went away never lands on another one by surprise.
            return selection == .iPhone ? defaultReader(in: options, deviceReadsNFC: false) : nil
        }
        return selection
    }

    /// Where a device without NFC starts: the first reader it can use, since
    /// the iPhone default is not one. Nil with NFC, or with no usable reader.
    static func defaultReader(in options: [TagReaderOption], deviceReadsNFC: Bool) -> TagReader? {
        guard !deviceReadsNFC else { return nil }
        return options.first { $0.disabledReason == nil }?.reader
    }

    /// Whether the note about a dropped reader no longer applies.
    static func noteIsStale(droppedReader: TagReader?, in options: [TagReaderOption]) -> Bool {
        guard let droppedReader else { return true }
        return options.first { $0.reader == droppedReader }.map { $0.disabledReason == nil } ?? false
    }
}

extension TagReaderOption {
    /// The options as the printer and Library stand now. The picker and every
    /// operation read them through here, so they cannot disagree.
    @MainActor
    static func options(printer: PrinterService, store: SpoolDataStore,
                        purpose: TagReaderPurpose, deviceReadsNFC: Bool = true) -> [TagReaderOption] {
        options(
            plugin: printer.tagPlugin, isConnected: printer.connection == .online,
            isPrinterBusy: printer.activity.blocksWrites,
            toolheads: printer.toolheads,
            spoolName: { ToolheadSpoolMatch.spool(for: $0, printer: printer, store: store)?.listTitle },
            purpose: purpose, deviceReadsNFC: deviceReadsNFC)
    }

    /// Whether an action of this kind can start now: a reader is usable, so the
    /// control that starts it is enabled. Always true on a device with NFC.
    @MainActor
    static func canStart(selection: TagReader, purpose: TagReaderPurpose, printer: PrinterService,
                         store: SpoolDataStore, deviceReadsNFC: Bool) -> Bool {
        reader(for: selection, purpose: purpose, printer: printer, store: store,
               deviceReadsNFC: deviceReadsNFC) != nil
    }

    /// Whether some reader can serve an action of this kind now: the device's
    /// own NFC, or a printer reader on offer. A control that needs a reader is
    /// shown only when this holds.
    @MainActor
    static func canServe(purpose: TagReaderPurpose, printer: PrinterService,
                         store: SpoolDataStore, deviceReadsNFC: Bool) -> Bool {
        deviceReadsNFC
            || !options(printer: printer, store: store, purpose: purpose, deviceReadsNFC: false).isEmpty
    }

    /// What an operation must use: the screen's selection only while that
    /// toolhead is on offer and selectable now, else the iPhone (nil on a
    /// device without NFC when no reader is usable). Every call
    /// that reads or writes a tag passes its selection through here, so
    /// nothing reaches a toolhead by surprise.
    @MainActor
    static func reader(for selection: TagReader, purpose: TagReaderPurpose,
                       printer: PrinterService, store: SpoolDataStore,
                       deviceReadsNFC: Bool = true) -> TagReader? {
        guard selection != .iPhone || !deviceReadsNFC else { return .iPhone }
        return reader(for: selection,
                      in: options(printer: printer, store: store, purpose: purpose,
                                  deviceReadsNFC: deviceReadsNFC),
                      deviceReadsNFC: deviceReadsNFC)
    }
}

extension TagReaderOption {
    /// What a button says while a toolhead runs the operation; nil on the iPhone,
    /// whose own system sheet shows progress.
    nonisolated static func progressText(for reader: TagReader, writing: Bool) -> String? {
        guard case .toolhead(let index) = reader else { return nil }
        return writing
            ? String(localized: "Writing with RFID reader \(index + 1)…", comment: "Button text while a U1 RFID reader writes a tag. %lld is the reader number, 1 to 4.")
            : String(localized: "Reading from RFID reader \(index + 1)…", comment: "Button text while a U1 RFID reader reads a tag. %lld is the reader number, 1 to 4.")
    }

    /// The title of an alert about a tag operation on `reader`: a printer
    /// reader is not the iPhone's NFC, so it is not called that.
    nonisolated static func alertTitle(for reader: TagReader) -> String {
        switch reader {
        case .iPhone:
            String(localized: "NFC Error", comment: "Alert title when the iPhone's NFC could not read or write a tag.")
        case .toolhead:
            String(localized: "RFID Reader Error", comment: "Alert title when a U1 printer's RFID reader could not read or write a tag. The message names the reader.")
        }
    }

    /// Whether a finished write may offer the other side: only a filament write
    /// that a toolhead did.
    nonisolated static func offersOtherSide(afterWritingWith reader: TagReader?) -> Bool {
        if case .toolhead = reader { return true }
        return false
    }
}

/// The reader one tag operation actually runs on, fixed when it starts. A
/// screen keeps it, so progress wording and the other-side offer follow the
/// reader the operation used, not the picker's current choice.
nonisolated struct TagReaderRun: Equatable, Sendable {
    var reader: TagReader = .iPhone
    var isWriting = false

    var progressText: String? { TagReaderOption.progressText(for: reader, writing: isWriting) }

    /// A toolhead operation shows no system NFC sheet, so while one runs the
    /// screen must not be left. The iPhone's own sheet already holds the screen.
    func holdsScreen(isScanning: Bool) -> Bool { isScanning && reader != .iPhone }

    /// Why a toolhead scan ended without a tag, from the manager's alert text.
    /// Nil on the iPhone, whose session shows its own alert.
    func toolheadFailure(alertMessage: String) -> String? {
        reader != .iPhone && !alertMessage.isEmpty ? alertMessage : nil
    }

    /// A finished toolhead filament write offers the other side.
    var offersOtherSide: Bool { isWriting && TagReaderOption.offersOtherSide(afterWritingWith: reader) }

    /// The run for an operation on `selection`, resolved against the printer
    /// now; nil when no reader can run it (a device without NFC whose printer
    /// readers are all busy or gone). The caller starts nothing then.
    @MainActor
    static func starting(_ selection: TagReader, purpose: TagReaderPurpose,
                         printer: PrinterService, store: SpoolDataStore,
                         deviceReadsNFC: Bool) -> TagReaderRun? {
        let isWriting: Bool
        if case .write = purpose { isWriting = true } else { isWriting = false }
        return TagReaderOption.reader(for: selection, purpose: purpose, printer: printer, store: store,
                                      deviceReadsNFC: deviceReadsNFC)
            .map { TagReaderRun(reader: $0, isWriting: isWriting) }
    }

    /// An operation that only the iPhone can do (a location tag).
    static let iPhone = TagReaderRun()
}
