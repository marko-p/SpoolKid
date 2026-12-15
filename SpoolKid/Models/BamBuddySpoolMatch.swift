//
//  BamBuddySpoolMatch.swift
//  SpoolKid
//
//  Purpose: Tells whether a spool in BamBuddy's Spoolman is the same spool as
//  one in SpoolKid's, by creation time to the whole second. Used to check that
//  BamBuddy reads the same Spoolman SpoolKid does before Mount is offered.
//

//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

import Foundation

nonisolated enum BamBuddySpoolMatch {
    /// True when both creation dates are present and fall in the same whole second.
    static func matches(_ remote: BamBuddySpool, registered: Date?) -> Bool {
        guard let remoteDate = remote.createdAt, let registered else { return false }
        return Int(remoteDate.timeIntervalSince1970.rounded(.down)) == Int(registered.timeIntervalSince1970.rounded(.down))
    }

    /// The spool to compare against BamBuddy's Spoolman: the newest by creation time, spools without one last.
    static func newest(in spools: [Spool]) -> Spool? {
        spools.max { ($0.registered ?? .distantPast) < ($1.registered ?? .distantPast) }
    }
}
