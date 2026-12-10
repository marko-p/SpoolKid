//
//  FloatingBottomBar.swift
//  SpoolKid
//
//  Purpose: The Tags and Library tabs' floating bottom bar of icon-only glass
//  buttons, in thumb reach above the tab bar. A `.bottomBar` toolbar on a tab
//  root draws underneath iOS 26's floating tab bar (owner, 2026-10-29), so the
//  bar is a safe-area bar instead.
//

//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

import SwiftUI
import UIKit

/// One icon of a floating bottom bar. The title is its accessibility label —
/// the button's old visible title — and the prominent one is the screen's
/// primary action.
struct BottomBarButton: View {
    /// Already localized by the caller (`String(localized:)`); rendered verbatim.
    let title: String
    let systemImage: String
    var prominent = false
    /// 130% of the regular button with its title under it, for the Tags and
    /// Library tab roots (owner, 2026-11-04; 150% overlapped on device).
    /// Weigh Spools keeps the regular size: its four icons have to fit inside
    /// the tab bar's width.
    var large = false
    let action: () -> Void

    @Environment(\.isEnabled) private var isEnabled

    private var scale: CGFloat { large ? 1.3 : 1 }

    var body: some View {
        if large {
            // The button is as wide as its circle, whatever its name: a name
            // wider than the circle ("Empty Spools") made its column wider,
            // and the circles sat differently on the Library and Printer
            // tabs (owner, 2026-12-04). A blank line keeps the name's height;
            // the name itself is an overlay, so it never sets the width.
            VStack(spacing: 4) {
                circle
                nameText(" ").hidden()
            }
            .overlay(alignment: .bottom) {
                // Under the circle, not inside it: glass would wrap it into
                // the button. Tapping it taps the button. It may reach a
                // little past the circle before it shrinks.
                nameText(title)
                    .foregroundStyle(isEnabled ? .primary : .secondary)
                    // A halo in the background colour keeps the name
                    // readable over the rows scrolling under it, in light
                    // and dark alike (owner, 2026-11-04).
                    .shadow(color: Color(uiColor: .systemBackground), radius: 1)
                    .shadow(color: Color(uiColor: .systemBackground), radius: 3)
                    .contentShape(Rectangle())
                    .onTapGesture(perform: action)
                    .allowsHitTesting(isEnabled)
                    .padding(.horizontal, -4)
            }
            // One element, the button: `accessibilityHidden` on the name
            // still left it in the tree as a second "Scan Tag".
            .accessibilityRepresentation {
                Button(title, action: action)
            }
            .accessibilityShowsLargeContentViewer {
                Label(title, systemImage: systemImage)
            }
        } else {
            circle
        }
    }

    private func nameText(_ text: String) -> some View {
        Text(verbatim: text)
            .font(.caption)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .dynamicTypeSize(...DynamicTypeSize.xxLarge)
    }

    private var circle: some View {
        Button(action: action) {
            // Capped at xxxLarge: past it the glyph outgrew the fixed circle.
            // Larger sizes get the title in the Large Content Viewer instead,
            // as the system tab bar does.
            BottomBarGlyph(systemImage: systemImage, scale: scale)
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        }
        .modifier(BottomBarButtonStyle(prominent: prominent))
        // Plain icons in the label colour, white or black; only the prominent
        // one carries the accent, as its fill (owner, 2026-10-30). Glass draws
        // its label in the tint, so the tint is what has to change.
        .tint(prominent ? Color.accentColor : Color.primary)
        .buttonBorderShape(.circle)
        .controlSize(.large)
        .accessibilityLabel(Text(verbatim: title))
        .accessibilityShowsLargeContentViewer {
            Label(title, systemImage: systemImage)
        }
    }
}

/// The button's icon. Its own view so its scaled size reads the capped
/// Dynamic Type size the button sets on it.
private struct BottomBarGlyph: View {
    let systemImage: String
    let scale: CGFloat
    @ScaledMetric(relativeTo: .title3) private var title3Size: CGFloat = 20

    var body: some View {
        Image(systemName: systemImage)
            .font(scale == 1 ? .title3 : .system(size: title3Size * scale))
            // 26 pt: four regular buttons and their spacing fit inside the
            // 273-pt tab bar they line up with, each still over 44 pt. The
            // glass circle's own padding grows by the same factor.
            .frame(width: 26 * scale, height: 26 * scale)
            .padding(15 * (scale - 1))
    }
}

