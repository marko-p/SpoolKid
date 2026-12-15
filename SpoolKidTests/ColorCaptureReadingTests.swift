//
//  ColorCaptureReadingTests.swift
//  SpoolKidTests
//
//  Purpose: Tests for one color-capture reading: the sampled circle, the optional
//  reference card (read through the card circles, and used to correct the sampled color),
//  the saved hex, and the notes that say what was not used.
//

//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

import Testing
import CoreGraphics
@testable import SpoolKid

/// 120×160 scene: the cast background with an optional three-band card.
nonisolated enum ReadingScene {

    /// Multiplies linear channels by the warm cast (1.2, 1.0, 0.8), clamped to 1.
    static func casted(_ c: LinearRGB) -> LinearRGB {
        LinearRGB(r: min(c.r * 1.2, 1), g: min(c.g * 1.0, 1), b: min(c.b * 0.8, 1))
    }

    static let background = casted(LinearRGB(hex: "D9622B")!)
    /// Three grey bands (0.02, 0.12, 0.60) under the same cast, darkest first.
    static let cardPatches = [0.02, 0.12, 0.60].map { casted(LinearRGB(r: $0, g: $0, b: $0)) }
    /// The same three bands labelled black, grey and white, as the reading labels them.
    static let cardRolePatches = [RolePatch(role: .black, color: cardPatches[0]),
                                  RolePatch(role: .grey, color: cardPatches[1]),
                                  RolePatch(role: .white, color: cardPatches[2])]

    /// Normalized rectangles, top-left origin.
    static let cardRect = CGRect(x: 0.05, y: 0.70, width: 0.40, height: 0.10)

    static let circleCenter = CGPoint(x: 0.5, y: 0.3)
    static let radius = 0.1

    static let scene = grid(card: cardRect, vertical: false, bands: cardPatches)

    /// Card circles on the three bands of `scene`, each well inside its band (band centres 0.117, 0.25, 0.383).
    static let blackCircle = PatchCircle(center: CGPoint(x: 0.1167, y: 0.75), radius: 0.02, role: .black)
    static let greyCircle = PatchCircle(center: CGPoint(x: 0.25, y: 0.75), radius: 0.02, role: .grey)
    static let whiteCircle = PatchCircle(center: CGPoint(x: 0.3833, y: 0.75), radius: 0.02, role: .white)
    static let cardCircles = [blackCircle, greyCircle, whiteCircle]

    /// A spot on the plain background, away from the card and the sample circle.
    static let backgroundSpot = CGPoint(x: 0.8, y: 0.9)

    static func quad(_ r: CGRect) -> Quad {
        Quad(topLeft: CGPoint(x: r.minX, y: r.minY),
             topRight: CGPoint(x: r.maxX, y: r.minY),
             bottomRight: CGPoint(x: r.maxX, y: r.maxY),
             bottomLeft: CGPoint(x: r.minX, y: r.maxY))
    }

    /// Background everywhere; inside `card` the bands fill the long side, darkest first.
    static func grid(card: CGRect?, vertical: Bool, bands: [LinearRGB]) -> PixelGrid {
        let width = 120, height = 160
        var pixels: [LinearRGB] = []
        pixels.reserveCapacity(width * height)
        for y in 0..<height {
            for x in 0..<width {
                let nx = (CGFloat(x) + 0.5) / CGFloat(width)
                let ny = (CGFloat(y) + 0.5) / CGFloat(height)
                var color = background
                if let card, nx >= card.minX, nx < card.maxX, ny >= card.minY, ny < card.maxY {
                    let t = vertical ? (ny - card.minY) / card.height : (nx - card.minX) / card.width
                    color = bands[min(Int(t * CGFloat(bands.count)), bands.count - 1)]
                }
                pixels.append(color)
            }
        }
        return PixelGrid(width: width, height: height, pixels: pixels)
    }
}

struct ColorCaptureReadingTests {

    /// The cast background with the cast removed, as the card correction maps it. Computed
    /// through the same correction, so it follows the three-point map rather than a pinned hex.
    private static let castRemovedExpectedHex =
        ColorCorrection.correct(ReadingScene.background, patches: ReadingScene.cardRolePatches)!.color.hex

