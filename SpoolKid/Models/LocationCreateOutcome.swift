//
//  LocationCreateOutcome.swift
//  SpoolKid
//
//  Purpose: What `addLocation` actually did. Deliberately not a `Bool`:
//  FilaMan creates a real row, while Spoolman and the on-device Library have
//  no endpoint that can — a location exists there only while a spool names it.
//  Reporting both as `true` is the silent-success failure this codebase has
//  paid for nine times (see filaman-api.md).
//

//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

import Foundation

nonisolated enum LocationCreateOutcome: Equatable, Sendable {
    /// A row now exists on the backend.
    case created
    /// The backend already had this location; nothing was written.
    case alreadyExists
    /// This backend cannot hold a location with no spools. The name lives in
    /// the device-local registry until an assignment puts it on the server.
    case registeredOnDeviceOnly
    case failed(String)

    var isSuccess: Bool {
        if case .failed = self { return false }
        return true
    }

    /// The one home for this feature's outcome copy. `storage` is
    /// `BackendCapabilities.storagePlace`.
    func note(locationName: String, storage: StoragePlace) -> String? {
        switch self {
        case .created, .alreadyExists:
            return nil
        case .registeredOnDeviceOnly:
            switch storage {
            case .onDevice:
                return String(localized: "\(locationName) is saved on this device. It appears in your library once you assign a spool to it.", comment: "Note after adding a location when the on-device Library is the backend. %@ is the location name.")
            case .server(let name):
                return String(localized: "\(locationName) is saved on this device. It appears in \(name) once you assign a spool to it.", comment: "Note after adding a location that the server backend cannot store without spools. First %@ is the location name, second %@ is the backend name, such as Spoolman.")
            }
        case .failed(let reason):
            return reason
        }
    }

    /// The shared guard every backend runs before it tries to create anything:
    /// blank names are refused, known names are reported as such, and `nil`
    /// means "go ahead". Returning `nil` rather than a `.proceed` case keeps
    /// the caller's happy path un-nested.
    static func precheck(name: String, existing: [String]) -> LocationCreateOutcome? {
        let trimmed = LocationName.trimmed(name)
        guard !trimmed.isEmpty else { return .failed(String(localized: "A location needs a name.", comment: "Error when adding a location with a blank name.")) }

        let key = LocationName.normalizedKey(trimmed)
        if existing.contains(where: { LocationName.normalizedKey($0) == key }) {
            return .alreadyExists
        }
        return nil
    }
}
