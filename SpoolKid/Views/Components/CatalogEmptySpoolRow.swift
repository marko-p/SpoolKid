//
//  CatalogEmptySpoolRow.swift
//  SpoolKid
//
//  Purpose: One catalogue empty-spool weight in the Empty Spools picker —
//  spool type, the net sizes and products it holds, and its grams.
//

//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

import SwiftUI

struct CatalogEmptySpoolRow: View {
    let row: CatalogEmptySpool

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(Self.title(for: row))
                    .foregroundStyle(.primary)
                Text(Self.detail(for: row))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            Spacer()
            Text("\(SpoolWeightMath.formatWeight(row.grams)) g")
                .font(.body.monospacedDigit())
                .foregroundStyle(.primary)
        }
        .frame(minHeight: 44)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Self.accessibilityLabel(for: row))
    }

    static func title(for row: CatalogEmptySpool) -> String {
        guard let type = row.spoolType else { return String(localized: "Spool", comment: "Title of a catalogue empty spool row that states no spool type.") }
        let capitalized = "\(type.prefix(1).uppercased())\(type.dropFirst())"
        return String(localized: "\(capitalized) spool", comment: "Title of a catalogue empty spool row. %@ is the capitalized spool type from the catalogue, such as Plastic or Cardboard.")
    }

    static func detail(for row: CatalogEmptySpool) -> String {
        let products = String(localized: "\(row.productCount) products, e.g. \(row.exampleName)", comment: "Detail line of a catalogue empty spool row. %lld is how many catalogue products use it, %@ is one example product name; the catalog has plural forms.")
        guard !row.netWeights.isEmpty else { return products }
        let sizes = row.netWeights.map { size($0) }.formatted(.list(type: .and, width: .narrow))
        return String(localized: "\(sizes) · \(products)", comment: "Detail line of a catalogue empty spool row. First %@ is the spool sizes such as \"1 kg, 2 kg\", second %@ is the product count text.")
    }

    /// Whole hundreds from 1 kg up read as kilograms; anything else as grams.
    static func size(_ grams: Double) -> String {
        guard grams >= 1000, grams.truncatingRemainder(dividingBy: 100) == 0 else {
            return String(localized: "\(SpoolWeightMath.formatWeight(grams)) g", comment: "A spool weight in grams. %@ is the whole number, for example 244.")
        }
        return String(localized: "\(SpoolWeightMath.formatWeight(grams / 1000)) kg", comment: "A spool weight in kilograms. %@ is the number, for example 2.8.")
    }

    static func accessibilityLabel(for row: CatalogEmptySpool) -> String {
        let rowTitle = title(for: row)
        let grams = SpoolWeightMath.formatWeight(row.grams)
        let rowDetail = detail(for: row)
        return String(localized: "\(rowTitle), \(grams) grams, \(rowDetail)", comment: "VoiceOver label of a catalogue empty spool row. First %@ is its title, second %@ is the weight in grams, third %@ is the detail line.")
    }
}
