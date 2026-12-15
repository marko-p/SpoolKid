//
//  PatchCircle.swift
//  SpoolKid
//
//  Purpose: A card circle: a circle the user places over one patch of the
//  reference card (black, grey or white). Its center is normalized to the image
//  and its radius is a fraction of the image width, as the sample circle's is.
//  Pure value type; no UIKit.
//

//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

import CoreGraphics

nonisolated struct PatchCircle: Codable, Equatable, Sendable {
    /// Normalized image point (0...1, top-left origin).
    var center: CGPoint
    /// Radius as a fraction of the image width.
    var radius: Double
    /// The card patch the circle is placed on.
    var role: PatchRole

    /// True when this circle and a circle of `radiusFraction` at `center` intersect.
    /// Both are compared in pixel space: `imageAspect` (height / width) scales y.
    func overlaps(center other: CGPoint, radiusFraction: Double, imageAspect: Double) -> Bool {
        let dx = Double(center.x - other.x)
        let dy = Double(center.y - other.y) * imageAspect
        let reach = radius + radiusFraction
        return dx * dx + dy * dy <= reach * reach
    }

    /// The circle moved so that the whole circle lies inside `rect`. The margins are the
    /// radius in x and the radius over `imageAspect` in y. When `rect` is too small for a
    /// margin on both sides, the circle is centered on that axis instead.
    func clamped(to rect: CGRect, imageAspect: Double) -> PatchCircle {
        let marginX = radius
        let marginY = imageAspect > 0 ? radius / imageAspect : radius
        var moved = self
        moved.center = CGPoint(x: Self.clampedAxis(Double(center.x), low: Double(rect.minX), high: Double(rect.maxX), margin: marginX),
                               y: Self.clampedAxis(Double(center.y), low: Double(rect.minY), high: Double(rect.maxY), margin: marginY))
        return moved
    }

    private static func clampedAxis(_ value: Double, low: Double, high: Double, margin: Double) -> CGFloat {
        let lo = low + margin, hi = high - margin
        guard lo <= hi else { return CGFloat((low + high) / 2) }
        return CGFloat(min(max(value, lo), hi))
    }
}
