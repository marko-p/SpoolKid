//
//  Type2Repair.swift
//  SpoolKid
//
//  Purpose: What a Type 2 tag (NTAG, Ultralight) that iOS calls "not NDEF"
//  needs before an NDEF write: its data area reset, or a bigger tag. The rule
//  is pure; `NFCManager` sends the commands.
//
//  A write that loses the tag part-way can leave the data area without a
//  valid message, and iOS then answers notSupported to every later write
//  although nothing about the chip changed.
//

//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

import Foundation

/// What SpoolKid did for a tag iOS would not write, this tap.
nonisolated enum TagPreparation: Equatable, Sendable {
    case none
    /// Formatted or reset: iOS may see it only on the next tap.
    case setUp
    /// Never set up for NDEF, and too small for any format.
    case tooSmall
}

nonisolated enum Type2Repair {
    enum Verdict: String, Sendable {
        /// Set up for NDEF and open for writing: only the data area is wrong.
        case reset
        /// No capability container: a tag never set up. Its size decides.
        case blankContainer
        /// Locked, read-only, or not a container SpoolKid knows.
        case leave
    }

    /// An empty NDEF message and its terminator, on the first data page.
    /// Page 3, the container, is one-time programmable and never written.
    static let emptyMessage: [(page: Int, data: Data)] = [(TagSnapshot.firstUserPage, Data([0x03, 0x00, 0xFE, 0x00]))]

    /// From the READ reply at page 0 (pages 0-3).
    static func verdict(header: Data) -> Verdict {
        guard NFCManager.rawWriteHeaderAllowsWrite(header) == true else { return .leave }
        let container = [UInt8](header)[12..<16]
        if container.allSatisfy({ $0 == 0 }) { return .blankContainer }
        return container[12] == 0xE1 && container[13] >> 4 == 1 && container[14] != 0 ? .reset : .leave
    }

    /// Whether a GET_VERSION reply names an Ultralight EV1 (48 or 128 bytes of
    /// data), smaller than the smallest NTAG SpoolKid writes.
    static func isTooSmall(versionReply bytes: [UInt8]) -> Bool {
        bytes.count >= 7 && (bytes[6] == 0x0B || bytes[6] == 0x0E)
    }
}
