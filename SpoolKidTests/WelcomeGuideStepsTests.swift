//
//  WelcomeGuideStepsTests.swift
//  SpoolKidTests
//
//  Purpose: The welcome guide asks for a tag format only where a tag can be written.
//

//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

import Foundation
import Testing
@testable import SpoolKid

struct WelcomeGuideStepsTests {
    private func steps(nfc: Bool, printers: [SavedPrinter]) -> [WelcomeGuideView.Step] {
        WelcomeGuideView.steps(ContentView.readerAvailability(
            deviceReadsNFC: nfc, printers: printers, plugin: nil, isOnline: false))
    }

    private let u1 = SavedPrinter(id: UUID(), name: "U1", address: "http://u1", model: .snapmakerU1, aceFirstSide: .left, aceFillOrder: .acrossFirst)
    private let bambu = SavedPrinter(id: UUID(), name: "X1C", address: "http://x1c", model: .bambuLab, aceFirstSide: .left, aceFillOrder: .acrossFirst)

    @Test func aDeviceWithNFCIsAskedFirst() {
        for printers in [[], [u1]] {
            #expect(steps(nfc: true, printers: printers) == [.format, .backend, .printer, .completion])
        }
    }

    @Test func aDeviceWithoutNFCIsAskedOnlyOnceAU1IsAdded() {
        #expect(steps(nfc: false, printers: []) == [.backend, .printer, .completion])
        #expect(steps(nfc: false, printers: [bambu]) == [.backend, .printer, .completion])
        #expect(steps(nfc: false, printers: [u1]) == [.backend, .printer, .format, .completion])
    }

    /// A U1 can't write OpenPrintTag's tags.
    @Test func aDeviceWithoutNFCIsNotOfferedOpenPrintTag() {
        #expect(TagFormatChoice.offered(deviceReadsNFC: true) == TagFormat.allCases)
        #expect(!TagFormatChoice.offered(deviceReadsNFC: false).contains(.openPrintTag))
        #expect(TagFormatChoice.starting(stored: "openprinttag", deviceReadsNFC: false) == .openSpool)
        #expect(TagFormatChoice.starting(stored: "openprinttag", deviceReadsNFC: true) == .openPrintTag)
        #expect(TagFormatChoice.starting(stored: "tigertag", deviceReadsNFC: false) == .tigerTag)
    }
}
