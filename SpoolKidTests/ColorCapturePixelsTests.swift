//
//  ColorCapturePixelsTests.swift
//  SpoolKidTests
//
//  Purpose: Tests for the color-capture pixel model: sRGB round trips through
//  LinearRGB, circular sampling, per-pixel averaging
//  and the aspect-fill view ⇄ image mapping.
//

//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

import Testing
import CoreGraphics
@testable import SpoolKid

struct ColorCapturePixelsTests {

    // MARK: - LinearRGB

    @Test func linearRoundTripsHex() {
        for hex in ["000000", "FFFFFF", "D9622B", "141414", "808080"] {
            #expect(LinearRGB(hex: hex)?.hex == hex)
        }
    }

    @Test func linearRejectsInvalidHex() {
        #expect(LinearRGB(hex: "xyz") == nil)
    }

    @Test func encodedInvertsLinearized() {
        for v in stride(from: 0.0, through: 1.0, by: 0.05) {
            #expect(abs(ColorMatching.encoded(ColorMatching.linearized(v)) - v) < 1e-9)
        }
    }

    @Test func luminanceAndChromaOfPrimaries() {
        let red = LinearRGB(r: 1, g: 0, b: 0)
        #expect(abs(red.luminance - 0.2126) < 1e-9)
        #expect(red.maxChannel == 1)
        #expect(red.chroma == 1)
        #expect(LinearRGB(r: 0, g: 0, b: 0).chroma == 0)
        #expect(LinearRGB(r: 0.5, g: 0.5, b: 0.5).chroma == 0)
    }

    // MARK: - PixelGrid sampling

    @Test func circleSamplesOnlyInside() {
        let grid = PixelGrid(width: 10, height: 10, pixels: Array(repeating: LinearRGB(r: 0.5, g: 0.5, b: 0.5), count: 100))
        let inside = grid.pixels(inCircleCenter: CGPoint(x: 0.5, y: 0.5), radiusFraction: 0.2)   // radius 2 px
        #expect((9...16).contains(inside.count))
    }

    @Test func circleClippedAtEdge() {
        let grid = PixelGrid(width: 10, height: 10, pixels: Array(repeating: LinearRGB(r: 0.5, g: 0.5, b: 0.5), count: 100))
        let corner = grid.pixels(inCircleCenter: CGPoint(x: 0, y: 0), radiusFraction: 0.2)
        let centered = grid.pixels(inCircleCenter: CGPoint(x: 0.5, y: 0.5), radiusFraction: 0.2)
        #expect(!corner.isEmpty && corner.count < centered.count)
        #expect(grid.pixels(inCircleCenter: CGPoint(x: 3, y: 3), radiusFraction: 0.2).isEmpty)
    }

    @Test func averageIsPerPixelMean() {
        let a = PixelGrid(width: 1, height: 1, pixels: [LinearRGB(r: 0.2, g: 0.4, b: 0.6)])
        let b = PixelGrid(width: 1, height: 1, pixels: [LinearRGB(r: 0.4, g: 0.6, b: 0.8)])
        let mean = PixelGrid.average([a, b])!.pixels[0]
        #expect(abs(mean.r - 0.3) < 1e-9 && abs(mean.g - 0.5) < 1e-9 && abs(mean.b - 0.7) < 1e-9)
        #expect(PixelGrid.average([]) == nil)
    }

    @Test func averageRejectsMismatchedSizes() {
        let a = PixelGrid(width: 1, height: 1, pixels: [LinearRGB(r: 0, g: 0, b: 0)])
        let b = PixelGrid(width: 2, height: 1, pixels: [LinearRGB(r: 0, g: 0, b: 0), LinearRGB(r: 0, g: 0, b: 0)])
        #expect(PixelGrid.average([a, b]) == nil)
    }

    // MARK: - AspectFillMapping

    @Test func aspectFillCenterMapsToCenter() {
        let m = AspectFillMapping(viewSize: CGSize(width: 390, height: 844), imageSize: CGSize(width: 720, height: 1280))
        let p = m.imagePoint(fromView: CGPoint(x: 195, y: 422))
        #expect(abs(p.x - 0.5) < 1e-6 && abs(p.y - 0.5) < 1e-6)
    }

    @Test func aspectFillCropsSides() {
        // scale = max(390/720, 844/1280) = 0.659375; shown width 474.75; x offset −42.375
        let m = AspectFillMapping(viewSize: CGSize(width: 390, height: 844), imageSize: CGSize(width: 720, height: 1280))
        let p = m.imagePoint(fromView: .zero)
        #expect(abs(p.x - 42.375 / 474.75) < 1e-6 && abs(p.y) < 1e-6)
        let back = m.viewPoint(fromImage: p)
        #expect(abs(back.x) < 1e-6 && abs(back.y) < 1e-6)
        #expect(abs(m.imageWidthFraction(fromViewLength: 47.475) - 0.1) < 1e-6)
    }

