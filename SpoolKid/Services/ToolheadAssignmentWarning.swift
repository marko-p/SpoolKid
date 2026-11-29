//
//  ToolheadAssignmentWarning.swift
//  SpoolKid
//
//  Purpose: What will happen to an assignment when the spool is loaded or
//  unloaded, said before it is sent (Printer tab spec, owner decision 3).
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

    /// The lines for the confirmation, most important first. `needsForce`
    /// says the write must carry `FORCE=1` and be confirmed. `spoolLinkResolves`
    /// says the printer's SpoolLink can find this spool from its tag, and then
    /// Spoolman's data wins over the tag's (U1, 2026-11-07).
    static func lines(
        toolhead: ToolheadState, tag: SpoolTag, capabilities: PrinterCapabilities, spoolLinkResolves: Bool = false
    ) -> (lines: [String], needsForce: Bool) {
        var lines: [String] = []
        let needsForce = PrinterCommands.needsForce(toolhead)
        if toolhead.isOfficial {
            lines.append(officialLine(toolhead))
        } else if toolhead.isLoaded, toolhead.hasData {
            let holds = [toolhead.vendor, toolhead.material].compactMap { $0 }.joined(separator: " ")
            lines.append(String(localized: "\(toolhead.name) holds \(holds). Unloading it will clear this.", comment: "Assign Spool confirmation, 'What Happens Next' list. First %@ is the toolhead's name, such as T2; second %@ is the filament it holds, such as Polymaker PLA."))
        }
        lines.append(loadLine(tag: tag, formats: capabilities.tagFormatsRead, spoolLinkResolves: spoolLinkResolves))
        lines.append(String(localized: "Unloading clears the toolhead.", comment: "Assign Spool confirmation, 'What Happens Next' list."))
        return (lines, needsForce)
    }

    /// "Official" only means a tag or SpoolLink set the toolhead: an OpenSpool
    /// tag on the built-in reader does too (U1, 2026-11-07).
    private static func officialLine(_ toolhead: ToolheadState) -> String {
        if let id = toolhead.spoolID { return String(localized: "Replaces Spoolman spool #\(id) on \(toolhead.name).", comment: "Assign Spool confirmation, 'What Happens Next' list. First %lld is a Spoolman spool ID; %@ is the toolhead's name, such as T2.") }
        if toolhead.tagUID != nil, toolhead.vendor?.caseInsensitiveCompare("Snapmaker") != .orderedSame {
            return String(localized: "Replaces what this toolhead's tag set.", comment: "Assign Spool confirmation, 'What Happens Next' list: the toolhead's current filament came from the tag at its RFID reader.")
        }
        return String(localized: "Replaces the Snapmaker spool's data.", comment: "Assign Spool confirmation, 'What Happens Next' list: the toolhead holds an official Snapmaker spool. Snapmaker is a brand name.")
    }

    private static var keptLine: String {
        String(localized: "Kept when you load this spool.", comment: "Assign Spool confirmation, 'What Happens Next' list: what the app assigns stays when the spool is loaded.")
    }

    private static func loadLine(tag: SpoolTag, formats: Set<TagFormat>?, spoolLinkResolves: Bool) -> String {
        let fromSpoolman = String(localized: "When you load it, the printer reads its tag and uses this spool's Spoolman data.", comment: "Assign Spool confirmation, 'What Happens Next' list. Spoolman is a product name.")
        switch tag {
        case .none:
            return keptLine
        case .unknownFormat:
            if spoolLinkResolves {
                return String(localized: "If the printer can read this spool's tag, it uses this spool's Spoolman data when you load it.", comment: "Assign Spool confirmation, 'What Happens Next' list. Spoolman is a product name.")
            }
            return String(localized: "If the printer can read this spool's tag, the tag sets this toolhead when you load it.", comment: "Assign Spool confirmation, 'What Happens Next' list.")
        case .scanned(let format, let differsAs):
            guard formats?.contains(format) ?? true else { return keptLine }
            if spoolLinkResolves { return fromSpoolman }
            if let differsAs {
                return String(localized: "Its tag will replace this with \(differsAs) when loaded. Rewrite the tag first?", comment: "Assign Spool confirmation, 'What Happens Next' list. %@ is the filament the tag says, such as PLA 1A2B3C (material and color hex).")
            }
            return String(localized: "Its tag sets this toolhead when you load it.", comment: "Assign Spool confirmation, 'What Happens Next' list.")
        }
    }
}
