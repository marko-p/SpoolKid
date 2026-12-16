//
//  PrinterRowLayout.swift
//  SpoolKid
//
//  Purpose: How wide each of the Printer tab's four toolheads is drawn, so the
//  row fills the space under the info card and above the floating bar: as wide as
//  the row allows, no wider than 160 pt, and no taller than what is left.
//

//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

import CoreGraphics

nonisolated enum PrinterRowLayout {
    static let maxToolheadWidth: CGFloat = 160
    static let spacing: CGFloat = 8
    static let count = 4
    /// A toolhead is drawn 100 units wide and 222 tall (`U1ToolheadOutline.size`).
    static let heightPerWidth: CGFloat = 222.0 / 100

    /// The width of one toolhead: the smallest of the cap, an equal share of the
    /// row after the gaps, and the width whose height fits `availableHeight`.
    static func toolheadWidth(rowWidth: CGFloat, availableHeight: CGFloat) -> CGFloat {
        let share = (rowWidth - spacing * CGFloat(count - 1)) / CGFloat(count)
        let byHeight = availableHeight / heightPerWidth
        return max(0, min(maxToolheadWidth, share, byHeight))
    }

    /// Where a toolhead shows its full detail (`ToolheadDisplay.Detail.forWidth`).
    static let fullDetailWidth: CGFloat = 120
}
