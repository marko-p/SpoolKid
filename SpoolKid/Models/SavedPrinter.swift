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

    var profile: PrinterProfile {
        switch self {
        case .snapmakerU1: .snapmakerU1
        }
    }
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
}
