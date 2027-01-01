//
//  ToolheadAssignmentWarning.swift
//  SpoolKid
//
//  Purpose: What will happen to an assignment when the spool is loaded or
//  unloaded, said in one line before it is sent (Printer tab spec, owner decision 3;
//  one line since 2026-12-06).
//

//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

import Foundation

nonisolated enum ToolheadAssignmentWarning {
    /// What is known about the spool's tag.
    enum SpoolTag: Equatable, Sendable {
        case none
        /// A picked spool with a link: its format is not recorded.
        case unknownFormat
        /// A scanned tag, with its data as a label when it differs from the Library.
        case scanned(format: TagFormat, differsAs: String?)
    }

    /// Any link counts, native tags included. Which format the tag is in is
    /// not recorded anywhere.
    static func pickedTag(for spool: Spool) -> SpoolTag {
        spool.mappedCardUIDs.isEmpty ? .none : .unknownFormat
    }

    /// The one line for the confirmation popup: the most important thing the
    /// user should know (owner, 2026-12-06), in this order: the tag will
    /// overwrite the assignment on load; what the assignment replaces; the
    /// printer uses another Spoolman (`otherSpoolman`); what happens on load.
    /// `needsForce` says the write must carry `FORCE=1` and be confirmed.
    /// `spoolLinkResolves` says the printer's SpoolLink can find this spool
    /// from its tag, and then Spoolman's data wins over the tag's (U1, 2026-11-07).
    static func line(
        toolhead: ToolheadState, tag: SpoolTag, capabilities: PrinterCapabilities,
        spoolLinkResolves: Bool = false, otherSpoolman: Bool = false
    ) -> (line: String, needsForce: Bool) {
        let needsForce = PrinterCommands.needsForce(toolhead)
        if !spoolLinkResolves, case .scanned(let format, let differsAs?) = tag,
           capabilities.tagFormatsRead?.contains(format) ?? true {
            return (String(localized: "Its tag will replace this with \(differsAs) when loaded. Rewrite the tag first?", comment: "Assign Spool popup message. %@ is the filament the tag says, such as PLA 1A2B3C (material and color hex)."), needsForce)
        }
        if toolhead.isOfficial {
            return (officialLine(toolhead), needsForce)
        }
        if toolhead.isLoaded, toolhead.hasData {
            let holds = [toolhead.vendor, toolhead.material].compactMap { $0 }.joined(separator: " ")
            return (String(localized: "\(toolhead.name) holds \(holds). Unloading it will clear this.", comment: "Assign Spool popup message. First %@ is the toolhead's name, such as T2; second %@ is the filament it holds, such as Polymaker PLA."), needsForce)
        }
        if otherSpoolman {
            return (String(localized: "The printer uses a different Spoolman, so it gets the color and material but won't track this spool.", comment: "Assign Spool popup message. Spoolman is a product name."), needsForce)
        }
        return (loadLine(tag: tag, formats: capabilities.tagFormatsRead, spoolLinkResolves: spoolLinkResolves), needsForce)
    }

    /// Said when nothing will count the spool's usage: the printer takes no spool id,
    /// the backend's own component isn't on it, and multiACE won't bind the spool.
    /// A Library on this device never gets usage from a printer, so it isn't told.
    static func untrackedNote(capabilities: PrinterCapabilities?, route: PrinterUsageRoute?,
                              bind: MultiAceBindPlan, isOnDeviceStorage: Bool) -> String? {
        guard let capabilities, capabilities.cannotTrackSpools, route != .filaman, bind == .none, !isOnDeviceStorage else { return nil }
        return String(localized: "This printer can't track which spool it uses, so the filament used won't be deducted.", comment: "Assign Spool popup, second line: the printer has no Spoolman link, so assigning sets the toolhead's color and material only and the spool's remaining weight won't go down as it prints.")
    }

    /// "Official" only means a tag or SpoolLink set the toolhead: an OpenSpool
    /// tag on the built-in reader does too (U1, 2026-11-07).
    private static func officialLine(_ toolhead: ToolheadState) -> String {
        if let id = toolhead.spoolID { return String(localized: "Replaces Spoolman spool #\(id) on \(toolhead.name).", comment: "Assign Spool popup message. First %lld is a Spoolman spool ID; %@ is the toolhead's name, such as T2.") }
        if toolhead.tagUID != nil, toolhead.vendor?.caseInsensitiveCompare("Snapmaker") != .orderedSame {
            return String(localized: "Replaces what this toolhead's tag set.", comment: "Assign Spool popup message: the toolhead's current filament came from the tag at its RFID reader.")
        }
        return String(localized: "Replaces the Snapmaker spool's data.", comment: "Assign Spool popup message: the toolhead holds an official Snapmaker spool. Snapmaker is a brand name.")
    }

    private static var keptLine: String {
        String(localized: "Kept when you load this spool.", comment: "Assign Spool popup message: what the app assigns stays when the spool is loaded.")
    }

    private static func loadLine(tag: SpoolTag, formats: Set<TagFormat>?, spoolLinkResolves: Bool) -> String {
        let fromSpoolman = String(localized: "When you load it, the printer reads its tag and uses this spool's Spoolman data.", comment: "Assign Spool popup message. Spoolman is a product name.")
        switch tag {
        case .none:
            return keptLine
        case .unknownFormat:
            if spoolLinkResolves {
                return String(localized: "If the printer can read this spool's tag, it uses this spool's Spoolman data when you load it.", comment: "Assign Spool popup message. Spoolman is a product name.")
            }
            return String(localized: "If the printer can read this spool's tag, the tag sets this toolhead when you load it.", comment: "Assign Spool popup message.")
        case .scanned(let format, _):
            guard formats?.contains(format) ?? true else { return keptLine }
            if spoolLinkResolves { return fromSpoolman }
            return String(localized: "Its tag sets this toolhead when you load it.", comment: "Assign Spool popup message.")
        }
    }
}
