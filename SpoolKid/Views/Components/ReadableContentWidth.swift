//
//  ReadableContentWidth.swift
//  SpoolKid
//
//  Purpose: Centres a scroll container's content under the readable-width cap.
//  Inert below 740 pt, so iPhones and the split Library's columns are untouched. Margins are per edge,
//  so a wide iPad's floating sidebar shifts the centre to the visible column.
//
//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

import SwiftUI

private struct ReadableContentWidth: ViewModifier {
    /// What the modifier measures: the container's width and its horizontal safe area.
    private nonisolated struct Measure: Equatable {
        var width: CGFloat = 0
        var leading: CGFloat = 0
        var trailing: CGFloat = 0
    }

    let isActive: Bool
    let countsSafeArea: Bool
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.tabRootSafeAreaInsets) private var tabRootInsets
    @State private var measure = Measure()

    private var margins: (leading: CGFloat, trailing: CGFloat)? {
        guard isActive, horizontalSizeClass == .regular else { return nil }
        return ReadableWidth.margins(visibleWidth: measure.width, leading: measure.leading, trailing: measure.trailing,
                                     baseLeading: tabRootInsets?.leading, baseTrailing: tabRootInsets?.trailing,
                                     countsSafeArea: countsSafeArea)
    }

    func body(content: Content) -> some View {
        content
            .onGeometryChange(for: Measure.self) {
                Measure(width: $0.size.width, leading: $0.safeAreaInsets.leading, trailing: $0.safeAreaInsets.trailing)
            } action: { measure = $0 }
            .contentMargins(.leading, margins?.leading, for: .scrollContent)
            .contentMargins(.trailing, margins?.trailing, for: .scrollContent)
    }
}

extension View {
    /// Apply to a `Form`, `List` or `ScrollView`; caps its content at ReadableWidth/maxContentWidth.
    /// `isActive: false` leaves it uncapped; pass `countsSafeArea: false` for a `ScrollView`.
    func readableContentWidth(isActive: Bool = true, countsSafeArea: Bool = true) -> some View {
        modifier(ReadableContentWidth(isActive: isActive, countsSafeArea: countsSafeArea))
    }
}
