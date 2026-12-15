//
//  PatchCircleTests.swift
//  SpoolKidTests
//
//  Purpose: Tests for card circles: pixel-space overlap with the sample circle,
//  clamping a circle inside the visible image, and the visible image rectangle
//  of an aspect-fill view.
//

//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

import Testing
import CoreGraphics
@testable import SpoolKid

struct PatchCircleTests {

    private func near(_ a: CGFloat, _ b: CGFloat) -> Bool {
        abs(a - b) < 1e-9
    }

    @Test func overlapUsesPixelDistance() {
        // Image 100 wide, 150 high (aspect 1.5). Both radii 0.05 of the width, so they touch at 0.1 pixel-widths.
        let circle = PatchCircle(center: CGPoint(x: 0.5, y: 0.5), radius: 0.05, role: .white)
        // Vertically, 0.09 of the height is 0.135 of the width: beyond 0.1, so clear.
        // Naive normalized distance would call the same gap (0.09 < 0.1) an overlap.
        #expect(!circle.overlaps(center: CGPoint(x: 0.5, y: 0.59), radiusFraction: 0.05, imageAspect: 1.5))
        // 0.06 of the height is 0.09 of the width: inside 0.1, so overlapping.
        #expect(circle.overlaps(center: CGPoint(x: 0.5, y: 0.56), radiusFraction: 0.05, imageAspect: 1.5))
        // Horizontally, 0.099 apart overlaps and 0.101 does not.
        #expect(circle.overlaps(center: CGPoint(x: 0.599, y: 0.5), radiusFraction: 0.05, imageAspect: 1.5))
        #expect(!circle.overlaps(center: CGPoint(x: 0.601, y: 0.5), radiusFraction: 0.05, imageAspect: 1.5))
    }

    @Test func clampKeepsWholeCircleInside() {
        let rect = CGRect(x: 0.2, y: 0.2, width: 0.6, height: 0.6)
        let circle = PatchCircle(center: CGPoint(x: 0.9, y: 0.05), radius: 0.1, role: .black)
        let clamped = circle.clamped(to: rect, imageAspect: 1.5)
        // x margin is the radius; y margin is the radius over the aspect (0.1 / 1.5).
        #expect(near(clamped.center.x, 0.7))
        #expect(near(clamped.center.y, 0.2 + 0.1 / 1.5))
        #expect(clamped.radius == 0.1)
        #expect(clamped.role == .black)
    }

    @Test func clampCentersWhenRectTooSmall() {
        let rect = CGRect(x: 0.4, y: 0.4, width: 0.1, height: 0.1)
        let circle = PatchCircle(center: CGPoint(x: 0.0, y: 0.0), radius: 0.1, role: .grey)
        let clamped = circle.clamped(to: rect, imageAspect: 1.5)
        #expect(near(clamped.center.x, rect.midX))
        #expect(near(clamped.center.y, rect.midY))
    }

    @Test func visibleImageRectOfCroppedMapping() {
        // Scale 1: the 200-wide image overflows the 100-wide view by 50 on each side.
        let mapping = AspectFillMapping(viewSize: CGSize(width: 100, height: 100), imageSize: CGSize(width: 200, height: 100))
        let rect = mapping.visibleImageRect
        #expect(near(rect.minX, 0.25))
        #expect(near(rect.maxX, 0.75))
        #expect(near(rect.minY, 0))
        #expect(near(rect.maxY, 1))
    }
}
