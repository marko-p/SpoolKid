//
//  DashboardInfo.swift
//  SpoolKid
//
//  Purpose: What the Home dashboard cards' (i) buttons say — how each card
//  counts. Every number comes from the constant `DashboardStatsService` uses,
//  so a changed threshold cannot leave its explanation behind.
//

//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

import Foundation

nonisolated enum DashboardInfo {
    static var spoolStatus: [String] {
        let bands = SpoolFillBucket.allCases.map { "\($0.title) (\($0.rangeText))" }
        let bandList = bands.formatted(.list(type: .or, width: .standard))
        return [
            String(localized: "Each spool falls into a band by how much filament is left compared with its starting weight: \(bandList).",
                   comment: "Info popover of the Spool Status card on Home. %@ is the list of bands with their ranges, for example \"Full (>75%), Normal (50–75%), Low (25–50%), Critical (<25%), or Empty (0 g)\"."),
            String(localized: "The starting weight is the spool's initial weight, or its filament's net weight if that isn't set. A spool with no remaining or starting weight isn't counted, and archived spools never are.",
                   comment: "Info popover of the Spool Status card on Home, second paragraph."),
            String(localized: "Tap a number to see those spools.", comment: "Info popover of the Spool Status card on Home, last paragraph.")
        ]
    }

    static var tagCoverage: [String] {
        [
            String(localized: "How many of your spools have no NFC tag, one tag, or two or more. Archived spools are left out.",
                   comment: "Info popover of the Tag Coverage card on Home, first paragraph."),
            String(localized: "A tag counts when your library links it to the spool, or when this iPhone has read or written it for that spool.",
                   comment: "Info popover of the Tag Coverage card on Home, second paragraph."),
            String(localized: "Tap Untagged to see the spools without one.",
                   comment: "Info popover of the Tag Coverage card on Home, last paragraph. Untagged is the label of a column on that card.")
        ]
    }

    static var reorderSoon: [String] {
        let horizon = Int(RunwayTuning.reorderHorizonDays)
        let history = Int(RunwayTuning.minHistoryDays)
        let grams = Int(RunwayTuning.minUsedGrams)
        return [
            String(localized: "Filaments that will run out within \(horizon) days at the rate you've been using them.",
                   comment: "Info popover of the Reorder Soon card on Home, first paragraph. %lld is a number of days."),
            String(localized: "The rate comes from each spool's first and last use and the filament used in between, archived spools included. A filament needs \(history) days of history and \(grams)\u{00A0}g used before it is estimated, so new filaments don't appear here.",
                   comment: "Info popover of the Reorder Soon card on Home, second paragraph. First %lld is a number of days of history, second %lld is a number of grams."),
            String(localized: "The stock is what's left on all of the filament's spools. Tap a filament to see them.",
                   comment: "Info popover of the Reorder Soon card on Home, last paragraph.")
        ]
    }

    static var colors: [String] {
        [String(localized: "Each dot is a color you have in stock, placed by hue and lightness; bigger dots are on more spools. Whites, greys and blacks sit on the strip below. A multicolor spool shows each of its colors; archived spools are left out. Tap the card to see your spools grouped by color.",
                comment: "Info popover of the Colors card on Home.")]
    }

    static var materialStatistics: [String] {
        [
            String(localized: "How many spools of each material you have, and how much filament is left on them. Spools with no material are listed as Unknown; archived spools are left out.",
                   comment: "Info popover of the Material Statistics card on Home, first paragraph. Unknown is the label of the row for spools without a material."),
            String(localized: "Tap a material to see its spools.", comment: "Info popover of the Material Statistics card on Home, last paragraph.")
        ]
    }

    /// Mirrors `HomeDashboardView.load`: only a backend with a currency
    /// setting is asked for one; `formatCurrency` falls back to the region.
    static func totalValue(_ capabilities: BackendCapabilities) -> [String] {
        let backend = capabilities.displayName
        return [
            String(localized: "The purchase prices of your spools, added up. A spool with no price counts as nothing; archived spools are left out.",
                   comment: "Info popover of the Total Value card on Home, first paragraph."),
            capabilities.supportsCurrencySetting
                ? String(localized: "Shown in the currency set in \(backend).",
                         comment: "Info popover of the Total Value card on Home. %@ is the backend name, such as Spoolman.")
                : String(localized: "Shown in your iPhone's region currency.",
                         comment: "Info popover of the Total Value card on Home when the backend has no currency setting.")
        ]
    }
}
