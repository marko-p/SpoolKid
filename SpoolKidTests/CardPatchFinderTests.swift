//
//  CardPatchFinderTests.swift
//  SpoolKidTests
//
//  Purpose: Tests for live card detection from anchors: fanned separate cards found from
//  one anchor, a strip card, regions outside the search box or under the sample circle
//  ignored, cards far apart not taken as one set, no anchors, the role rules, and a rough
//  timing note on a live-sized grid.
//

//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

import CoreGraphics
import Foundation
import Testing
@testable import SpoolKid

struct CardPatchFinderTests {

    private static func grey(_ value: Double) -> LinearRGB { LinearRGB(r: value, g: value, b: value) }

    /// 120×160 on the orange background; rectangles are painted in order, later ones on top.
    private static func scene(_ rects: [(CGRect, LinearRGB)]) -> PixelGrid {
        let width = 120, height = 160
        var pixels: [LinearRGB] = []
        pixels.reserveCapacity(width * height)
        for y in 0..<height {
            for x in 0..<width {
                let point = CGPoint(x: (CGFloat(x) + 0.5) / CGFloat(width), y: (CGFloat(y) + 0.5) / CGFloat(height))
                var color = ReadingScene.background
                for (rect, fill) in rects where rect.contains(point) { color = fill }
                pixels.append(color)
            }
        }
        return PixelGrid(width: width, height: height, pixels: pixels)
    }

    private static let blackCard = CGRect(x: 0.05, y: 0.5, width: 0.35, height: 0.3)
    private static let greyCard = CGRect(x: 0.26, y: 0.5, width: 0.35, height: 0.3)
    private static let whiteCard = CGRect(x: 0.47, y: 0.5, width: 0.35, height: 0.3)
    private static let aside = CGPoint(x: 0.5, y: 0.15)

    private static func find(_ grid: PixelGrid, anchors: [Quad], sample: CGPoint = aside) -> [PatchCircle] {
        CardPatchFinder.circles(in: grid, anchors: anchors, sampleCenter: sample,
                                sampleRadiusFraction: 0.05, maxRadiusFraction: 0.1)
    }

    @Test func fannedThreeCardsFoundFromTopCardAnchor() {
        let grid = Self.scene([(Self.blackCard, Self.grey(0.03)), (Self.greyCard, Self.grey(0.18)), (Self.whiteCard, Self.grey(0.6))])
        let found = Self.find(grid, anchors: [ReadingScene.quad(Self.whiteCard)])
        #expect(found.map(\.role) == [.black, .grey, .white])
        // Each centre lies in its card's visible part (a card is covered from the right by the next).
        let visible = [CGRect(x: 0.05, y: 0.5, width: 0.21, height: 0.3), CGRect(x: 0.26, y: 0.5, width: 0.21, height: 0.3),
                       Self.whiteCard]
        for (circle, rect) in zip(found, visible) {
            #expect(rect.contains(circle.center))
        }
    }

    @Test func stripCardGivesThreeCircles() {
        let found = Self.find(ReadingScene.scene, anchors: [ReadingScene.quad(ReadingScene.cardRect)], sample: ReadingScene.circleCenter)
        #expect(found.map(\.role) == [.black, .grey, .white])
        let bandWidth = ReadingScene.cardRect.width / 3
        for (index, circle) in found.enumerated() {
            let band = CGRect(x: ReadingScene.cardRect.minX + bandWidth * Double(index), y: ReadingScene.cardRect.minY,
                              width: bandWidth, height: ReadingScene.cardRect.height)
            #expect(band.contains(circle.center))
        }
    }

    @Test func neutralAreaOutsideSearchBoxIsIgnored() {
        let wall = CGRect(x: 0, y: 0, width: 0.1, height: 0.2)
        let grid = Self.scene([(wall, Self.grey(0.3)), (Self.blackCard, Self.grey(0.03)), (Self.greyCard, Self.grey(0.18)),
                               (Self.whiteCard, Self.grey(0.6))])
        let found = Self.find(grid, anchors: [ReadingScene.quad(Self.whiteCard)], sample: CGPoint(x: 0.9, y: 0.1))
        #expect(found.count == 3)
        #expect(!found.contains { wall.contains($0.center) })
    }

