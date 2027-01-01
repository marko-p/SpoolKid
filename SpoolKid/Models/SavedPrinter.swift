//
//  SavedPrinter.swift
//  SpoolKid
//
//  Purpose: One printer the user saved in the app: its name, address, model
//  and how its ACE 2 Pro units sit beside the info card. Credentials are
//  not here; they live in the Keychain under `printerCredentialsAccount(for:)`.
//

//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

import Foundation

/// The printer models the app knows how to talk to.
nonisolated enum PrinterModel: String, Codable, Sendable {
    case snapmakerU1
    case bambuLab
    case prusa
    /// Any other Klipper printer behind Moonraker (`KlipperObjects.model`).
    case klipper

    var profile: PrinterProfile {
        switch self {
        case .snapmakerU1: .snapmakerU1
        case .bambuLab: .bambuLab
        case .prusa: .prusa
        case .klipper: .klipper
        }
    }
}

/// Which printer on a BamBuddy server a saved Bambu printer is. The server's
/// address and API key are the printer's own `address` and Keychain credentials.
nonisolated struct BambuddyLink: Codable, Equatable, Sendable {
    let printerID: Int
    let serial: String
    /// BamBuddy's model name ("X1C"), nil when it sent none.
    let modelName: String?
}

/// A Prusa printer reached through Prusa Connect Local.
nonisolated struct PrusaConnectLink: Codable, Equatable, Sendable {
    /// PCL's device id, stable across the printer's reconnections.
    let deviceID: String
    let serial: String
    /// PCL's model name ("XL"), nil when it sent none.
    let modelName: String?
    /// The PCL install the printer was added from (its health `instance_id`).
    let instanceID: String?
}

nonisolated struct SavedPrinter: Codable, Equatable, Identifiable, Sendable {
    let id: UUID
    var name: String
    var address: String
    var model: PrinterModel
    var aceFirstSide: AceSide
    var aceFillOrder: AceFillOrder
    /// The camera card's choice (`PrinterCamera.id`); nil shows the printer's first.
    var cameraID: String? = nil
    /// Set for a Bambu printer reached through BamBuddy; nil for a U1.
    var bambuddy: BambuddyLink? = nil
    /// Set for a Prusa printer reached through Prusa Connect Local; nil otherwise.
    var prusaConnect: PrusaConnectLink? = nil

    /// Talked to directly through Moonraker (a Snapmaker U1 or another Klipper
    /// printer), not through BamBuddy or Prusa Connect.
    var usesMoonraker: Bool { bambuddy == nil && prusaConnect == nil }
}
