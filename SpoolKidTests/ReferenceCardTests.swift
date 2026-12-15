//
//  ReferenceCardTests.swift
//  SpoolKidTests
//
//  Purpose: Tests for the reference card: the uniform-and-neutral patch rule
//  (rejecting coloured and textured patches, accepting colour casts), the lenient
//  rule for placed circles (noise, sheen, warm light and glare pass; edges and color do not), and the
//  white-balance and brightness correction from the card's role-labelled patches (the three-point map, the
//  two-point stretch, and white balance only).
//

//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

import Testing
@testable import SpoolKid

/// A neutral grey level as a linear color.
nonisolated func grey(_ level: Double) -> LinearRGB {
    LinearRGB(r: level, g: level, b: level)
}

struct ReferenceCardTests {

    // MARK: - NeutralPatch

    @Test func uniformGreyIsNeutral() {
        let mean = NeutralPatch.uniformNeutralMean(of: Array(repeating: grey(0.18), count: 50))
        #expect(abs((mean?.g ?? 0) - 0.18) < 0.005)
    }

    @Test func coloredPatchIsNotNeutral() {
        #expect(NeutralPatch.uniformNeutralMean(of: Array(repeating: LinearRGB(hex: "D9622B")!, count: 50)) == nil)
    }

    @Test func texturedPatchIsNotUniform() {
        let pixels = (0..<50).map { grey($0.isMultiple(of: 2) ? 0.05 : 0.5) }
        #expect(NeutralPatch.uniformNeutralMean(of: pixels) == nil)
    }

    @Test func warmCastPatchIsStillNeutral() {           // grey × (1.2, 1.0, 0.8)
        let cast = LinearRGB(r: 0.12 * 1.2, g: 0.12, b: 0.12 * 0.8)
        #expect(NeutralPatch.uniformNeutralMean(of: Array(repeating: cast, count: 50)) != nil)
    }

    @Test func darkTintedPatchWithinAbsoluteSpreadIsNeutral() {   // spread 0.013 < 0.02 below luminance 0.05
        let tinted = LinearRGB(r: 0.035, g: 0.03, b: 0.022)
        #expect(NeutralPatch.uniformNeutralMean(of: Array(repeating: tinted, count: 50)) != nil)
    }

    @Test func darkSaturatedPatchIsNotNeutral() {
        #expect(NeutralPatch.uniformNeutralMean(of: Array(repeating: LinearRGB(r: 0.2, g: 0, b: 0), count: 50)) == nil)
    }

    @Test func emptyPatchIsNotNeutral() {
        #expect(NeutralPatch.uniformNeutralMean(of: []) == nil)
    }

    // MARK: - Placed circles

    @Test func placedNoisyBlackIsUsed() {
        // A black card in dim light: luminance about 0.005 with ±30 % noise, far beyond the strict 10 %.
        let pixels = (0..<60).map { grey([0.0035, 0.005, 0.0065][$0 % 3]) }
        #expect(NeutralPatch.uniformNeutralMean(of: pixels) == nil)
        let mean = NeutralPatch.placedMean(of: pixels)
        #expect(abs((mean?.g ?? 0) - 0.005) < 0.0005)
    }

    @Test func placedBlackWithSheenIsUsed() {
        // Half the circle on a soft reflection: 0.008 and 0.02 are a step, but too small to be a card edge.
        let pixels = (0..<60).map { grey($0 < 30 ? 0.008 : 0.02) }
        #expect(NeutralPatch.placedMean(of: pixels) != nil)
    }

    @Test func placedGreyUnderWarmRoomLightIsUsed() {   // relative chroma 0.45: refused by the live rule
        let warm = LinearRGB(r: 0.20, g: 0.15, b: 0.11)
        #expect(NeutralPatch.uniformNeutralMean(of: Array(repeating: warm, count: 50)) == nil)
        let mean = NeutralPatch.placedMean(of: Array(repeating: warm, count: 50))
        #expect(abs((mean?.r ?? 0) - 0.20) < 1e-9 && abs((mean?.b ?? 0) - 0.11) < 1e-9)
    }

    @Test func placedGreyWithGlareSpecksUsesTheCard() {
        let pixels = (0..<100).map { grey($0 < 5 ? 0.99 : 0.18) }
        let mean = NeutralPatch.placedMean(of: pixels)
        #expect(abs((mean?.g ?? 0) - 0.18) < 0.001)
    }

