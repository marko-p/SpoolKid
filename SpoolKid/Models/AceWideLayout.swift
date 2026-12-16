//
//  AceWideLayout.swift
//  SpoolKid
//
//  Purpose: Where the ACE 2 Pro units sit on the Printer tab: in two strips
//  beside the info card when the screen is wide and tall enough, or
//  stacked in portrait otherwise. Also which slot each unit takes and how wide
//  the strips, gutters and the centre column are in the side layout.
//

//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

import CoreGraphics

/// The side of the centre column a unit's strip sits on.
nonisolated enum AceSide: String, Codable, Sendable {
    case left, right
}

/// How units fill the two sides: alternate sides first, or fill one side top
/// to bottom before the other.
nonisolated enum AceFillOrder: String, Codable, Sendable {
    case acrossFirst, downFirst
}

/// A unit's place in the side layout. Row 0 is the top, 1 the bottom.
nonisolated struct AceSlot: Equatable, Sendable {
    let side: AceSide
    let row: Int
}

/// The widths of the side layout's parts, in points.
nonisolated struct AceSideMetrics: Equatable, Sendable {
    let stripWidth: CGFloat
    let gutter: CGFloat
    let centreWidth: CGFloat
}

nonisolated enum AceLayoutDecision: Equatable, Sendable {
    case portrait
    case side(AceSideMetrics)
}

nonisolated enum AceWideLayout {
    static let padding: CGFloat = 16
    /// The band between the info card and the toolhead row, where the lines' tracks run.
    static let bandHeight: CGFloat = 40
    /// The least height the info card is counted at when deciding the layout.
    static let infoCardMinHeight: CGFloat = 200
    static let stripMinWidth: CGFloat = 128
    static let stripTightWidth: CGFloat = 120
    static let stripMaxWidth: CGFloat = 220
    /// The gap between line channels in the gutter; the gutter holds four per row.
    static let gutterChannelSpacing: CGFloat = 5
    /// The gutter beside the toolhead row: one channel per lane (four per row of
    /// strips) plus 4 pt of clearance. 24 pt for one row, 44 pt for two.
    static func gutter(twoRows: Bool) -> CGFloat {
        CGFloat(twoRows ? 8 : 4) * gutterChannelSpacing + 4
    }

    /// The slot of each unit, by unit index. Empty for 0 units and for 5 or more,
    /// which are not drawn beside the printer.
    static func slots(unitCount: Int, firstSide: AceSide, order: AceFillOrder) -> [AceSlot] {
        guard (1...4).contains(unitCount) else { return [] }
        let otherSide: AceSide = firstSide == .left ? .right : .left
        return (0..<unitCount).map { index in
            switch order {
            case .acrossFirst:
                AceSlot(side: index % 2 == 0 ? firstSide : otherSide, row: index / 2)
            case .downFirst:
                AceSlot(side: index < 2 ? firstSide : otherSide, row: index % 2)
            }
        }
    }

    /// The height the side layout needs: padding, the info card at its minimum
    /// height, the band and one full-detail toolhead row.
    static func minimumHeight() -> CGFloat {
        2 * padding
            + infoCardMinHeight
            + bandHeight
            + (PrinterRowLayout.fullDetailWidth + 1) * PrinterRowLayout.heightPerWidth
    }

    static func decide(viewport: CGSize, isRegularWidth: Bool, isAccessibilityText: Bool,
                       unitCount: Int, order: AceFillOrder) -> AceLayoutDecision {
        guard isRegularWidth, !isAccessibilityText, (1...4).contains(unitCount) else { return .portrait }
        guard viewport.height >= minimumHeight() else { return .portrait }

        let twoRows = unitCount >= 3 || (unitCount == 2 && order == .downFirst)
        let available = viewport.width - 2 * padding
        let fullRowWidth = 4 * PrinterRowLayout.fullDetailWidth + 3 * PrinterRowLayout.spacing

        let gutter = gutter(twoRows: twoRows)
        // The tight tier only narrows the strips to 120 pt; the gutter stays.
        guard [stripMinWidth, stripTightWidth].contains(where: { available >= fullRowWidth + 2 * ($0 + gutter) }) else {
            return .portrait
        }

        let widestCentre = 4 * PrinterRowLayout.maxToolheadWidth + 3 * PrinterRowLayout.spacing
        let centre = min(max(available - 2 * (stripMaxWidth + gutter), fullRowWidth), widestCentre)
        let strip = min(stripMaxWidth, (available - centre) / 2 - gutter)
        return .side(AceSideMetrics(stripWidth: strip, gutter: gutter, centreWidth: centre))
    }
}
