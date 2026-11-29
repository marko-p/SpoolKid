//
//  ReaderAvailability.swift
//  SpoolKid
//
//  Purpose: Which tag readers the app can count on: the device's own NFC, or
//  the toolhead readers of a printer that is set up. The Tags tab follows
//  configuration, so it does not flicker with the printer's connection;
//  actions that need a reader follow what is usable now.
//

//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

import SwiftUI

nonisolated struct ReaderAvailability: Equatable, Sendable {
    /// This device can read and write NFC tags itself.
    var deviceReadsNFC: Bool
    /// A printer is set up and its profile has tag readers on its toolheads.
    var printerReadersConfigured: Bool
    /// Its tag plugin is usable and the printer is online now.
    var printerReadersUsable: Bool

    var showsTagsTab: Bool { deviceReadsNFC || printerReadersConfigured }
    var canUseAnyReader: Bool { deviceReadsNFC || printerReadersUsable }

    static let iPhoneDefault = ReaderAvailability(
        deviceReadsNFC: true, printerReadersConfigured: false, printerReadersUsable: false)
}

extension EnvironmentValues {
    @Entry var readerAvailability: ReaderAvailability = .iPhoneDefault
}