    @Test func placedCircleOnACardEdgeIsRefused() {
        let pixels = (0..<60).map { grey($0 < 30 ? 0.18 : 0.012) }
        #expect(NeutralPatch.placedMean(of: pixels) == nil)
    }

    @Test func placedCircleOnColoredSurfaceIsRefused() {   // wood, about C89A5E
        #expect(NeutralPatch.placedMean(of: Array(repeating: LinearRGB(hex: "C89A5E")!, count: 50)) == nil)
        #expect(NeutralPatch.placedMean(of: []) == nil)
    }

    @Test func zeroBlackPatchStillCorrectsFromGreyAndWhite() {   // black at exactly zero, grey 0.18, white 0.60
        let labelled = [RolePatch(role: .black, color: grey(0)),
                        RolePatch(role: .grey, color: grey(0.18)),
                        RolePatch(role: .white, color: grey(0.6))]
        let r = ColorCorrection.correct(LinearRGB(r: 0.3, g: 0.2, b: 0.1), patches: labelled)
        // Black is dropped; white and grey, role-known by label, still fix the brightness.
        #expect(r?.notes == [.tooDark])
        #expect(r?.correctedBrightness == true)
    }

    // MARK: - ColorCorrection

    @Test func singlePatchNeutralisesItsOwnCast() {
        let cast = LinearRGB(r: 0.25, g: 0.18, b: 0.12)
        let r = ColorCorrection.correct(cast, patches: [RolePatch(role: .grey, color: cast)])!
        #expect(abs(r.color.r - r.color.g) < 1e-3 && abs(r.color.g - r.color.b) < 1e-3)
        #expect(abs(r.color.luminance - cast.luminance) < 1e-3)
        #expect(!r.correctedBrightness)
    }

    @Test func threePatchesFixBrightness() {
        let card = [RolePatch(role: .black, color: grey(0.02)),
                    RolePatch(role: .grey, color: grey(0.12)),
                    RolePatch(role: .white, color: grey(0.6))]
        #expect(abs(ColorCorrection.correct(grey(0.6), patches: card)!.color.g - 0.90) < 0.005)
        #expect(abs(ColorCorrection.correct(grey(0.02), patches: card)!.color.g - 0.031) < 0.005)
        #expect(abs(ColorCorrection.correct(grey(0.12), patches: card)!.color.g - 0.18) < 0.01)
    }

    @Test func patchOrderDoesNotMatter() {               // labels, not array position, give the roles
        let card = [RolePatch(role: .white, color: grey(0.6)),
                    RolePatch(role: .black, color: grey(0.02)),
                    RolePatch(role: .grey, color: grey(0.12))]
        let r = ColorCorrection.correct(grey(0.12), patches: card)!
        #expect(abs(r.color.g - 0.18) < 0.01)
        #expect(r.correctedBrightness)
        #expect(r.notes.isEmpty)
    }

    @Test func clippedWhiteStillCorrectsBrightnessFromGreyAndBlack() {
        let card = [RolePatch(role: .black, color: grey(0.02)),
                    RolePatch(role: .grey, color: grey(0.12)),
                    RolePatch(role: .white, color: grey(1))]
        let greyResult = ColorCorrection.correct(grey(0.12), patches: card)!
        #expect(abs(greyResult.color.g - 0.18) < 0.01)
        #expect(greyResult.correctedBrightness)
        #expect(greyResult.notes == [.clipped])
        let black = ColorCorrection.correct(grey(0.02), patches: card)!
        #expect(abs(black.color.g - 0.031) < 0.005)
    }

    @Test func tooDarkBlackStillCorrectsBrightnessFromWhiteAndGrey() {
        let card = [RolePatch(role: .black, color: grey(0.001)),
                    RolePatch(role: .grey, color: grey(0.12)),
                    RolePatch(role: .white, color: grey(0.6))]
        let white = ColorCorrection.correct(grey(0.6), patches: card)!
        #expect(abs(white.color.g - 0.90) < 0.01)
        #expect(white.correctedBrightness)
        #expect(white.notes == [.tooDark])
        let greyResult = ColorCorrection.correct(grey(0.12), patches: card)!
        #expect(abs(greyResult.color.g - 0.18) < 0.01)
    }

