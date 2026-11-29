//
//  PrinterRowLayout.swift
//  SpoolKid
//
//  Purpose: How wide each of the Printer tab's four toolheads is drawn, so the
//  row fills the space under the header and above the floating bar: as wide as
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

    static let headerMinWidth: CGFloat = 300
    static let headerMaxWidth: CGFloat = 420
    /// The drawn header's shape (`U1Outline.size`, 445 × 270).
    static let headerHeightPerWidth: CGFloat = 270.0 / 445
    /// Where a toolhead shows its full detail (`ToolheadDisplay.Detail.forWidth`).
    static let fullDetailWidth: CGFloat = 120

    static func headerHeight(width: CGFloat) -> CGFloat { width * headerHeightPerWidth }

    /// The header's width: 420 pt (or the screen's width when narrower), shrunk
    /// down to 300 pt only when the screen is wide enough for four full-detail
    /// toolheads and the height left under a 420-pt header would keep them
    /// compact. `fixedHeight` is everything else on the screen: padding, gaps,
    /// the job line.
    static func headerWidth(availableWidth: CGFloat, availableHeight: CGFloat, fixedHeight: CGFloat) -> CGFloat {
        let usual = min(headerMaxWidth, max(0, availableWidth))
        let wideEnough = availableWidth >= CGFloat(count) * fullDetailWidth + spacing * CGFloat(count - 1)
        guard wideEnough else { return usual }
        // One point over the threshold, so rounding cannot land just under it.
        let fullRowHeight = (fullDetailWidth + 1) * heightPerWidth
        let roomForHeader = availableHeight - fixedHeight - fullRowHeight
        guard roomForHeader < headerHeight(width: usual) else { return usual }
        let fitting = roomForHeader / headerHeightPerWidth
        return min(usual, max(headerMinWidth, fitting))
    }
}
