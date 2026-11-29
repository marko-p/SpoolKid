//
//  ServerTagWriteRule.swift
//  SpoolKid
//
//  Purpose: Which tag writes still work while the filament server can't be
//  reached. A write that links needs the server; a write that doesn't is
//  fine, unless the server still links that tag to something — releasing
//  that link is a server write, and one tag keeps one owner.
//

//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

import Foundation

nonisolated enum ServerTagWriteRule {
    enum Gate: Equatable {
        case allowed
        /// Greyed out with the rest of the server's actions.
        case locked
        /// Not written, with this message.
        case refused(String)
    }

    static func gate(isDown: Bool, links: Bool, isOwned: Bool, ownerName: String?) -> Gate {
        guard isDown else { return .allowed }
        if links { return .locked }
        guard isOwned else { return .allowed }
        guard let owner = ownerName else {
            return .refused(String(localized: "This tag is linked to a spool. Try again when the server is back.", comment: "Message when a tag can't be rewritten because the server is unreachable and the linked spool's name is not known."))
        }
        return .refused(String(localized: "This tag is linked to \(owner). Try again when the server is back.", comment: "Message when a tag can't be rewritten because the server is unreachable. %@ is the linked spool's name."))
    }

    /// The scan hub's line when the spool behind a tag can't be fetched.
    static func lookupNote(backendName: String) -> String {
        String(localized: "\(backendName) can't be reached, so this spool can't be looked up right now.", comment: "Scan result screen note. %@ is the backend's name, such as Spoolman.")
    }
}