    @Test func elongatedRegionRunningUnderTheSampleIsSkipped() {
        // A grey strip across the whole width at the sample's height: its centroid is far from the sample
        // but it touches the circle, so it might be the filament.
        let strip = CGRect(x: 0.05, y: 0.40, width: 0.9, height: 0.1)
        let card = CGRect(x: 0.3, y: 0.75, width: 0.3, height: 0.12)
        let grid = Self.scene([(strip, Self.grey(0.18)), (card, Self.grey(0.6))])
        let anchors = [ReadingScene.quad(card), ReadingScene.quad(strip)]
        let found = CardPatchFinder.circles(in: grid, anchors: anchors, sampleCenter: CGPoint(x: 0.9, y: 0.45),
                                            sampleRadiusFraction: 0.03, maxRadiusFraction: 0.1)
        #expect(found.map(\.role) == [.white])
        #expect(card.contains(found[0].center))
    }

    @Test func cardNearButNotTouchingTheSampleIsKept() {
        let card = CGRect(x: 0.3, y: 0.75, width: 0.3, height: 0.12)
        let grid = Self.scene([(card, Self.grey(0.6))])
        // Sample circle (radius 0.05 * 120 = 6 px) ends 2 px short of the card's top edge.
        let sample = CGPoint(x: 0.45, y: 0.75 - 8.0 / 160)
        let found = CardPatchFinder.circles(in: grid, anchors: [ReadingScene.quad(card)], sampleCenter: sample,
                                            sampleRadiusFraction: 0.05, maxRadiusFraction: 0.1)
        #expect(found.map(\.role) == [.white])
    }

    @Test func darkOnlyLadderIsNotACard() {
        let left = CGRect(x: 0.1, y: 0.6, width: 0.3, height: 0.2)
        let right = CGRect(x: 0.45, y: 0.6, width: 0.3, height: 0.2)
        let grid = Self.scene([(left, Self.grey(0.006)), (right, Self.grey(0.012))])
        let both = CGRect(x: 0.1, y: 0.6, width: 0.65, height: 0.2)
        #expect(Self.find(grid, anchors: [ReadingScene.quad(both)]).isEmpty)
    }

    @Test func regionUnderSampleCircleIsSkipped() {
        let bands = ReadingScene.cardPatches.map { Self.grey(($0.r + $0.g + $0.b) / 3) }
        let grid = ReadingScene.grid(card: ReadingScene.cardRect, vertical: false, bands: bands)
        let greyBandCentre = CGPoint(x: ReadingScene.greyCircle.center.x, y: 0.75)
        let found = Self.find(grid, anchors: [ReadingScene.quad(ReadingScene.cardRect)], sample: greyBandCentre)
        #expect(!found.map(\.role).contains(.grey))
        #expect(found.count == 2)
    }

    @Test func noAnchorsNoCircles() {
        #expect(Self.find(ReadingScene.scene, anchors: []).isEmpty)
    }

    @Test func nonFiniteAnchorGivesNoCircles() {
        let broken = Quad(topLeft: CGPoint(x: CGFloat.nan, y: 0), topRight: CGPoint(x: 1, y: 0),
                          bottomRight: CGPoint(x: 1, y: 1), bottomLeft: CGPoint(x: 0, y: 1))
        #expect(Self.find(ReadingScene.scene, anchors: [broken]).isEmpty)
    }

    @Test func cardsFarApartAreNotOneSet() {
        // A grey card top left and a white patch bottom right, 0.7 of the width apart: not held together,
        // so they are not one ladder (a bright wall and a shadow, say). One of them may stand alone.
        let grey = CGRect(x: 0.02, y: 0.05, width: 0.2, height: 0.15)
        let white = CGRect(x: 0.75, y: 0.8, width: 0.2, height: 0.15)
        let grid = Self.scene([(grey, Self.grey(0.18)), (white, Self.grey(0.6))])
        let found = Self.find(grid, anchors: [ReadingScene.quad(grey), ReadingScene.quad(white)], sample: CGPoint(x: 0.5, y: 0.45))
        #expect(found.count == 1)
    }

