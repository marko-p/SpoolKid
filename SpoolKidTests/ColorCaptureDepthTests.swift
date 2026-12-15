//
//  ColorCaptureDepthTests.swift
//  SpoolKidTests
//
//  Purpose: Tests for the depth filter on live card circles: a circle within half to
//  twice the filament's distance is kept, one on the room behind (or well in front) is
//  dropped, and missing depth never removes a circle. Distances follow the six depth
//  scenes recorded on a LiDAR phone (2026-12-13).
//

//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

import CoreGraphics
import Testing
@testable import SpoolKid

struct ColorCaptureDepthTests {

    private static let width = 18, height = 32
    private static let sampleCenter = CGPoint(x: 0.5, y: 0.5)
    private static let sampleRadius = 0.12

    /// A map at `filament` meters everywhere, with `patch` meters over the square around `at`.
    private func map(filament: Float, patch: Float, at point: CGPoint) -> DepthMap {
        var meters = [Float](repeating: filament, count: Self.width * Self.height)
        let px = Int(Double(point.x) * Double(Self.width)), py = Int(Double(point.y) * Double(Self.height))
        for y in max(0, py - 2)...min(Self.height - 1, py + 2) {
            for x in max(0, px - 2)...min(Self.width - 1, px + 2) {
                meters[y * Self.width + x] = patch
            }
        }
        return DepthMap(width: Self.width, height: Self.height, source: "Test camera, absolute, high", meters: meters)
    }

    private func kept(_ circle: PatchCircle, in depth: DepthMap) -> Bool {
        ColorCaptureDepth.circlesNearSample([circle], depth: depth, sampleCenter: Self.sampleCenter,
                                            sampleRadiusFraction: Self.sampleRadius) == [circle]
    }

    private let card = PatchCircle(center: CGPoint(x: 0.2, y: 0.85), radius: 0.05, role: .grey)

    @Test(arguments: [
        (Float(0.271), Float(0.299)),  // cards on the bench, 1.10 ×
        (Float(0.281), Float(0.259)),  // cards held low, 0.92 ×
        (Float(0.280), Float(0.213)),  // dim light, 0.76 ×
    ])
    func cardsAtTheFilamentsDistanceAreKept(filament: Float, card cardDepth: Float) {
        #expect(kept(card, in: map(filament: filament, patch: cardDepth, at: card.center)))
    }

    @Test(arguments: [
        (Float(0.250), Float(3.91)),   // a person in the doorway, 16 ×
        (Float(0.196), Float(1.25)),   // the wall behind, 6.4 ×
        (Float(0.319), Float(2.96)),   // window shades, 9.3 ×
        (Float(0.300), Float(0.12)),   // nearer than half the distance
    ])
    func circlesFarFromTheFilamentsDistanceAreDropped(filament: Float, circle circleDepth: Float) {
        #expect(!kept(card, in: map(filament: filament, patch: circleDepth, at: card.center)))
    }

    @Test func onlyTheStrayCircleIsDropped() {
        let stray = PatchCircle(center: CGPoint(x: 0.8, y: 0.15), radius: 0.05, role: .black)
        let depth = map(filament: 0.25, patch: 3.5, at: stray.center)
        let result = ColorCaptureDepth.circlesNearSample([card, stray], depth: depth, sampleCenter: Self.sampleCenter,
                                                         sampleRadiusFraction: Self.sampleRadius)
        #expect(result == [card])
    }

    @Test func withoutDepthUnderTheSampleEveryCircleIsKept() {
        var meters = map(filament: 0.27, patch: 3.5, at: card.center).meters
        let cx = Self.width / 2, cy = Self.height / 2
        for y in (cy - 4)...(cy + 4) { for x in (cx - 4)...(cx + 4) { meters[y * Self.width + x] = .nan } }
        let depth = DepthMap(width: Self.width, height: Self.height, source: "Test", meters: meters)
        #expect(kept(card, in: depth))
    }

    @Test func aCircleWithoutDepthIsKept() {
        #expect(kept(card, in: map(filament: 0.27, patch: .nan, at: card.center)))
    }

    @Test func medianIgnoresMissingPixelsAndOutliers() {
        // Nine pixels: five at 0.30, one at 5 m, three missing.
        let meters: [Float] = [0.30, 0.30, .nan,
                               0.30, 5.00, 0.30,
                               .nan, 0.30, .nan]
        let median = ColorCaptureDepth.medianDepth(meters, width: 3, height: 3, center: CGPoint(x: 0.5, y: 0.5),
                                                   radiusFraction: 0.75)
        #expect(median == Double(Float(0.30)))
    }

    @Test func aCircleSmallerThanAPixelReadsThePixelUnderItsCentre() {
        let meters: [Float] = [1, 2, 3, 4]
        let median = ColorCaptureDepth.medianDepth(meters, width: 2, height: 2, center: CGPoint(x: 0.9, y: 0.9),
                                                   radiusFraction: 0.01)
        #expect(median == 4)
    }

    @Test func mostlyMissingDepthHasNoMedian() {
        let meters: [Float] = [0.3, .nan, .nan, .nan]
        #expect(ColorCaptureDepth.medianDepth(meters, width: 2, height: 2, center: CGPoint(x: 0.5, y: 0.5),
                                              radiusFraction: 1) == nil)
    }
}