    // MARK: - Non-finite and degenerate input

    @Test func hexTreatsNonFiniteChannelsAsZero() {
        #expect(LinearRGB(r: .nan, g: .infinity, b: 0).hex == "000000")
    }

    @Test func circleWithNonFiniteOrHugeCenterSamplesNothing() {
        let grid = PixelGrid(width: 10, height: 10, pixels: Array(repeating: LinearRGB(r: 0.5, g: 0.5, b: 0.5), count: 100))
        #expect(grid.pixels(inCircleCenter: CGPoint(x: CGFloat.nan, y: 0.5), radiusFraction: 0.2).isEmpty)
        #expect(grid.pixels(inCircleCenter: CGPoint(x: 0.5, y: CGFloat.infinity), radiusFraction: 0.2).isEmpty)
        #expect(grid.pixels(inCircleCenter: CGPoint(x: 0.5, y: 0.5), radiusFraction: .nan).isEmpty)
        #expect(grid.pixels(inCircleCenter: CGPoint(x: 1e300, y: 0.5), radiusFraction: 0.2).isEmpty)
    }

    @Test func degenerateAspectFillReturnsZeroNotNaN() {
        let zeroView = AspectFillMapping(viewSize: .zero, imageSize: CGSize(width: 720, height: 1280))
        #expect(zeroView.imagePoint(fromView: CGPoint(x: 10, y: 10)) == .zero)
        #expect(zeroView.viewPoint(fromImage: CGPoint(x: 0.5, y: 0.5)) == .zero)
        #expect(zeroView.imageWidthFraction(fromViewLength: 10) == 0)

        let emptyImage = AspectFillMapping(viewSize: CGSize(width: 390, height: 844), imageSize: .zero)
        #expect(emptyImage.imagePoint(fromView: .zero) == .zero)
    }

    // MARK: - Zoom and pan

    private static let zoomView = CGSize(width: 390, height: 844)
    private static let zoomImage = CGSize(width: 720, height: 1280)

    @Test func zoomedMappingRoundTrips() {
        let m = AspectFillMapping(viewSize: Self.zoomView, imageSize: Self.zoomImage,
                                  zoom: 2.5, pan: CGSize(width: 10, height: -20))
        let p = CGPoint(x: 0.4, y: 0.7)
        let back = m.imagePoint(fromView: m.viewPoint(fromImage: p))
        #expect(abs(back.x - p.x) < 1e-9 && abs(back.y - p.y) < 1e-9)
        // The view centre shows the image centre shifted by the pan.
        let c = m.viewPoint(fromImage: CGPoint(x: 0.5, y: 0.5))
        #expect(abs(c.x - (195 + 10)) < 1e-9 && abs(c.y - (422 - 20)) < 1e-9)
    }

    @Test func zoomHalvesImageWidthFraction() {
        let one = AspectFillMapping(viewSize: Self.zoomView, imageSize: Self.zoomImage)
        let two = AspectFillMapping(viewSize: Self.zoomView, imageSize: Self.zoomImage, zoom: 2)
        #expect(abs(two.imageWidthFraction(fromViewLength: 22) - one.imageWidthFraction(fromViewLength: 22) / 2) < 1e-12)
        #expect(two.unzoomed == one)
    }

    @Test func clampedPanKeepsPhotoCovering() {
        // At 2x the photo is 949.5 × 1688 pt in a 390 × 844 view: pan up to 279.75 and 422.
        let clamped = AspectFillMapping.clampedPan(CGSize(width: 900, height: -900), zoom: 2,
                                                   viewSize: Self.zoomView, imageSize: Self.zoomImage)
        #expect(abs(clamped.width - 279.75) < 1e-9 && abs(clamped.height + 422) < 1e-9)
        let m = AspectFillMapping(viewSize: Self.zoomView, imageSize: Self.zoomImage, zoom: 2, pan: clamped)
        let v = m.visibleImageRect
        #expect(v.minX >= -1e-9 && v.maxX <= 1 + 1e-9 && v.minY >= -1e-9 && v.maxY <= 1 + 1e-9)
        // At 1x the photo still overflows horizontally (aspect fill), so only that crop can pan.
        let one = AspectFillMapping.clampedPan(CGSize(width: 900, height: 900), zoom: 1,
                                               viewSize: Self.zoomView, imageSize: Self.zoomImage)
        #expect(abs(one.width - 42.375) < 1e-9 && one.height == 0)
    }

    @Test func visibleImageRectShrinksWithZoom() {
        let one = AspectFillMapping(viewSize: Self.zoomView, imageSize: Self.zoomImage).visibleImageRect
        let two = AspectFillMapping(viewSize: Self.zoomView, imageSize: Self.zoomImage, zoom: 2).visibleImageRect
        #expect(abs(two.width - one.width / 2) < 1e-9 && abs(two.height - one.height / 2) < 1e-9)
    }
}
