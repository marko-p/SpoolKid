//
//  TabBarPosition.swift
//  SpoolKid
//
//  Purpose: Where the app's system tab bar sits — the bottom edge on an
//  iPhone, a vertical rail on the right edge of the foldable iPhone Duo, the
//  top on an iPad's top tab bar. Decided in ContentView from how far the tab
//  bar pushes a tab's safe area in beyond the window's own, once per window
//  size (a screen that hides the tab bar, or a keyboard, must not move it);
//  the floating action bar reads it from the environment.
//

//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

import SwiftUI

/// Where the tab bar is. (Not `TabBarPlacement`: SwiftUI has a type by that name.)
nonisolated enum TabBarPosition: Equatable, Sendable {
    case bottom, side, top

    /// Below this, an edge's extra inset is not a tab bar (status bar,
    /// rounding of the safe area) — a bar is far deeper.
    static let threshold: CGFloat = 30

    /// `inner` is a tab root's safe area (outside its navigation stack),
    /// `outer` the `TabView`'s own. A tab bar at the bottom or top deepens
    /// that edge's inset; the Duo's side rail floats over the content and
    /// adds none (measured 2026-11-26), so no deeper edge means a side rail.
    /// Unknown window insets mean unknown (nil).
    static func detect(inner: EdgeInsets, outer: EdgeInsets?) -> TabBarPosition? {
        guard let outer else { return nil }
        if inner.bottom - outer.bottom > threshold { return .bottom }
        if inner.top - outer.top > threshold { return .top }
        return .side
    }
}

extension TabBarPosition {
    /// A decided position and the window size it was decided at.
    nonisolated struct Latch: Equatable, Sendable {
        let position: TabBarPosition
        let windowSize: CGSize

        /// Decided once per window size: a reading is accepted only when
        /// nothing is stored for `size`. Later readings at the same size are
        /// ignored; a different size (fold, rotation, iPad resize) re-decides.
        static func accept(reading: TabBarPosition?, at size: CGSize, stored: Latch?) -> Latch? {
            if let stored, stored.windowSize == size { return stored }
            guard let reading else { return stored }
            return Latch(position: reading, windowSize: size)
        }
    }
}

extension EnvironmentValues {
    /// The safe area of the `TabView` itself, published by `ContentView`.
    /// Nil outside it (previews, tests).
    @Entry var windowSafeAreaInsets: EdgeInsets? = nil
    /// The safe area of the tab root (notch, Duo rail), published by `ContentView`. A page's own inset beyond
    /// it is the iPad's floating sidebar; `ReadableContentWidth` reads it to centre in the visible column.
    @Entry var tabRootSafeAreaInsets: EdgeInsets? = nil
    /// Where the app's tab bar is; nil until measured.
    @Entry var tabBarPosition: TabBarPosition? = nil
}

extension View {
    /// Reports this tab root's safe area. Put it on a tab's root view,
    /// outside that tab's navigation stack, so a pushed screen's bars do not
    /// count.
    func reportsTabSafeArea(to insets: Binding<EdgeInsets?>) -> some View {
        background {
            Color.clear.onGeometryChange(for: EdgeInsets.self) { $0.safeAreaInsets } action: { insets.wrappedValue = $0 }
        }
    }
}
