//
//  BamBuddyConnect.swift
//  SpoolKid
//
//  Purpose: The Connect check for a BamBuddy printer, in the order Add Printer
//  shows it: the server answers, the key is accepted, the version is new enough,
//  then the printer list is there to pick from. It stops at the first failure,
//  and each failure says what to fix.
//

//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

import Foundation

nonisolated enum BamBuddyConnectFailure: Error, Equatable {
    /// The server, the key or the printer list failed; see `BamBuddyError`.
    case error(BamBuddyError)
    /// BamBuddy answered with a version older than `BamBuddyConnect.minimumVersion`.
    case tooOld(String)
    /// BamBuddy is reachable but has no printers yet.
    case noPrinters
    /// The server's printer list does not hold the saved printer being edited.
    case printerGone

    var message: String {
        switch self {
        case .error(let error):
            return error.message
        case .tooOld(let version):
            return String(localized: "BamBuddy \(version) is too old. Update BamBuddy to \(BamBuddyConnect.minimumVersion) or later.",
                          comment: "Error when connecting to a BamBuddy server: its version is older than SpoolKid supports. The first %@ is the version BamBuddy reports; the second is the minimum version, such as 1.3.2.")
        case .noPrinters:
            return String(localized: "BamBuddy has no printers yet. Add your printer in BamBuddy first.",
                          comment: "Error when connecting to a BamBuddy server: it answers but lists no printers.")
        case .printerGone:
            return String(localized: "That BamBuddy doesn't list this printer. Check the address.",
                          comment: "Error when changing a saved Bambu printer's BamBuddy address or key: the server answers, but this printer is not in its list.")
        }
    }
}

nonisolated enum BamBuddyConnect {
    /// The lowest BamBuddy version SpoolKid has been measured against.
    static let minimumVersion = "1.3.2"

    /// Compares numeric components, a missing component counting as 0, so "1.10.0" is newer than "1.3.2".
    /// Each component counts by its leading digits, so "1.3.2-rc1" and "1.4.0+build5" read as 1.3.2 and 1.4.0;
    /// a component with no leading digits makes the version unsupported.
    static func isSupported(_ version: String) -> Bool {
        guard let found = numbers(in: version), let minimum = numbers(in: minimumVersion) else { return false }
        for index in 0..<max(found.count, minimum.count) {
            let component = index < found.count ? found[index] : 0
            let wanted = index < minimum.count ? minimum[index] : 0
            if component != wanted { return component > wanted }
        }
        return true
    }

    static func check(_ client: BamBuddyClient) async -> Result<[BamBuddyPrinterSummary], BamBuddyConnectFailure> {
        do {
            let version = try await client.version()
            guard isSupported(version) else { return .failure(.tooOld(version)) }
            let printers = try await client.printers()
            guard !printers.isEmpty else { return .failure(.noPrinters) }
            return .success(printers)
        } catch let error as BamBuddyError {
            return .failure(.error(error))
        } catch {
            return .failure(.error(.badReply))
        }
    }

    nonisolated private static func numbers(in version: String) -> [Int]? {
        let parts = version.split(separator: ".", omittingEmptySubsequences: false)
            .map { Int($0.prefix { $0.isASCII && $0.isNumber }) }
        guard !parts.isEmpty, parts.allSatisfy({ $0 != nil }) else { return nil }
        return parts.compactMap { $0 }
    }
}
