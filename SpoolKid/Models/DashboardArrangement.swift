//
//  DashboardArrangement.swift
//  SpoolKid
//
//  Purpose: How Home lays out its cards: one column, the same column capped
//  for reading, or the numbers on the left and the Colors map on the right.
//  Pure: the view measures, this decides.
//

//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

import CoreGraphics

nonisolated enum DashboardArrangement: Equatable {
    case oneColumn, oneColumnCapped, numbersAndColors

    /// The share of the width the numbers column takes; Colors gets the rest.
    static let leftShare: CGFloat = 0.45

    static func decide(isRegularWidth: Bool, showsColors: Bool) -> DashboardArrangement {
        guard isRegularWidth else { return .oneColumn }
        return showsColors ? .numbersAndColors : .oneColumnCapped
    }

    /// Left (numbers) and right (Colors) widths for a content width and the gap between them.
    static func columnWidths(total: CGFloat, spacing: CGFloat) -> (left: CGFloat, right: CGFloat) {
        let usable = max(total - spacing, 0)
        let left = usable * leftShare
        return (left, usable - left)
    }
}
