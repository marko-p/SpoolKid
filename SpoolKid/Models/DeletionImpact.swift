//
//  DeletionImpact.swift
//  SpoolKid
//
//  Purpose: What deleting a set of vendors or filaments would take with it —
//  the dependents a delete has to be told about before it may remove them.
//

//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

import Foundation

/// The filaments and spools that depend on a vendor or filament selection.
///
/// Every backend has a different answer to deleting a record something still
/// references — the on-device Library cascaded spools and orphaned filaments
/// silently, Spoolman refuses a filament but orphans a vendor's filaments,
/// FilaMan refuses both — so the app asks this question itself, from a fresh
/// fetch, before any delete runs. Archived spools count: all three backends
/// refuse (or cascade) over them just the same.
nonisolated struct DeletionImpact: Equatable, Sendable {
    /// Filaments that go with a vendor selection; always empty for filaments.
    let filamentIDs: Set<Int>
    let spoolIDs: Set<Int>
    let archivedSpoolCount: Int

    var isEmpty: Bool { filamentIDs.isEmpty && spoolIDs.isEmpty }

    static func forFilaments(_ selected: Set<Int>, spools: [Spool]) -> DeletionImpact {
        let dependents = spools.filter { selected.contains($0.filament.id) }
        return DeletionImpact(
            filamentIDs: [],
            spoolIDs: Set(dependents.map(\.id)),
            archivedSpoolCount: dependents.filter { $0.archived == true }.count
        )
    }

    static func forVendors(_ selected: Set<Int>, filaments: [Filament], spools: [Spool]) -> DeletionImpact {
        let filamentIDs = Set(filaments.filter { $0.vendor.map { selected.contains($0.id) } ?? false }.map(\.id))
        let spoolImpact = forFilaments(filamentIDs, spools: spools)
        return DeletionImpact(
            filamentIDs: filamentIDs,
            spoolIDs: spoolImpact.spoolIDs,
            archivedSpoolCount: spoolImpact.archivedSpoolCount
        )
    }

    /// "4 filaments and 11 spools (2 archived)" — the dependents notice's
    /// middle, after "*X* is used by". Unset halves are omitted.
    var dependentsPhrase: String {
        let filaments = String(localized: "\(filamentIDs.count) filaments", comment: "Part of a delete confirmation: how many filaments depend on the item being deleted. %lld is the count; the catalog has plural forms.")
        let spools = String(localized: "\(spoolIDs.count) spools", comment: "Part of a delete confirmation: how many spools depend on the item being deleted. %lld is the count; the catalog has plural forms.")
        let phrase: String
        switch (filamentIDs.isEmpty, spoolIDs.isEmpty) {
        case (false, false):
            phrase = String(localized: "\(filaments) and \(spools)", comment: "Part of a delete confirmation joining two counts. First %@ is a count of filaments, such as '4 filaments'; second %@ a count of spools, such as '11 spools'.")
        case (false, true): phrase = filaments
        default: phrase = spools
        }
        return archivedSpoolCount > 0
            ? String(localized: "\(phrase) (\(archivedSpoolCount) archived)", comment: "Part of a delete confirmation: adds how many of the spools are archived. %@ is the count phrase, such as '3 spools'; %lld is how many of those spools are archived.")
            : phrase
    }

    /// Why a plain delete refused — on the backends where the app, not the
    /// server, is what refuses (the on-device Library; Spoolman's vendors).
    func refusalMessage(for record: RefusedRecord) -> String {
        switch record {
        case .manufacturer:
            String(localized: "This manufacturer still has \(dependentsPhrase), so it was not deleted.", comment: "Error when deleting a manufacturer was refused. %@ is what still depends on it, such as '2 filaments and 1 spool'.")
        case .filament:
            String(localized: "This filament still has \(dependentsPhrase), so it was not deleted.", comment: "Error when deleting a filament was refused. %@ is what still depends on it, such as '3 spools'.")
        }
    }

    enum RefusedRecord { case manufacturer, filament }

    /// Everything the final warning says will go: the selection plus its dependents.
    func totalItemCount(selected: Int) -> Int {
        selected + filamentIDs.count + spoolIDs.count
    }
}
