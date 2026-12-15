//
//  ColorCaptureReading.swift
//  SpoolKid
//
//  Purpose: One color-capture reading from a frozen image. Samples the circle,
//  and when card circles are placed over the reference card's patches, reads
//  those patches and corrects the sampled color with them. Reports what was not
//  used as notes. Pure functions; no UIKit.
//

//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

import CoreGraphics

// MARK: - ColorCaptureReading

nonisolated struct ColorCaptureReading: Equatable, Sendable {

    /// What the card or its patches did not contribute, in display order.
    nonisolated enum Note: Equatable, Sendable {
        /// A card circle overlaps the sample circle, so it was not used.
        case circleCoversSample
        /// A card circle straddles a card edge or is on something clearly colored, so it was not used.
        case circleNotOnCard(PatchRole)
        /// A card patch was clipped (blown highlight) and was not used.
        case patchClipped
        /// A card patch was too dark, or had a zero channel, and was not used.
        case patchTooDark
        /// The usable black, grey and white circles do not increase in brightness in that order.
        case labelsOutOfOrder
    }

    /// The sampled color, uppercase `RRGGBB`.
    let rawHex: String
    /// The card-corrected color; nil when no card was used.
    let correctedHex: String?
    /// Share of the sampled pixels dropped by `ColorSampler`.
    let ignoredFraction: Double
    /// True when every sampled pixel was dropped and the plain average was used.
    let usedFallback: Bool
    /// De-duplicated, in the order of `Note`.
    let notes: [Note]

    /// The hex to save: the corrected color when a card was used, else the raw one.
    var savedHex: String { correctedHex ?? rawHex }

    /// Reads the circle at `circleCenter` (normalized, top-left origin) with
    /// `radiusFraction` of the image width as radius. `circles` are the card circles
    /// the user placed; none gives a raw reading. Nil only when the circle covers no pixel.
    static func make(grid: PixelGrid, circleCenter: CGPoint, radiusFraction: Double, circles: [PatchCircle]) -> ColorCaptureReading? {
        let pixels = grid.pixels(inCircleCenter: circleCenter, radiusFraction: radiusFraction)
        guard let sample = ColorSampler.sample(pixels) else { return nil }
        let rawHex = sample.color.hex

        let imageAspect = Double(grid.height) / Double(grid.width)
        var coversSample = false
        var notOnCard: Set<PatchRole> = []
        var rolePatches: [RolePatch] = []
        for circle in circles {
            // A circle over the sample could be the filament itself, not the card.
            if circle.overlaps(center: circleCenter, radiusFraction: radiusFraction, imageAspect: imageAspect) {
                coversSample = true
                continue
            }
            let patchPixels = grid.pixels(inCircleCenter: circle.center, radiusFraction: circle.radius)
            guard let mean = NeutralPatch.placedMean(of: patchPixels) else {
                notOnCard.insert(circle.role)
                continue
            }
            rolePatches.append(RolePatch(role: circle.role, color: mean))
        }

        let result = ColorCorrection.correct(sample.color, patches: rolePatches)
        let patchNotes = result?.notes ?? ColorCorrection.droppedNotes(for: rolePatches)
        let notes = displayNotes(coversSample: coversSample, notOnCard: notOnCard, patchNotes: patchNotes)
        return ColorCaptureReading(rawHex: rawHex, correctedHex: result?.color.hex,
                                   ignoredFraction: sample.ignoredFraction,
                                   usedFallback: sample.usedFallback, notes: notes)
    }

    // MARK: - Private

    /// The notes in `Note` display order, each kind once.
    private static func displayNotes(coversSample: Bool, notOnCard: Set<PatchRole>,
                                     patchNotes: [ColorCorrection.PatchNote]) -> [Note] {
        var notes: [Note] = []
        if coversSample { notes.append(.circleCoversSample) }
        for role in [PatchRole.white, .grey, .black] where notOnCard.contains(role) {
            notes.append(.circleNotOnCard(role))
        }
        if patchNotes.contains(.clipped) { notes.append(.patchClipped) }
        if patchNotes.contains(.tooDark) { notes.append(.patchTooDark) }
        if patchNotes.contains(.labelsOutOfOrder) { notes.append(.labelsOutOfOrder) }
        return notes
    }
}
