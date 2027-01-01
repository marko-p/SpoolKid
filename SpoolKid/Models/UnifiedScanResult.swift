//
//  UnifiedScanResult.swift
//  SpoolKid
//
//  Purpose: Unified model representing the outcome of any scan (NFC, QR, URL, OCR).
//  Used to drive the new unified card views and contextual actions in ScanResultHubView.
//

//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

import Foundation

enum UnifiedScanResult {
    case spool(Spool, FilamentTagData?, scannedUID: String?)
    /// A scan that resolved to filament data rather than to one spool —
    /// ranked candidates, or none. `scannedUID` is the tag's UID when the
    /// scan came from NFC and nil when it came from QR, a URL, or OCR. It
    /// was absent from this case until 2026-08-24, which silently discarded
    /// the UID of every unmapped tag whose filament the backend knows, and
    /// left the hub with no way to map it (see
    /// `HubActionPlan.shouldShowMapToExistingSpoolButton`).
    case filament(FilamentTagData, Filament?, scannedUID: String?)
    case uidOnly(String)
}

extension UnifiedScanResult {
    var uid: String? {
        switch self {
        case .spool(_, _, let scannedUID):
            return scannedUID
        case .filament(_, _, let scannedUID):
            return scannedUID
        case .uidOnly(let uid):
            return uid
        }
    }
}

/// Whether the scanned tag is linked to a spool — ONE answer for every hub
/// control that asks, so Link Tag and Unlink are never offered together.
/// Only the backend's own links count; an on-device ledger row is not one.
nonisolated enum HubLinkState: Equatable, Sendable {
    case notLinked
    /// `spoolID` holds the UID in its mapped UIDs (Spoolman Tags, `card_uids`,
    /// or FilaMan's `rfid_uid`). `releasable` is true unless FilaMan's
    /// `rfid_uid`, which SpoolKid cannot write, also holds it (I1): that copy
    /// would still resolve the tag to the spool after the writable ones are
    /// removed (final review FR-3).
    case mapped(spoolID: Int, releasable: Bool)

    /// True only when the backend holds the tag.
    var isLinked: Bool {
        if case .mapped = self { return true }
        return false
    }

    /// Link Tag is offered exactly when nothing on the backend links the tag.
    var offersLinkTag: Bool { !isLinked }

    /// The spool Unlink releases; nil hides Unlink.
    var unlinkSpoolID: Int? {
        switch self {
        case .mapped(let spoolID, true):
            return spoolID
        case .mapped(_, false), .notLinked:
            return nil
        }
    }

    /// `card_uids` wins over other mapped fields, matching the resolution
    /// cascade (a native tag first). A `card_uids` holder that ALSO holds the UID
    /// undetachably stays the owner but is not releasable — offering Unlink or
    /// Transfer there would report a release that did not happen.
    static func resolve(uid: String?, spools: [Spool]) -> HubLinkState {
        guard let uid else { return .notLinked }
        let normalized = SpoolMappingService.normalizeUID(uid)
        guard !normalized.isEmpty else { return .notLinked }

        // A native Spoolman tag wins, as in scan resolution
        // (`SpoolMappingService.resolvingSpoolIDs`) — else a stale `card_uids`
        // copy on another spool names a spool the scan did not resolve to.
        if let spool = spools.first(where: { $0.nativeTagUIDs.contains(normalized) })
            ?? spools.first(where: { $0.cardUIDs.map(SpoolMappingService.normalizeUID).contains(normalized) }) {
            let undetachable = spool.undetachableCardUIDs.map(SpoolMappingService.normalizeUID)
            return .mapped(spoolID: spool.id, releasable: !undetachable.contains(normalized))
        }
        if let spool = spools.first(where: {
            $0.mappedCardUIDs.map(SpoolMappingService.normalizeUID).contains(normalized)
        }) {
            return .mapped(spoolID: spool.id, releasable: false)
        }
        return .notLinked
    }
}
