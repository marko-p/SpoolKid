//
//  AddSpoolLabelRoute.swift
//  SpoolKid
//
//  Purpose: What a scanned label does inside Add Spool's filament search.
//  A label that names (or reads as) a filament picks it or starts a new one;
//  anything else leaves the search as it was, with a note.
//

//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

import Foundation

nonisolated enum AddSpoolLabelRoute: Equatable {
    /// An existing filament: go to the spool form with it.
    case selectFilament(Int)
    /// New Filament form pre-filled, then the spool form.
    case createFilament(FilamentTagData)
    /// One-line note, stay on the search.
    case notAFilamentLabel

    /// A new filament compares by the tag data's own id (it carries no Equatable).
    static func == (lhs: Self, rhs: Self) -> Bool {
        switch (lhs, rhs) {
        case (.selectFilament(let a), .selectFilament(let b)): a == b
        case (.createFilament(let a), .createFilament(let b)): a.id == b.id
        case (.notAFilamentLabel, .notAFilamentLabel): true
        default: false
        }
    }

    /// `ocrTagData` is set for a read label; `existingMatchID` is the filament
    /// it matched, if any. `backendLabel` is the QR parsed as a server label;
    /// `activeBackend` is that server's origin, nil for the on-device Library
    /// (which no server label can name).
    static func decide(
        ocrTagData: FilamentTagData?,
        existingMatchID: Int?,
        backendLabel: BackendLabel?,
        activeBackend: BackendLabel.Origin?
    ) -> AddSpoolLabelRoute {
        if let ocrTagData {
            if let existingMatchID { return .selectFilament(existingMatchID) }
            return .createFilament(ocrTagData)
        }
        if let backendLabel, backendLabel.origin == activeBackend,
           case .filament(let id) = backendLabel.record {
            return .selectFilament(id)
        }
        return .notAFilamentLabel
    }
}

extension ScanResolutionService {
    /// A scanned QR read as a label of one of the configured servers; nil when it is not one.
    /// The only place a shared view's QR meets the server addresses.
    static func backendLabel(fromQR payload: String, defaults: UserDefaults = .standard) -> BackendLabel? {
        BackendLabel.parse(
            payload,
            spoolmanURL: defaults.string(forKey: AppConfig.spoolmanUrlKey) ?? "",
            filamanURL: defaults.string(forKey: AppConfig.filamanUrlKey) ?? ""
        )
    }
}

extension AddSpoolLabelRoute {
    /// Whether a read label said enough to be matched to an existing filament without a review:
    /// `tagData(from:)` fills an unread material or colour with a default, and matching on a default
    /// would pick the wrong filament silently. Otherwise the pre-filled form lets the user check it.
    static func canMatchExisting(_ candidate: OCRParsedCandidate) -> Bool {
        candidate.material != nil && candidate.colorHex != nil
    }
}

extension ScanResolutionService {
    /// The tag data a scanned label's OCR candidate stands for, with the
    /// defaults the Tags tab uses for what the label did not say.
    nonisolated static func tagData(from candidate: OCRParsedCandidate) -> FilamentTagData {
        FilamentTagData(
            name: candidate.filamentName,
            material: candidate.material ?? "PLA",
            subtype: candidate.subtype,
            brand: candidate.brand ?? "Unknown",
            colorHex: candidate.colorHex ?? "FFFFFF",
            minNozzleTemp: candidate.minNozzleTemp ?? 200,
            maxNozzleTemp: candidate.maxNozzleTemp ?? 220,
            minBedTemp: candidate.minBedTemp ?? 60,
            maxBedTemp: candidate.maxBedTemp ?? 60,
            nominalNetWeight: candidate.netWeightG.map { Double($0) }
        )
    }
}