/// Glass on iOS 26, the bordered equivalents below it.
private struct BottomBarButtonStyle: ViewModifier {
    let prominent: Bool

    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            if prominent {
                content.buttonStyle(.glassProminent)
            } else {
                content.buttonStyle(.glass)
            }
        } else if prominent {
            content.buttonStyle(.borderedProminent)
        } else {
            content.buttonStyle(.bordered)
        }
    }
}

extension View {
    /// A tab's action buttons float over the list instead of sitting below it. As a
    /// sibling in a VStack they cut the list off above a strip of plain
    /// window background — a white (or black) slab behind the buttons and the
    /// glass tab bar, with nothing ever scrolling under either. On iOS 26 a
    /// `safeAreaBar` lets rows pass underneath behind the system's scroll-edge
    /// effect, as they do under the navigation bar; below iOS 26 the inset
    /// carries the `.bar` material the system tab bar itself uses there.
    ///
    /// The bar's sides line up with the floating tab bar's (see
    /// `FloatingBottomBarMetrics`), so content gets vertical padding only.
    ///
    /// The bar steps aside while the keyboard is up: a safe-area bar would
    /// otherwise ride up on it, over the search results, where a system
    /// bottom toolbar stays behind it.
    ///
    /// `alignedToTabBar: false` gives the bar the screen's width less the
    /// standard margin instead, for the Tags and Library roots' large,
    /// centred buttons, which outgrow the tab bar (owner, 2026-11-04).
    func floatingBottomBar(alignedToTabBar: Bool = true, @ViewBuilder _ bar: () -> some View) -> some View {
        modifier(FloatingBottomBarModifier(alignedToTabBar: alignedToTabBar, bar: bar()))
    }
}

/// The bar's own safe-area plumbing. It measures the safe area of the view it
/// wraps from outside the bar, so the bar's own height never feeds back, and
/// compares it with the window's to learn where the tab bar is.
private struct FloatingBottomBarModifier<Bar: View>: ViewModifier {
    let alignedToTabBar: Bool
    let bar: Bar
    @Environment(\.windowSafeAreaInsets) private var windowInsets
    @Environment(\.tabBarPosition) private var appTabBar
    @State private var inner: EdgeInsets?

    /// Whether this bar's own safe area shows a bottom tab bar: false on a
    /// sheet or a screen without one, and while still unmeasured.
    private var barShowsBottomTabBar: Bool {
        guard let inner, let windowInsets else { return false }
        return FloatingBottomBarMetrics.showsBottomTabBar(inner: inner, outer: windowInsets)
    }

    @ViewBuilder
    func body(content: Content) -> some View {
        let hidden = HiddenUnderKeyboard(alignedToTabBar: alignedToTabBar, padding: FloatingBottomBarMetrics.padding(barShowsBottomTabBar: barShowsBottomTabBar, appTabBar: appTabBar), matchesFloatingTabBarWidth: FloatingBottomBarMetrics.usesFloatingTabBarWidth(alignedToTabBar: alignedToTabBar, barShowsBottomTabBar: barShowsBottomTabBar, appTabBar: appTabBar)) { bar }
        if #available(iOS 26.0, *) {
            content
                .safeAreaBar(edge: .bottom) { hidden }
                .onGeometryChange(for: EdgeInsets.self) { $0.safeAreaInsets } action: { inner = $0 }
        } else {
            content
                .safeAreaInset(edge: .bottom) { hidden.background(.bar) }
                .onGeometryChange(for: EdgeInsets.self) { $0.safeAreaInsets } action: { inner = $0 }
        }
    }
}