    @Test func cardsSideBySideAreOneSet() {
        let grey = CGRect(x: 0.2, y: 0.7, width: 0.2, height: 0.15)
        let white = CGRect(x: 0.45, y: 0.7, width: 0.2, height: 0.15)
        let grid = Self.scene([(grey, Self.grey(0.18)), (white, Self.grey(0.6))])
        let found = Self.find(grid, anchors: [ReadingScene.quad(grey), ReadingScene.quad(white)], sample: CGPoint(x: 0.5, y: 0.3))
        #expect(found.map(\.role) == [.grey, .white])
    }

    @Test func loneDarkRegionIsNotACard() {
        let phone = CGRect(x: 0.3, y: 0.6, width: 0.4, height: 0.2)
        let grid = Self.scene([(phone, Self.grey(0.003))])
        #expect(Self.find(grid, anchors: [ReadingScene.quad(phone)]).isEmpty)
        // A lone grey card just above the floor is still a card.
        let grey = Self.scene([(phone, Self.grey(0.18))])
        #expect(Self.find(grey, anchors: [ReadingScene.quad(phone)]).map(\.role) == [.grey])
    }

    @Test func anchorsOnNonNeutralObjectsGiveNoCircles() {
        // Anchors over the orange background and over a saturated red object: nothing neutral to find.
        let red = LinearRGB(r: 0.6, g: 0.02, b: 0.02)
        let box = CGRect(x: 0.3, y: 0.6, width: 0.4, height: 0.2)
        let grid = Self.scene([(box, red)])
        #expect(Self.find(grid, anchors: [ReadingScene.quad(box), ReadingScene.quad(CGRect(x: 0.1, y: 0.1, width: 0.2, height: 0.3))]).isEmpty)
    }

    @Test func twoRegionsRoleRules() {
        #expect(CardPatchFinder.roles(for: [0.02, 0.24]) == [.black, .white])
        #expect(CardPatchFinder.roles(for: [0.1, 0.5]) == [.grey, .white])
        #expect(CardPatchFinder.roles(for: [0.04, 0.2]) == [.black, .grey])
        #expect(CardPatchFinder.roles(for: [0.5]) == [.white])
        #expect(CardPatchFinder.roles(for: [0.2]) == [.grey])
        // And through the finder on two-band cards.
        for (bands, expected) in [([0.02, 0.24], [PatchRole.black, .white]),
                                  ([0.1, 0.5], [.grey, .white]),
                                  ([0.04, 0.2], [.black, .grey])] {
            let grid = ReadingScene.grid(card: ReadingScene.cardRect, vertical: false, bands: bands.map(Self.grey))
            let found = Self.find(grid, anchors: [ReadingScene.quad(ReadingScene.cardRect)], sample: ReadingScene.circleCenter)
            #expect(found.map(\.role) == expected)
        }
    }

    @Test func liveSizedGridFindsThreeCards() {
        let width = 180, height = 320
        var pixels = [LinearRGB](repeating: ReadingScene.background, count: width * height)
        for y in 160..<260 {
            for x in 20..<160 {
                pixels[y * width + x] = Self.grey(x < 70 ? 0.03 : (x < 115 ? 0.18 : 0.6))
            }
        }
        let grid = PixelGrid(width: width, height: height, pixels: pixels)
        let anchor = ReadingScene.quad(CGRect(x: 20.0 / 180, y: 160.0 / 320, width: 140.0 / 180, height: 100.0 / 320))
        let clock = ContinuousClock()
        var found: [PatchCircle] = []
        let elapsed = clock.measure {
            for _ in 0..<20 {
                found = CardPatchFinder.circles(in: grid, anchors: [anchor], sampleCenter: CGPoint(x: 0.5, y: 0.2),
                                                sampleRadiusFraction: 0.05, maxRadiusFraction: 0.056)
            }
        }
        #expect(found.count == 3)
        NSLog("CardPatchFinder 180x320 mean per frame: %@", "\(elapsed / 20)")
    }
}