    @Test func loneDarkPatchIsNotUsedForWhiteBalance() {
        let dark = RolePatch(role: .black, color: LinearRGB(r: 0.03, g: 0.03, b: 0.03))   // above the too-dark level, below the lone floor
        #expect(ColorCorrection.correct(LinearRGB(r: 0.3, g: 0.2, b: 0.1), patches: [dark]) == nil)
        #expect(ColorCorrection.droppedNotes(for: [dark]) == [.tooDark])
    }

    @Test func zeroChannelPatchIsTooDark() {
        let card = [RolePatch(role: .grey, color: grey(0.18)),
                    RolePatch(role: .white, color: LinearRGB(r: 0.5, g: 0, b: 0))]
        let r = ColorCorrection.correct(grey(0.18), patches: card)!
        #expect(r.notes == [.tooDark])
        #expect(!r.correctedBrightness)
    }

    @Test func noUsablePatchIsNil() {
        #expect(ColorCorrection.correct(LinearRGB(r: 0.3, g: 0.2, b: 0.1),
                                        patches: [RolePatch(role: .black, color: grey(0.001))]) == nil)
    }

    // Three-point map: per channel, after white balance, through (black, 0.031), (grey, 0.18), (white, 0.90).

    @Test func threePatchesPinMidtones() {               // per-channel cast, the three points land exactly
        let cast = { (v: Double) in LinearRGB(r: v * 1.2, g: v, b: v * 0.8) }
        let card = [RolePatch(role: .black, color: cast(0.03)),
                    RolePatch(role: .grey, color: cast(0.10)),
                    RolePatch(role: .white, color: cast(0.70))]
        for (input, nominal) in [(0.03, 0.031), (0.10, 0.18), (0.70, 0.90)] {
            let c = ColorCorrection.correct(cast(input), patches: card)!.color
            #expect(abs(c.r - nominal) < 1e-3 && abs(c.g - nominal) < 1e-3 && abs(c.b - nominal) < 1e-3)
        }
    }

    @Test func threePointMapIsPiecewiseBetweenPoints() {
        // Input 0.06 lies between black 0.02 and grey 0.10:
        // 0.031 + (0.06 − 0.02) · (0.18 − 0.031) / (0.10 − 0.02) = 0.1055.
        let card = [RolePatch(role: .black, color: grey(0.02)),
                    RolePatch(role: .grey, color: grey(0.10)),
                    RolePatch(role: .white, color: grey(0.60))]
        let c = ColorCorrection.correct(grey(0.06), patches: card)!.color
        #expect(abs(c.g - 0.1055) < 1e-3)
    }

    @Test func threePointMapExtendsAboveWhite() {
        // Input 0.70 lies above white 0.60: 0.18 + (0.70 − 0.10) · (0.90 − 0.18) / (0.60 − 0.10) = 1.044, clamped to 1.
        let card = [RolePatch(role: .black, color: grey(0.02)),
                    RolePatch(role: .grey, color: grey(0.10)),
                    RolePatch(role: .white, color: grey(0.60))]
        let c = ColorCorrection.correct(grey(0.70), patches: card)!.color
        #expect(c.g == 1.0)
    }

    @Test func labelsOutOfOrderGivesWhiteBalanceOnly() {  // black 0.5 is brighter than grey 0.1
        let card = [RolePatch(role: .black, color: grey(0.5)),
                    RolePatch(role: .grey, color: grey(0.1)),
                    RolePatch(role: .white, color: grey(0.6))]
        let r = ColorCorrection.correct(LinearRGB(r: 0.3, g: 0.2, b: 0.1), patches: card)!
        #expect(r.notes == [.labelsOutOfOrder])
        #expect(!r.correctedBrightness)
    }

    @Test func nearEqualCirclesGiveWhiteBalanceOnly() {  // two circles on the same patch
        let card = [RolePatch(role: .grey, color: grey(0.600)),
                    RolePatch(role: .white, color: grey(0.601))]
        let r = ColorCorrection.correct(LinearRGB(r: 0.3, g: 0.2, b: 0.1), patches: card)!
        #expect(r.notes == [.labelsOutOfOrder])
        #expect(!r.correctedBrightness)
    }

    @Test func stepBelowOnePointFiveGivesWhiteBalanceOnly() {
        let card = [RolePatch(role: .black, color: grey(0.10)),
                    RolePatch(role: .white, color: grey(0.14))]  // 1.4x
        let r = ColorCorrection.correct(LinearRGB(r: 0.3, g: 0.2, b: 0.1), patches: card)!
        #expect(r.notes == [.labelsOutOfOrder])
        #expect(!r.correctedBrightness)
    }

    @Test func greyNotAboveBlackInOneChannelFallsBackToWhiteBlack() {
        // Grey balances to neutral 0.0428 by its own gains; black's green channel balances to 0.0642,
        // above grey's 0.0428, so the three-point map is refused. The white-black stretch still runs.
        let card = [RolePatch(role: .black, color: LinearRGB(r: 0.02, g: 0.03, b: 0.02)),
                    RolePatch(role: .grey, color: LinearRGB(r: 0.10, g: 0.02, b: 0.10)),
                    RolePatch(role: .white, color: grey(0.6))]
        let black = ColorCorrection.correct(LinearRGB(r: 0.02, g: 0.03, b: 0.02), patches: card)!
        #expect(black.correctedBrightness)
        #expect(black.notes.isEmpty)
        #expect(abs(black.color.r - 0.031) < 1e-3 && abs(black.color.g - 0.031) < 1e-3 && abs(black.color.b - 0.031) < 1e-3)

        // The grey patch itself, fed through the white-black stretch (not the three-point map, which would give 0.18).
        // Balanced grey L = 0.042784; low (black) = (0.0085568, 0.064176, 0.0085568); high (white) = (0.256704, 1.28352, 0.256704).
        // r: 0.031 + (0.042784 − 0.0085568) · 0.869 / (0.256704 − 0.0085568) = 0.150868
        // g: 0.031 + (0.042784 − 0.064176) · 0.869 / (1.28352 − 0.064176) = 0.015754
        let greyResult = ColorCorrection.correct(LinearRGB(r: 0.10, g: 0.02, b: 0.10), patches: card)!
        #expect(greyResult.correctedBrightness)
        #expect(greyResult.notes.isEmpty)
        #expect(abs(greyResult.color.r - 0.150868) < 1e-3)
        #expect(abs(greyResult.color.g - 0.015754) < 1e-3)
        #expect(abs(greyResult.color.b - 0.150868) < 1e-3)
    }

    @Test func whiteNotAboveGreyInOneChannelFallsBackToWhiteBlack() {
        // Grey 0.18 neutral (gains 1), white (0.9, 0.10, 0.9): its green channel is below grey's, so the
        // three-point map is refused. Luminance order holds (0.18 × 1.5 < 0.328), black 0.02 is below both in every channel.
        // White-black stretch of grey 0.18: r = 0.031 + (0.18 − 0.02) · 0.869 / (0.9 − 0.02) = 0.189;
        // g = 0.031 + (0.18 − 0.02) · 0.869 / (0.10 − 0.02) = 1.769, clamped to 1.
        let card = [RolePatch(role: .black, color: grey(0.02)),
                    RolePatch(role: .grey, color: grey(0.18)),
                    RolePatch(role: .white, color: LinearRGB(r: 0.9, g: 0.10, b: 0.9))]
        let r = ColorCorrection.correct(grey(0.18), patches: card)!
        #expect(r.correctedBrightness)
        #expect(r.notes.isEmpty)
        #expect(abs(r.color.r - 0.189) < 1e-3)
        #expect(r.color.g == 1.0)
    }

    @Test func inputBelowBlackExtendsTheLowerSegmentAndClamps() {
        // Card black 0.02, grey 0.10, white 0.60 (as in threePointMapIsPiecewiseBetweenPoints).
        // Lower segment slope: (0.18 − 0.031) / (0.10 − 0.02) = 1.8625.
        // Input 0.01: 0.031 + (0.01 − 0.02) · 1.8625 = 0.012375 (extends below the nominal black, not clipped to 0.031).
        // Input 0.0: 0.031 − 0.02 · 1.8625 = −0.00625, clamped to 0.
        let card = [RolePatch(role: .black, color: grey(0.02)),
                    RolePatch(role: .grey, color: grey(0.10)),
                    RolePatch(role: .white, color: grey(0.60))]
        let mid = ColorCorrection.correct(grey(0.01), patches: card)!.color
        #expect(abs(mid.g - 0.012375) < 1e-4)
        let zero = ColorCorrection.correct(grey(0.0), patches: card)!.color
        #expect(zero.g == 0)
    }
}
