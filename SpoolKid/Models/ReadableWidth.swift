//
//  ReadableWidth.swift
//  SpoolKid
//
//  Purpose: The readable-width cap for forms, pages and lists on wide screens.
//  Pure: the view measures, this decides.
//
//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

import CoreGraphics

nonisolated enum ReadableWidth {
    static let maxContentWidth: CGFloat = 700

    /// Extra leading and trailing content margins that centre content under the cap in the visible
    /// column; nil leaves the system's own.
    ///
    /// `visibleWidth` is the container's own width. `leading`/`trailing` are its safe-area insets and
    /// `baseLeading`/`baseTrailing` the tab root's (notch, Duo rail), nil when unmeasured. What a column
    /// has beyond the tab root's insets is the iPad's floating sidebar: it moves the centre, so it is kept
    /// as an extra margin and left out of the width being capped. With no extra this is a symmetric margin,
    /// as on every iPhone and the Duo.
    /// A `List` or `Form` (`countsSafeArea`) measures margins from the true edge, so its insets count toward
    /// the width; a `ScrollView` adds its margins on top of the safe area, so they do not.
    /// The 40 pt of slack covers the system's own 20 pt list margins, so the cap never narrows a screen that fits.
    static func margins(visibleWidth width: CGFloat, leading: CGFloat, trailing: CGFloat,
                        baseLeading: CGFloat?, baseTrailing: CGFloat?,
                        countsSafeArea: Bool) -> (leading: CGFloat, trailing: CGFloat)? {
        guard countsSafeArea else {
            guard width > maxContentWidth + 40 else { return nil }
            let edge = (width - maxContentWidth) / 2
            return (edge, edge)
        }
        let extraLeading = max(0, leading - (baseLeading ?? leading))
        let extraTrailing = max(0, trailing - (baseTrailing ?? trailing))
        let total = width + leading + trailing - extraLeading - extraTrailing
        guard total > maxContentWidth + 40 else { return nil }
        let edge = (total - maxContentWidth) / 2
        return (extraLeading + edge, extraTrailing + edge)
    }
}