/// Where the bar's sides go. iOS 26's tab bar floats as a 273-pt capsule,
/// centred on every iPhone (measured on the 17e, 17, 17 Pro and 17 Pro Max,
/// iOS 26.5 and 27); lined up with its edges, the outermost buttons sit under
/// the thumb instead of at the screen edges (owner, 2026-10-30). Four 56-pt
/// icons fit inside it. Below iOS 26 the tab bar runs edge to edge, so the
/// bar keeps the standard margin.
nonisolated enum FloatingBottomBarMetrics {
    static let floatingTabBarWidth: CGFloat = 273
    static let standardMargin: CGFloat = 16
    /// Between the large buttons of the Library, Tags and Printer bars: a
    /// 24-pt gap, the Printer tab's, which the owner preferred (2026-12-04).
    /// Glass adds about 12 pt of its own on iOS 26 and none on iOS 27, so 24
    /// there pushed four buttons off a 390-pt iPhone 17e on 26.5.
    static var largeButtonSpacing: CGFloat {
        if #available(iOS 27.0, *) { return 24 }
        if #available(iOS 26.0, *) { return 12 }
        return 24
    }
    /// Above a bottom tab bar the bar keeps the gap the Tags and Library bars
    /// have always had.
    static let aboveBottomTabBarPadding: CGFloat = 16
    /// Beside a rail the bottom of the large buttons, circle and title, sits
    /// on the rail's bottom line, which is about 24 pt above the screen's
    /// bottom edge on the Duo, closed and open (measured 2026-11-26). The
    /// safe area stops 34 pt above it, so the bar reaches 10 pt into it.
    static let sideRailBottomPadding: CGFloat = -10

    /// Whether a view's safe area (`inner`, measured outside the bar) carries
    /// a bottom tab bar beyond the window's (`outer`).
    static func showsBottomTabBar(inner: EdgeInsets, outer: EdgeInsets) -> Bool {
        inner.bottom - outer.bottom > TabBarPosition.threshold
    }

    /// Where the bar's own safe area shows the tab bar, or the app's tab bar
    /// is at the bottom or unknown (a sheet, or a screen without it): the gap
    /// the bars have always had. Otherwise it lines up with the tab bar.
    static func padding(barShowsBottomTabBar: Bool, appTabBar: TabBarPosition?) -> BarPadding {
        if barShowsBottomTabBar { return BarPadding(top: aboveBottomTabBarPadding, bottom: aboveBottomTabBarPadding) }
        switch appTabBar {
        case nil, .bottom: return BarPadding(top: aboveBottomTabBarPadding, bottom: aboveBottomTabBarPadding)
        case .side: return BarPadding(top: 8, bottom: sideRailBottomPadding)
        case .top: return BarPadding(top: 8, bottom: 8)
        }
    }

    /// Whether the bar takes the floating tab bar's 273-pt width: only when it
    /// is aligned to the tab bar, and the tab bar is at the bottom — seen by
    /// the bar itself, or the app's (a sheet, or a pushed screen's first
    /// frame, does not show it), or not known yet. Beside a rail or under a top
    /// tab bar there is nothing to line up with. (iOS 26 is checked by the view.)
    static func usesFloatingTabBarWidth(alignedToTabBar: Bool, barShowsBottomTabBar: Bool, appTabBar: TabBarPosition?) -> Bool {
        guard alignedToTabBar else { return false }
        return barShowsBottomTabBar || appTabBar == nil || appTabBar == .bottom
    }

    static func sideInset(containerWidth: CGFloat, floatingTabBar: Bool) -> CGFloat {
        guard floatingTabBar else { return standardMargin }
        return max(standardMargin, (containerWidth - floatingTabBarWidth) / 2)
    }

    /// Never negative: the first layout pass offers a zero-wide container,
    /// which would otherwise give the bar a width of minus both margins.
    static func barWidth(containerWidth: CGFloat, floatingTabBar: Bool) -> CGFloat {
        max(0, containerWidth - 2 * sideInset(containerWidth: containerWidth, floatingTabBar: floatingTabBar))
    }
}

/// The space around the bar's content, above and below.
nonisolated struct BarPadding: Equatable, Sendable {
    var top: CGFloat
    var bottom: CGFloat
}

/// Renders its content only while no keyboard is shown, its sides on the tab
/// bar's. The width comes from the container, not from measuring the
/// bar: the inset changes the bar's own width, so measuring it loops.
private struct HiddenUnderKeyboard<Content: View>: View {
    let alignedToTabBar: Bool
    let padding: BarPadding
    let matchesFloatingTabBarWidth: Bool
    @ViewBuilder let content: () -> Content
    @State private var keyboardIsUp = false

    private var floatingTabBar: Bool {
        guard matchesFloatingTabBarWidth else { return false }
        if #available(iOS 26.0, *) { return true } else { return false }
    }

    var body: some View {
        Group {
            if !keyboardIsUp {
                content()
                    .padding(.top, padding.top)
                    .padding(.bottom, padding.bottom)
                    .containerRelativeFrame(.horizontal) { width, _ in
                        FloatingBottomBarMetrics.barWidth(containerWidth: width, floatingTabBar: floatingTabBar)
                    }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in
            keyboardIsUp = true
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
            keyboardIsUp = false
        }
    }
}
