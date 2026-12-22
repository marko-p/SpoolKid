//
//  Type2RepairTests.swift
//  SpoolKidTests
//
//  Purpose: Which Type 2 tags a write may reset, and which are only too small.
//

//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

import CoreNFC
import Foundation
import Testing
@testable import SpoolKid

@Suite struct Type2RepairTests {
    private func header(lock: [UInt8] = [0, 0], container: [UInt8]) -> Data {
        Data([0x04, 0x8C, 0xE4, 0xE4, 0x39, 0xC5, 0x2A, 0x81, 0x57, 0x48] + lock + container)
    }

    @Test func aSetUpUnlockedNTAGIsReset() {
        for size: UInt8 in [0x12, 0x3E, 0x6D] {
            #expect(Type2Repair.verdict(header: header(container: [0xE1, 0x10, size, 0x00])) == .reset)
        }
    }

    @Test func aLockedOrReadOnlyTagIsLeftAlone() {
        #expect(Type2Repair.verdict(header: header(lock: [0xF0, 0], container: [0xE1, 0x10, 0x3E, 0])) == .leave)
        #expect(Type2Repair.verdict(header: header(lock: [0, 1], container: [0xE1, 0x10, 0x3E, 0])) == .leave)
        #expect(Type2Repair.verdict(header: header(container: [0xE1, 0x10, 0x3E, 0x0F])) == .leave)
        #expect(Type2Repair.verdict(header: header(lock: [0xF0, 0], container: [0, 0, 0, 0])) == .leave)
    }

    @Test func anUnknownContainerOrAShortReadIsLeftAlone() {
        #expect(Type2Repair.verdict(header: header(container: [0x12, 0x34, 0x56, 0x00])) == .leave)
        #expect(Type2Repair.verdict(header: header(container: [0xE1, 0x10, 0x00, 0x00])) == .leave)
        #expect(Type2Repair.verdict(header: header(container: [0xE1, 0x40, 0x3E, 0x00])) == .leave)
        #expect(Type2Repair.verdict(header: Data([0x00])) == .leave)
    }

    @Test func aBlankContainerIsAskedForItsSize() {
        #expect(Type2Repair.verdict(header: header(container: [0, 0, 0, 0])) == .blankContainer)
    }

    /// Pages 0-3 hold the UID, locks and container: a reset never writes them.
    @Test func theResetWritesOnlyTheFirstDataPage() {
        #expect(Type2Repair.emptyMessage.map(\.page) == [4])
        #expect(Type2Repair.emptyMessage[0].data == Data([0x03, 0x00, 0xFE, 0x00]))
    }

    @Test func onlyTheUltralightSizesAreTooSmall() {
        func reply(_ storage: UInt8) -> [UInt8] { [0, 4, 3, 1, 1, 0, storage, 3] }
        #expect(Type2Repair.isTooSmall(versionReply: reply(0x0B)))
        #expect(Type2Repair.isTooSmall(versionReply: reply(0x0E)))
        for ntag: UInt8 in [0x0F, 0x11, 0x13] { #expect(!Type2Repair.isTooSmall(versionReply: reply(ntag))) }
        #expect(!Type2Repair.isTooSmall(versionReply: [0]))
    }

    @Test func aRefusalSaysWhatHappenedToTheTag() {
        #expect(NFCManager.ndefStatusRefusal(.notSupported, preparation: .tooSmall)
                == "This tag is too small. Use an NTAG213 or larger.")
        #expect(NFCManager.ndefStatusRefusal(.readOnly, preparation: .setUp)
                == "Tag is read-only (write-protected).")
    }
}
