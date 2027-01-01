//
//  PrusaAssign.swift
//  SpoolKid
//
//  Purpose: Whether SpoolKid may assign spools on a Prusa printer through
//  Spoolman Connect (`PrusaAssignAvailability`), what an assignment or a
//  printer command came to (`PrusaAssignOutcome`, `PrusaCommandOutcome`),
//  and the Assign popup's one line. Pure.
//

//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

import Foundation

nonisolated enum PrusaAssignAvailability: Equatable, Sendable {
    case checking
    case available
    case unavailable(String)

    static var installReason: String {
        String(localized: "Install Spoolman Connect on Prusa Connect to assign spools.",
                comment: "Prusa printer: why Assign is off. Spoolman Connect is the Prusa Connect Local extension that keeps the spool assignments; keep the name.")
    }

    static var notRunningReason: String {
        String(localized: "Spoolman Connect isn't running on Prusa Connect.",
                comment: "Prusa printer: why Assign is off. The Spoolman Connect extension is installed but not running.")
    }

    static var otherSpoolmanReason: String {
        String(localized: "Spoolman Connect's Spoolman isn't SpoolKid's.",
                comment: "Prusa printer: why Assign is off. The Spoolman the extension uses holds other spools than the one SpoolKid shows.")
    }

    static var noSpoolsReason: String {
        String(localized: "No spools to check yet.",
                comment: "Prusa printer: why Assign is off. SpoolKid has no spools to compare with Spoolman Connect's Spoolman.")
    }

    static var printerNotListedReason: String {
        String(localized: "Spoolman Connect doesn't list this printer yet.",
                comment: "Prusa printer: why Assign is off. The extension has no assignment rows for this printer.")
    }

    static var printingReason: String {
        String(localized: "Assign after the print, or pause it in Spoolman Connect.",
                comment: "Prusa printer: why Assign is off while the printer prints. Spoolman Connect is the extension's name.")
    }

    /// Decided by data alone. `sinks`, `positions` and `connectSpools` are nil until read.
    /// Same Spoolman: every active backend spool is in Spoolman Connect's list
    /// under the same id with the same filament name, vendor and color, and
    /// the two id sets are equal.
    static func decide(
        sinks: [PCLResource]?, positions: [PCLPosition]?, deviceID: String,
        backendSpools: [Spool], connectSpools: [PCLSpool]?
    ) -> PrusaAssignAvailability {
        guard sinks != nil else { return .checking }
        if let problem = SpoolmanConnectSetup.problem(
            sinks: sinks, positions: positions, deviceID: deviceID,
            backendSpools: backendSpools, connectSpools: connectSpools) {
            return .unavailable(problem.reason)
        }
        guard positions != nil, connectSpools != nil else { return .checking }
        guard backendSpools.contains(where: { $0.archived != true }) else { return .unavailable(noSpoolsReason) }
        return .available
    }

    static func sameSpoolman(_ active: [Spool], _ remote: [PCLSpool]) -> Bool {
        guard Set(active.map(\.id)) == Set(remote.map(\.id)) else { return false }
        let byID = Dictionary(remote.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return active.allSatisfy { spool in
            guard let other = byID[spool.id] else { return false }
            return same(spool.filament.name, other.filamentName)
                && same(spool.filament.vendor?.name, other.vendor)
                && sameColor(spool.filament.colorHex, other.colorHex)
        }
    }

    private static func same(_ a: String?, _ b: String?) -> Bool {
        let left = (a ?? "").trimmingCharacters(in: .whitespaces)
        let right = (b ?? "").trimmingCharacters(in: .whitespaces)
        return left.caseInsensitiveCompare(right) == .orderedSame
    }

    /// The first six hex digits; alpha ignored.
    private static func sameColor(_ a: String?, _ b: String?) -> Bool {
        func rgb(_ hex: String?) -> String {
            String((hex ?? "").trimmingCharacters(in: CharacterSet(charactersIn: "# ")).lowercased().prefix(6))
        }
        return rgb(a) == rgb(b)
    }
}

nonisolated enum PrusaAssignOutcome: Equatable, Sendable {
    case confirmed
    /// The record took the write but never showed it within the read-back's time.
    case notConfirmed
    case unavailable(String)
    case notSameSpoolman
    /// Someone changed the record between reading and writing it (409).
    case changedMeanwhile
    case refused(String)

    var alertTitle: String {
        switch self {
        case .notConfirmed:
            String(localized: "Couldn't Confirm", comment: "Alert title: a Prusa printer's spool assignment was sent, but reading it back never showed it.")
        default:
            String(localized: "Couldn't Assign", comment: "Alert title: a spool could not be assigned to a printer toolhead.")
        }
    }

    var message: String? {
        switch self {
        case .confirmed: nil
        case .notConfirmed:
            String(localized: "Spoolman Connect didn't show the change.", comment: "Why a Prusa spool assignment failed: the extension took the write, but its record never showed it.")
        case .unavailable(let reason): reason
        case .notSameSpoolman: PrusaAssignAvailability.otherSpoolmanReason
        case .changedMeanwhile: PrusaConnectError.conflict.message
        case .refused(let text): text
        }
    }
}

nonisolated enum PrusaCommandOutcome: Equatable, Sendable {
    /// PCL took the command; nothing is read back (the printer reports no result for it).
    case sent
    case printerOffline
    case refused(String)

    var message: String? {
        switch self {
        case .sent: nil
        case .printerOffline:
            String(localized: "The printer is offline.", comment: "Why a Prusa printer command failed: the printer is not connected to Prusa Connect.")
        case .refused(let text): text
        }
    }
}

nonisolated enum PrusaLoadText {
    /// PCL's limit on the material name Load sends.
    static let materialLimit = 7

    /// The material Load names: the assigned spool's, else the printer's, cut to the server's limit; nil when neither is known.
    static func material(assigned: Spool?, printer: String?) -> String? {
        let name = [assigned?.filament.material, printer]
            .compactMap { $0?.trimmingCharacters(in: .whitespaces) }
            .first { !$0.isEmpty }
        return name.map { String($0.prefix(materialLimit)) }
    }
}

nonisolated enum PrusaAssignLine {
    /// The popup's one line: where the spool is now, else what the target holds now.
    static func line(spool: Spool, target: PrusaTarget, heldBy: PrusaTarget?, current: Spool?, currentID: Int?) -> String {
        self.line(spool: spool, heldBy: heldBy == target ? nil : heldBy?.name, current: current, currentID: currentID)
    }

    /// `heldBy` is the name of the other place that has the spool now.
    static func line(spool: Spool, heldBy: String?, current: Spool?, currentID: Int?) -> String {
        if let heldBy {
            return String(localized: "Now in \(heldBy); it moves here.",
                          comment: "Assign popup line on a Prusa printer: the spool is assigned to another head now and will be moved. %@ is the head, such as Head 4.")
        }
        if let current, current.id != spool.id {
            return String(localized: "Replaces \(current.listTitle).",
                          comment: "Assign popup line on a Prusa printer: the head holds another spool now. %@ is that spool's name.")
        }
        if let currentID, currentID != spool.id {
            return String(localized: "Replaces spool #\(currentID).",
                          comment: "Assign popup line on a Prusa printer: the head holds a spool SpoolKid doesn't list. %lld is its Spoolman id.")
        }
        return spool.listTitle
    }
}
