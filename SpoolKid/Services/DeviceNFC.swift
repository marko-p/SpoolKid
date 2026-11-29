//
//  DeviceNFC.swift
//  SpoolKid
//
//  Purpose: Whether this device can read NFC tags. CoreNFC reports no reader
//  on every simulator, so an iPhone simulator is treated as an iPhone with NFC
//  (and an iPad simulator as one without), and `-simulate_nfc YES|NO`
//  overrides either in Debug builds. Release builds and real devices always
//  ask CoreNFC.
//

//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

import Foundation
import CoreNFC

nonisolated enum DeviceNFC {
    private static let overrideArgument = "-simulate_nfc"
    private static let simulatorModelKey = "SIMULATOR_MODEL_IDENTIFIER"

    static func canRead(
        arguments: [String], environment: [String: String], hardwareAvailable: () -> Bool
    ) -> Bool {
        #if DEBUG
        if let index = arguments.firstIndex(of: overrideArgument), index + 1 < arguments.count {
            switch arguments[index + 1].uppercased() {
            case "YES": return true
            case "NO": return false
            default: break
            }
        }
        #endif
        if let model = environment[simulatorModelKey] { return model.hasPrefix("iPhone") }
        return hardwareAvailable()
    }

    static let current = canRead(
        arguments: ProcessInfo.processInfo.arguments,
        environment: ProcessInfo.processInfo.environment,
        hardwareAvailable: { NFCNDEFReaderSession.readingAvailable })
}
