//
//  CardPatchFinderFixtureTests.swift
//  SpoolKidTests
//
//  Purpose: Runs CardPatchFinder on the owner's saved frames (colorframe-*.plist in
//  Fixtures/ColorCapture): for every circle the owner placed, a circle of the same
//  role must be found whose mean luminance is nearest (in log terms) to that owner circle among the frame's owner circles, that is, on the same card; ratio and centre distance are only logged.
//  Also: every owner circle is used in review.
//

//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

#if DEBUG
import CoreGraphics
import Foundation
import Testing
@testable import SpoolKid

private final class FixtureBundleToken {}

struct CardPatchFinderFixtureTests {

    /// A new circle on screen is 22 pt; on a 390 pt wide screen that is this share of the image width.
    static let fingertipRadius = 22.0 / 390

    @Test func findsTheOwnersCircles() throws {
        let bundle = Bundle(for: FixtureBundleToken.self)
        let urls = (bundle.urls(forResourcesWithExtension: "plist", subdirectory: nil) ?? [])
            .filter { $0.lastPathComponent.hasPrefix("colorframe-") }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        if urls.isEmpty {
            Issue.record("No colorframe-*.plist fixtures in the test bundle; the test would pass vacuously.")
            return
        }
        var evaluated = 0
        for url in urls {
            let fixture = try ColorCaptureFixture.decoded(from: Data(contentsOf: url))
            guard let expected = fixture.circles, !expected.isEmpty else { continue }
            evaluated += 1
            let aspect = Double(fixture.height) / Double(fixture.width)
            let found = CardPatchFinder.circles(in: fixture.grid, anchors: fixture.cardCandidates,
                                                sampleCenter: fixture.circleCenter,
                                                sampleRadiusFraction: fixture.radiusFraction,
                                                maxRadiusFraction: Self.fingertipRadius)
            let grid = fixture.grid
            func meanLuminance(_ circle: PatchCircle) -> Double {
                ColorSampler.mean(grid.pixels(inCircleCenter: circle.center, radiusFraction: circle.radius)).luminance
            }
            let owners = expected.map { (circle: $0, luminance: meanLuminance($0)) }
            for owner in owners {
                // The owner's spot within a card is arbitrary and a card can carry a gradient: a found circle
                // is on the same card when its luminance is nearer (in log terms) to this owner circle than
                // to any other owner circle of the frame.
                let match = found.first { candidate in
                    guard candidate.role == owner.circle.role else { return false }
                    let luminance = meanLuminance(candidate)
                    func gap(_ other: Double) -> Double { abs(log(max(luminance, 1e-9) / max(other, 1e-9))) }
                    return owners.allSatisfy { gap(owner.luminance) <= gap($0.luminance) }
                }
                if let candidate = match {
                    let dx = Double(candidate.center.x - owner.circle.center.x)
                    let dy = Double(candidate.center.y - owner.circle.center.y) * aspect
                    NSLog("%@ %@: luminance ratio %.2f, centre distance %.3f (owner radius %.3f)", url.lastPathComponent,
                          owner.circle.role.rawValue, meanLuminance(candidate) / max(owner.luminance, 1e-9),
                          (dx * dx + dy * dy).squareRoot(), owner.circle.radius)
                } else {
                    let roles = found.map { "\($0.role.rawValue)@\(String(format: "%.2f,%.2f lum %.4f", $0.center.x, $0.center.y, meanLuminance($0)))" }
                    Issue.record("\(url.lastPathComponent): no \(owner.circle.role.rawValue) circle on the owner's card (owner luminance \(String(format: "%.4f", owner.luminance))); found \(roles)")
                }
            }
        }
        if evaluated == 0 { Issue.record("No fixture with owner circles was evaluated.") }
    }

    /// Every circle the owner placed is used in review: none is reported as off its card (the dim
    /// black card of 203935 is noisier than the live rule allows).
    @Test func ownersCirclesAreAllUsedInReview() throws {
        let bundle = Bundle(for: FixtureBundleToken.self)
        let urls = (bundle.urls(forResourcesWithExtension: "plist", subdirectory: nil) ?? [])
            .filter { $0.lastPathComponent.hasPrefix("colorframe-") }
        #expect(!urls.isEmpty)
        for url in urls {
            let fixture = try ColorCaptureFixture.decoded(from: Data(contentsOf: url))
            guard let circles = fixture.circles, !circles.isEmpty else { continue }
            let reading = ColorCaptureReading.make(grid: fixture.grid, circleCenter: fixture.circleCenter,
                                                   radiusFraction: fixture.radiusFraction, circles: circles)
            let offCard = reading?.notes.filter { if case .circleNotOnCard = $0 { return true } else { return false } } ?? []
            #expect(offCard.isEmpty, "\(url.lastPathComponent): \(offCard)")
            #expect(reading?.correctedHex != nil, "\(url.lastPathComponent)")
        }
    }
}
#endif
