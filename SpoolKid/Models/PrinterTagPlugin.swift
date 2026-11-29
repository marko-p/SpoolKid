//
//  PrinterTagPlugin.swift
//  SpoolKid
//
//  Purpose: The SpoolKid RFID Writer plugin on the printer: whether it is
//  there and ready, and what its errors mean to the user. Pure rules, built
//  from the plugin's Klipper object status.
//

//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

import Foundation

/// The plugin's state as the printer reports it.
nonisolated enum PrinterTagPlugin: Equatable, Sendable {
    case notInstalled
    case ready(version: String)
    case notReady(reason: String)
    /// Listed but has not reported yet: not absent, not known. A marker, not text.
    case waiting
    /// The plugin speaks an API this app does not know.
    case needsAppUpdate(version: String)

    static let supportedAPIVersion = 1
    static let objectName = "spoolkid_rfid"

    /// `objects` is the printer's object list; `status` is the `spoolkid_rfid`
    /// object's status.
    static func parse(objects: [String], status: [String: Any]?) -> PrinterTagPlugin {
        guard objects.contains(objectName) else { return .notInstalled }
        guard let status, !status.isEmpty else {
            return .waiting
        }
        let version = status["plugin_version"] as? String ?? String(localized: "unknown", comment: "Printer settings: shown as the plugin version when the plugin did not report one, in 'SpoolKid RFID Writer: ready (unknown)'.")
        if let apiVersion = status["api_version"] as? Int, apiVersion > supportedAPIVersion {
            return .needsAppUpdate(version: version)
        }
        if status["ready"] as? Bool == true {
            return .ready(version: version)
        }
        return .notReady(reason: status["not_ready_reason"] as? String ?? String(localized: "unknown reason", comment: "Printer settings: shown after 'SpoolKid RFID Writer: not ready:' when the plugin gave no reason."))
    }

    var isUsable: Bool {
        if case .ready = self { return true }
        return false
    }

    /// The Printer settings row, or nil while the printer is not online: the
    /// plugin's state is unknown then, and "not installed" would be a guess.
    func settingsRow(connection: PrinterConnection) -> String? {
        guard case .online = connection else { return nil }
        return settingsText
    }

    /// The Printer settings row.
    var settingsText: String {
        switch self {
        case .notInstalled:
            String(localized: "SpoolKid RFID Writer: not installed", comment: "Printer settings row: the SpoolKid RFID Writer plugin is not on the printer. SpoolKid RFID Writer is the plugin's name.")
        case .ready(let version):
            String(localized: "SpoolKid RFID Writer: ready (\(version))", comment: "Printer settings row: the plugin works. %@ is the plugin's version, such as 1.2.0.")
        case .notReady(let reason):
            String(localized: "SpoolKid RFID Writer: not ready: \(reason)", comment: "Printer settings row: the plugin is installed but cannot be used. %@ is the plugin's own explanation, shown as it came.")
        case .waiting:
            String(localized: "SpoolKid RFID Writer: not ready: Waiting for the plugin to report.", comment: "Printer settings row: the plugin is installed on the printer but has not reported its state yet.")
        case .needsAppUpdate:
            String(localized: "SpoolKid RFID Writer: installed, needs a newer SpoolKid", comment: "Printer settings row: the plugin on the printer is newer than this app understands.")
        }
    }
}

/// What a tag operation through the printer failed on.
nonisolated enum PrinterTagError: Error, Equatable, Sendable {
    case notReady(String)
    case busy
    case printing
    case noTag
    case uidMismatch
    case unsupportedTag(String)
    case protectedPage
    case authFailed
    case writeFailed(pagesWritten: Int)
    case verifyFailed(pagesWritten: Int)
    case badRequest(String)
    case connectionLost(pagesWritten: Int)

    /// From a reply's `error` object: `code`, `message`, `pages_written`.
    /// `unknown_tag` maps to `.noTag`. A code this app does not know is shown
    /// with the plugin's own message.
    init(reply: [String: Any]) {
        let code = reply["code"] as? String ?? ""
        let message = reply["message"] as? String ?? ""
        let pagesWritten = reply["pages_written"] as? Int ?? 0
        switch code {
        case "not_ready": self = .notReady(message)
        case "busy": self = .busy
        case "printing": self = .printing
        case "no_tag", "unknown_tag": self = .noTag
        case "uid_mismatch": self = .uidMismatch
        case "unsupported_tag": self = .unsupportedTag(message)
        case "protected_page": self = .protectedPage
        case "auth_failed": self = .authFailed
        case "write_failed": self = .writeFailed(pagesWritten: pagesWritten)
        case "verify_failed": self = .verifyFailed(pagesWritten: pagesWritten)
        default: self = .badRequest(message)
        }
    }

    /// The plugin's own error code, for logs. `unknown_tag` reads as `no_tag`;
    /// a reply this app could not use reads as `connection_lost`.
    var code: String {
        switch self {
        case .notReady: "not_ready"
        case .busy: "busy"
        case .printing: "printing"
        case .noTag: "no_tag"
        case .uidMismatch: "uid_mismatch"
        case .unsupportedTag: "unsupported_tag"
        case .protectedPage: "protected_page"
        case .authFailed: "auth_failed"
        case .writeFailed: "write_failed"
        case .verifyFailed: "verify_failed"
        case .badRequest: "bad_request"
        case .connectionLost: "connection_lost"
        }
    }

    /// The user's message. Toolheads are shown 1-based.
    func message(toolhead: Int) -> String {
        switch self {
        case .notReady(let reason), .unsupportedTag(let reason), .badRequest(let reason):
            reason
        case .busy:
            String(localized: "The printer is busy with another tag. Try again.", comment: "Error when using a U1 RFID reader: the printer is handling another tag.")
        case .printing:
            String(localized: "The printer is printing. Tags can be written when the print ends.", comment: "Error when using a U1 RFID reader: the printer is printing.")
        case .noTag:
            String(localized: "No tag answered at RFID reader \(toolhead + 1). Check the spool is seated, then try again.", comment: "Error when using a U1 RFID reader: no tag answered. %lld is the reader number, 1 to 4.")
        case .uidMismatch:
            String(localized: "The tag at RFID reader \(toolhead + 1) changed. Scan again.", comment: "Error when using a U1 RFID reader: the tag was swapped. %lld is the reader number, 1 to 4.")
        case .protectedPage:
            String(localized: "This tag is locked and can't be written.", comment: "Error when using a U1 RFID reader: the tag is locked.")
        case .authFailed:
            String(localized: "This tag is password-protected and the password was refused.", comment: "Error when using a U1 RFID reader: the tag's password was refused.")
        case .writeFailed(let pages):
            String(localized: "Wrote \(pages) pages, then the tag stopped answering. Read it again before trusting it.", comment: "Error when using a U1 RFID reader: the tag stopped answering part way. %lld is the pages written; the catalog has plural forms.")
        case .verifyFailed(let pages):
            String(localized: "Wrote \(pages) pages, but the tag did not read back the same. Read it again before trusting it.", comment: "Error when using a U1 RFID reader: the verification failed. %lld is the pages written; the catalog has plural forms.")
        case .connectionLost:
            String(localized: "The printer stopped answering. The tag may be partly written. Read it again before trusting it.", comment: "Error when using a U1 RFID reader: the printer stopped answering.")
        }
    }
}
