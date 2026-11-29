//
//  LocalModeCopy.swift
//  SpoolKid
//
//  Purpose: Single source of truth for local-mode transparency copy.
//  Shared by Settings, welcome, and Library footer surfaces (specs 057–059).
//

//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

import Foundation

/// Bench-readable, factual copy explaining the on-device Library. The cap
/// number is derived from `Entitlement` so it cannot drift from the quota.
enum LocalModeCopy {
    static var storageExplanation: String {
        String(localized: "Your spools, filaments, manufacturers, and locations are saved only on this iPhone.", comment: "Settings, welcome and Library footer: explains that the on-device Library stores its data only on this phone.")
    }

    static var notAReplacement: String {
        String(localized: "Local mode is not a replacement for Spoolman: you can't connect your printers to it.", comment: "Settings, welcome and Library footer: warns that the on-device Library cannot be connected to printers. Spoolman is a product name, do not translate.")
    }

    static var dataLossDisclaimer: String {
        String(localized: "This data lives only on your device and isn't backed up. If the app is deleted, or the device is lost or reset, the library is gone — SpoolKid can't recover it. Connect a Spoolman server to keep your library on your own infrastructure.", comment: "Settings, welcome and Library footer: data-loss warning for the on-device Library. SpoolKid and Spoolman are product names, do not translate.")
    }

    static var spoolmanBenefit: String {
        String(localized: "Connect your own Spoolman server for more capacity and to sync with your printers.", comment: "Settings, welcome and Library footer: tells the user what connecting a Spoolman server gives them. Spoolman is a product name, do not translate.")
    }

    static var capSummary: String {
        let limit = Entitlement.current.limit(for: .spools)
        return String(localized: "Your library holds up to \(limit.formatted()) of each: spools, filaments, and manufacturers.", comment: "Settings, welcome and Library footer: the capacity of the on-device Library. %@ is the maximum count per kind, a formatted number such as 5,000.")
    }
}