    private func read(circles: [PatchCircle], grid: PixelGrid = ReadingScene.scene) -> ColorCaptureReading? {
        ColorCaptureReading.make(grid: grid, circleCenter: ReadingScene.circleCenter,
                                 radiusFraction: ReadingScene.radius, circles: circles)
    }

    @Test func threeCirclesSaveCorrected() {
        let r = read(circles: ReadingScene.cardCircles)!
        #expect(r.correctedHex == Self.castRemovedExpectedHex)
        #expect(r.savedHex == r.correctedHex)
        #expect(r.notes == [])
    }

    @Test func noCirclesSavesRaw() {
        let r = read(circles: [])!
        #expect(r.correctedHex == nil)
        #expect(r.savedHex == r.rawHex)
        #expect(r.rawHex == ReadingScene.background.hex)
        #expect(r.notes == [])
        #expect(!r.usedFallback)
    }

    @Test func circleOnBackgroundIsNotOnCard() {
        let stray = PatchCircle(center: ReadingScene.backgroundSpot, radius: 0.02, role: .grey)
        let r = read(circles: [ReadingScene.blackCircle, stray, ReadingScene.whiteCircle])!
        #expect(r.notes == [.circleNotOnCard(.grey)])
        let twoPatches = [RolePatch(role: .black, color: ReadingScene.cardPatches[0]),
                          RolePatch(role: .white, color: ReadingScene.cardPatches[2])]
        #expect(r.correctedHex == ColorCorrection.correct(ReadingScene.background, patches: twoPatches)!.color.hex)
    }

    @Test func circleStraddlingCardEdgeIsNotUsed() {
        // Centred on the card's top edge: half on the card, half on the background.
        let edge = PatchCircle(center: CGPoint(x: 0.1833, y: 0.70), radius: 0.03, role: .grey)
        let r = read(circles: [ReadingScene.blackCircle, edge, ReadingScene.whiteCircle])!
        #expect(r.notes == [.circleNotOnCard(.grey)])
    }

    @Test func circleOverSampleIsNotUsed() {
        let over = PatchCircle(center: ReadingScene.circleCenter, radius: 0.02, role: .white)
        let r = read(circles: [over])!
        #expect(r.notes == [.circleCoversSample])
        #expect(r.correctedHex == nil)
        #expect(r.savedHex == r.rawHex)
    }

    @Test func notesFollowDisplayOrder() {
        // Black band zero (too dark), white band clipped, grey usable; a white circle over the
        // sample, and a black circle on the background.
        let black = LinearRGB(r: 0, g: 0, b: 0)
        let white = LinearRGB(r: 1, g: 1, b: 1)
        let grid = ReadingScene.grid(card: ReadingScene.cardRect, vertical: false,
                                     bands: [black, ReadingScene.cardPatches[1], white])
        let covering = PatchCircle(center: ReadingScene.circleCenter, radius: 0.02, role: .white)
        let stray = PatchCircle(center: ReadingScene.backgroundSpot, radius: 0.02, role: .black)
        let r = read(circles: [stray, ReadingScene.blackCircle, covering, ReadingScene.greyCircle, ReadingScene.whiteCircle],
                     grid: grid)!
        #expect(r.correctedHex != nil)
        #expect(r.notes == [.circleCoversSample, .circleNotOnCard(.black), .patchClipped, .patchTooDark])
    }

    @Test func labelsOutOfOrderIsNoted() {
        // Labels swapped: the circle labelled black sits on the white band and the one labelled white on the black band.
        let swapped = [PatchCircle(center: ReadingScene.blackCircle.center, radius: 0.02, role: .black),
                       ReadingScene.greyCircle,
                       PatchCircle(center: ReadingScene.whiteCircle.center, radius: 0.02, role: .white)]
        let grid = ReadingScene.grid(card: ReadingScene.cardRect, vertical: false,
                                     bands: [ReadingScene.cardPatches[2], ReadingScene.cardPatches[1], ReadingScene.cardPatches[0]])
        let r = read(circles: swapped, grid: grid)!
        #expect(r.correctedHex != nil)
        #expect(r.notes == [.labelsOutOfOrder])
    }

    @Test func circleOffImageIsNil() {
        #expect(ColorCaptureReading.make(grid: ReadingScene.scene, circleCenter: .init(x: 5, y: 5),
                                         radiusFraction: 0.1, circles: []) == nil)
    }
}
