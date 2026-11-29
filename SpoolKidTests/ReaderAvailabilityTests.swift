//
//  ReaderAvailabilityTests.swift
//  SpoolKidTests
//
//  Which tag readers the Tags tab can count on: the device's own NFC, or a
//  printer's toolhead readers.
//

//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

import Testing
import Foundation
@testable import SpoolKid

struct ReaderAvailabilityTests {
    @Test func tagsTabFollowsNFCOrConfiguredPrinter() {
        for nfc in [false, true] {
            for configured in [false, true] {
                let availability = ReaderAvailability(
                    deviceReadsNFC: nfc, printerReadersConfigured: configured, printerReadersUsable: false)
                #expect(availability.showsTagsTab == (nfc || configured))
            }
        }
    }

    @Test func anyReaderNeedsNFCOrALivePrinter() {
        let offline = ReaderAvailability(deviceReadsNFC: false, printerReadersConfigured: true, printerReadersUsable: false)
        let live = ReaderAvailability(deviceReadsNFC: false, printerReadersConfigured: true, printerReadersUsable: true)
        let phone = ReaderAvailability(deviceReadsNFC: true, printerReadersConfigured: false, printerReadersUsable: false)
        #expect(!offline.canUseAnyReader)
        #expect(live.canUseAnyReader)
        #expect(phone.canUseAnyReader)
        #expect(ReaderAvailability.iPhoneDefault.showsTagsTab)
    }

    @Test func hiddenTagsTabOpensLibrary() {
        #expect(ContentView.startTab(uiStartOnSpoolman: false, restored: nil, saved: .tags, printerConfigured: false, tagsVisible: false) == .spoolman)
        #expect(ContentView.startTab(uiStartOnSpoolman: false, restored: nil, saved: .tags, printerConfigured: false, tagsVisible: true) == .tags)
        #expect(ContentView.startTab(uiStartOnSpoolman: false, restored: nil, saved: nil, printerConfigured: false, tagsVisible: false) == .spoolman)
        #expect(ContentView.startTab(uiStartOnSpoolman: false, restored: .tags, saved: nil, printerConfigured: true, tagsVisible: false) == .spoolman)
        #expect(ContentView.startTab(uiStartOnSpoolman: false, restored: nil, saved: .printer, printerConfigured: false, tagsVisible: false) == .home)
    }

    @Test func deviceNFC() {
        func read(_ args: [String], _ env: [String: String] = [:], hardware: Bool = false) -> Bool {
            DeviceNFC.canRead(arguments: args, environment: env, hardwareAvailable: { hardware })
        }
        #expect(!read(["-simulate_nfc", "NO"], ["SIMULATOR_MODEL_IDENTIFIER": "iPhone19,4"], hardware: true))
        #expect(read(["-simulate_nfc", "YES"], ["SIMULATOR_MODEL_IDENTIFIER": "iPad16,6"]))
        #expect(read([], ["SIMULATOR_MODEL_IDENTIFIER": "iPhone19,4"]))
        #expect(!read([], ["SIMULATOR_MODEL_IDENTIFIER": "iPad16,6"], hardware: true))
        #expect(read([], hardware: true))
        #expect(!read([], hardware: false))
    }
}
