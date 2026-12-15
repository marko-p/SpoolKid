//
//  ColorCaptureFixtureTests.swift
//  SpoolKidTests
//
//  Purpose: Tests for the DEBUG color-capture fixture: the Float32 pixel
//  round trip and that a saved fixture reproduces its reading.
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

struct ColorCaptureFixtureTests {

    static let quad = Quad(
        topLeft: CGPoint(x: 0.1, y: 0.1), topRight: CGPoint(x: 0.4, y: 0.1),
        bottomRight: CGPoint(x: 0.4, y: 0.3), bottomLeft: CGPoint(x: 0.1, y: 0.3))

    @Test func fixtureRoundTripsGridWithinFloat32() throws {
        let grid = PixelGrid(width: 3, height: 2, pixels: (0..<6).map { LinearRGB(r: Double($0) / 7, g: 0.123456789, b: 1) })
        let fixture = ColorCaptureFixture(grid: grid, image: nil, circleCenter: CGPoint(x: 0.5, y: 0.4),
                                          radiusFraction: 0.1, cardCandidates: [Self.quad])
        let back = try ColorCaptureFixture.decoded(from: fixture.encoded())
        #expect(back.version == 1 && back.width == 3 && back.height == 2)
        #expect(back.cardCandidates == [Self.quad] && back.circleCenter == CGPoint(x: 0.5, y: 0.4))
        #expect(back.grid.pixels.count == grid.pixels.count)
        for (a, b) in zip(back.grid.pixels, grid.pixels) {
            #expect(abs(a.g - b.g) < 1e-6 && abs(a.r - b.r) < 1e-6)
        }
    }

    @Test func fixtureWithoutCirclesStillDecodes() throws {
        let grid = PixelGrid(width: 2, height: 2, pixels: Array(repeating: LinearRGB(r: 0.5, g: 0.5, b: 0.5), count: 4))
        let fixture = ColorCaptureFixture(grid: grid, image: nil, circleCenter: CGPoint(x: 0.5, y: 0.5),
                                          radiusFraction: 0.1, cardCandidates: [])
        // A version-1 file saved before circles existed has no "circles" key.
        let data = try fixture.encoded()
        var plist = try #require(PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
        #expect(plist["circles"] == nil)
        plist["version"] = 1
        let old = try PropertyListSerialization.data(fromPropertyList: plist, format: .binary, options: 0)
        let back = try ColorCaptureFixture.decoded(from: old)
        #expect(back.circles == nil && back.width == 2)

        var withCircles = fixture
        withCircles.circles = [PatchCircle(center: CGPoint(x: 0.2, y: 0.3), radius: 0.05, role: .grey)]
        #expect(try ColorCaptureFixture.decoded(from: withCircles.encoded()).circles == withCircles.circles)
    }

    @Test func fixtureReproducesTheReading() throws {
        let fixture = ColorCaptureFixture(grid: ReadingScene.scene, image: nil, circleCenter: ReadingScene.circleCenter,
                                          radiusFraction: ReadingScene.radius, cardCandidates: [])
        let back = try ColorCaptureFixture.decoded(from: fixture.encoded())
        let a = ColorCaptureReading.make(grid: ReadingScene.scene, circleCenter: ReadingScene.circleCenter,
                                         radiusFraction: ReadingScene.radius, circles: [])
        let b = ColorCaptureReading.make(grid: back.grid, circleCenter: back.circleCenter,
                                         radiusFraction: back.radiusFraction, circles: [])
        #expect(a?.rawHex == b?.rawHex)
    }

    @Test func truncatedPixelsAreRejected() throws {
        var fixture = ColorCaptureFixture(grid: ReadingScene.scene, image: nil, circleCenter: ReadingScene.circleCenter,
                                          radiusFraction: ReadingScene.radius, cardCandidates: [])
        fixture.pixels = fixture.pixels.dropLast(4)
        #expect(throws: (any Error).self) {
            try ColorCaptureFixture.decoded(from: fixture.encoded())
        }
    }
}

struct ColorCaptureFixtureSourceTests {

    @Test func requestedNameReadsTheArgument() {
        #expect(ColorCaptureFixtureSource.requestedName(arguments: ["x", "-color_capture_fixture", "cast"]) == "cast")
        #expect(ColorCaptureFixtureSource.requestedName(arguments: ["x", "-color_capture_fixture"]) == nil)
        #expect(ColorCaptureFixtureSource.requestedName(arguments: ["x"]) == nil)
    }

    @Test func fixtureSceneHasThreePatchesWhereStated() throws {
        let grid = try #require(ColorCaptureFixtureScene.grid(named: "card"))
        #expect(grid.width == 120 && grid.height == 160)
        let white = ReadingScene.casted(LinearRGB(r: 0.60, g: 0.60, b: 0.60))
        // Pixel centers at normalized (0.25, 0.8): inside the white patch.
        let patch = grid[Int(0.25 * 120), Int(0.8 * 160)]
        #expect(abs(patch.luminance - white.luminance) < 1e-6)
        // Normalized (0.5, 0.3): plain cast background.
        let background = ReadingScene.casted(LinearRGB(hex: "D9622B")!)
        #expect(grid[Int(0.5 * 120), Int(0.3 * 160)] == background)
    }
}
#endif
