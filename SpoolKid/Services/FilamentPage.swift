//
//  FilamentPage.swift
//  SpoolKid
//
//  Purpose: The pure rules the Filament page renders: which spec rows show, in
//  the filament form's order and with what text; which spools belong to a
//  filament, newest first; its section of the grouped list; and the header
//  subtitle. Views render these values; the rules live here (conventions A2/A3).
//

//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

import Foundation

/// One labelled line in a filament's specs.
nonisolated struct FilamentSpecRow: Equatable, Sendable {
    let label: String
    let value: String
}

/// `nonisolated`: the target sets `SWIFT_DEFAULT_ACTOR_ISOLATION = MainActor`;
/// these pure rules must stay usable from nonisolated contexts (tests included).
nonisolated enum FilamentPage {
    /// The spec rows a filament shows, in the filament form's order. A row is
    /// left out when its field is not visible, or when its value is nil or blank
    /// after trimming. Material, color, density and diameter have no field gate.
    /// Numbers use the current locale, like the app's weight and diameter text.
    static func specRows(for filament: Filament, visibleFieldIDs: Set<String>) -> [FilamentSpecRow] {
        let validColors = filament.colors.hexes.compactMap(FilamentColors.normalizedHex)
        let colorText = validColors.isEmpty ? nil : validColors.joined(separator: ", ")
        let rows: [(label: String, gate: String?, value: String?)] = [
            (String(localized: "Material", comment: "Label of a read-only row on the Filament page."), nil, filament.material.nonBlank),
            (String(localized: "Color", comment: "Label of a read-only row on the Filament page: the filament's color hex codes."), nil, colorText),
            (String(localized: "Density", comment: "Label of a read-only row on the Filament page."), nil, filament.density.map { String(localized: "\($0.formatted(.number)) g/cm³", comment: "A filament density. %@ is the number, for example 1.24.") }),
            (String(localized: "Diameter", comment: "Label of a read-only row on the Filament page."), nil, filament.diameter.map { String(localized: "\($0.formatted(.number)) mm", comment: "A filament diameter in millimetres. %@ is the number, for example 1.75.") }),
            (String(localized: "TD", comment: "Label of a read-only row on the Filament page. TD abbreviates transmission distance."), "td", filament.transmissionDistance.map(TransmissionDistance.displayText)),
            (String(localized: "Extruder Temp", comment: "Label of a read-only row on the Filament page: the printing temperature."), "settings_extruder_temp",
             filament.settingsExtruderTemp.map { String(localized: "\($0.formatted(.number)) °C", comment: "A temperature in degrees Celsius. %@ is the number, for example 215.") }),
            (String(localized: "Bed Temp", comment: "Label of a read-only row on the Filament page: the heated bed temperature."), "settings_bed_temp",
             filament.settingsBedTemp.map { String(localized: "\($0.formatted(.number)) °C", comment: "A temperature in degrees Celsius. %@ is the number, for example 215.") }),
            (String(localized: "Price", comment: "Label of a read-only row on the Filament and Spool pages."), "price",
             filament.price.map { $0.formatted(.number.precision(.fractionLength(2))) }),
            (String(localized: "Net Weight", comment: "Label of a read-only row on the Filament page: the filament weight on a full spool."), "weight", filament.weight.map { SpoolUsage.weightText($0) }),
            (String(localized: "Default Spool Weight", comment: "Label of a read-only row on the Filament page: the weight of the empty spool."), "spool_weight", filament.spoolWeight.map { SpoolUsage.weightText($0) }),
            (String(localized: "Article Number", comment: "Label of a read-only row on the Filament page: the manufacturer's article number."), "article_number", filament.articleNumber.nonBlank),
            (String(localized: "Comment", comment: "Label of a read-only row on the Filament, Manufacturer and Spool pages."), "comment", filament.comment.nonBlank),
            (String(localized: "External ID", comment: "Label of a read-only row on the Manufacturer, Filament and Spool pages: an ID from another system."), "external_id", filament.externalId.nonBlank),
        ]
        var result: [FilamentSpecRow] = []
        for row in rows {
            if let gate = row.gate, !visibleFieldIDs.contains(gate) { continue }
            guard let value = row.value else { continue }
            result.append(FilamentSpecRow(label: row.label, value: value))
        }
        return result
    }

    /// The filament's spools, newest first (`DashboardStatsService.isMoreRecent`).
    /// Archived spools are included only when `showArchived` is set.
    static func spools(ofFilament id: Int, in spools: [Spool], showArchived: Bool) -> [Spool] {
        spools
            .filter { $0.filament.id == id && (showArchived || $0.archived != true) }
            .sorted(by: DashboardStatsService.isMoreRecent)
    }

    /// The filament's section of the grouped spool list. Its totals count the
    /// filament's active spools, whether or not archived ones are shown.
    static func group(ofFilament id: Int, in spools: [Spool], showArchived: Bool) -> SpoolGroup? {
        SpoolListGrouping.groups(
            rows: Self.spools(ofFilament: id, in: spools, showArchived: showArchived),
            totalsFrom: spools.filter { $0.filament.id == id },
            mode: .filament,
            foldsUnused: true
        ).first
    }

    /// The Spools section's header: "Spools · 6 · 2.8 kg", without the weight
    /// when no spool states one, and "Spools" when the filament has none shown.
    static func spoolsHeader(_ group: SpoolGroup?) -> String {
        guard let group else { return String(localized: "Spools", comment: "Section header on the Filament page when the filament has no spools to show.") }
        guard let remaining = group.remaining else {
            return String(localized: "Spools · \(group.spoolCount)", comment: "Section header on the Filament page. %lld is how many spools the filament has.")
        }
        let weight = SpoolUsage.weightText(remaining)
        return String(localized: "Spools · \(group.spoolCount) · \(weight)", comment: "Section header on the Filament page. %lld is how many spools the filament has, %@ is their remaining weight such as \"2.8 kg\".")
    }

    /// The brand, material and diameter, for example "AzureFilm · PETG · 1.75 mm".
    /// Blank parts are dropped.
    static func headerSubtitle(_ filament: Filament) -> String {
        [filament.vendor?.name, filament.material, filament.diameterText]
            .compactMap { $0.nonBlank }
            .joined(separator: " · ")
    }
}
