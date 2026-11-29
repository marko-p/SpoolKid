//
//  LibraryPage.swift
//  SpoolKid
//
//  Purpose: One value for every screen the Library opens, so the wide-screen
//  right column and the compact push stack route the same destinations.
//  Pure: the views decide how a page is shown, this decides what it is.
//

//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

import Foundation

nonisolated enum LibraryPage: Hashable {
    case spool(Int), filament(Int), manufacturer(Int), location(String)
    /// The picker the filament page's "Change" row opens; only ever pushed.
    case manufacturerPicker(filamentID: Int)
    case weigh(spoolID: Int?)
    case locations, emptySpools, settings, backendSettings, diagnostics
    case colorMatching(LoadoutPlannerView.Start)

    /// Whether the Library bar floats under this page at the right column's root. nil = the placeholder.
    /// Only the placeholder and item pages show it; the rest carry their own bottom actions.
    static func showsLibraryBar(on page: LibraryPage?) -> Bool {
        switch page {
        case nil, .spool, .filament, .manufacturer, .location:
            true
        case .manufacturerPicker, .locations, .emptySpools, .weigh, .settings, .backendSettings, .diagnostics, .colorMatching:
            false
        }
    }

    /// True when the page's item is no longer in the store.
    func isGone(spoolIDs: Set<Int>, filamentIDs: Set<Int>, vendorIDs: Set<Int>) -> Bool {
        switch self {
        case .spool(let id): !spoolIDs.contains(id)
        case .filament(let id): !filamentIDs.contains(id)
        case .manufacturer(let id): !vendorIDs.contains(id)
        case .location, .manufacturerPicker, .weigh, .locations, .emptySpools, .settings, .backendSettings, .diagnostics, .colorMatching: false
        }
    }
}

/// One screen pushed inside the wide Library's right column. `isNested` is the
/// one-level page rule: a nested page's own rows open nothing.
nonisolated struct LibraryPush: Hashable {
    let page: LibraryPage
    let isNested: Bool

    init(_ page: LibraryPage, isNested: Bool = false) {
        self.page = page
        self.isNested = isNested
    }
}
