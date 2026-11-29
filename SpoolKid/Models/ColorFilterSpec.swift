//
//  ColorFilterSpec.swift
//  SpoolKid
//
//  Purpose: Value types for the Manage Spools color filter — the selected
//  anchor color, tolerance, and harmony mode.
//

//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

import Foundation

/// Harmony modes for the color filter. Raw values are stable identifiers.
nonisolated enum ColorHarmony: String, CaseIterable, Identifiable {
    case single
    case analogous
    case complementary
    case splitComplementary
    case triad
    case square
    case compound
    case shades
    case monochromatic

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .single: return String(localized: "Single", comment: "Color harmony mode name in the color filter (one color).")
        case .analogous: return String(localized: "Analogous", comment: "Color harmony mode name in the color filter (neighboring colors).")
        case .complementary: return String(localized: "Complementary", comment: "Color harmony mode name in the color filter (the opposite color).")
        case .splitComplementary: return String(localized: "Split Complementary", comment: "Color harmony mode name in the color filter (two colors beside the opposite).")
        case .triad: return String(localized: "Triad", comment: "Color harmony mode name in the color filter (three evenly spaced colors).")
        case .square: return String(localized: "Square", comment: "Color harmony mode name in the color filter (four evenly spaced colors).")
        case .compound: return String(localized: "Compound", comment: "Color harmony mode name in the color filter (a color, its complement and two neighbors).")
        case .shades: return String(localized: "Shades", comment: "Color harmony mode name in the color filter (darker and lighter of one hue).")
        case .monochromatic: return String(localized: "Monochromatic", comment: "Color harmony mode name in the color filter (one hue in all lightnesses).")
        }
    }

    /// Hue-band modes match by hue window (tolerance read as ± degrees)
    /// instead of ΔE point targets.
    var isHueBand: Bool { self == .shades || self == .monochromatic }

    /// Hue rotations are meaningless for achromatic anchors; the UI disables
    /// these modes when the anchor is grey/white/black.
    var requiresChromaticAnchor: Bool { self != .single && !isHueBand }
}

/// The active color filter: anchor color, tolerance, harmony mode.
nonisolated struct ColorFilterSpec: Hashable {
    var anchorHex: String
    var toleranceDeltaE: Double
    var harmony: ColorHarmony
}
