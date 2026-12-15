//
//  ReferenceCard.swift
//  SpoolKid
//
//  Purpose: Reference card for camera color capture. NeutralPatch judges whether
//  pixels are one uniform neutral patch (strictly, for live detection) or a usable
//  placed card circle (leniently, in review). ColorCorrection white-balances a sampled
//  color from the card's role-labelled patches and, when two or more of its black,
//  grey and white patches are usable, also maps its brightness onto nominal
//  reflectances (three patches along a black-grey-white curve, two by a linear
//  stretch). Pure functions; no UIKit.
//

//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

// MARK: - NeutralPatch

/// Whether a set of pixels is one uniform, neutral patch. The thresholds apply to
/// every circle on the reference card and every region the card patch finder keeps.
nonisolated enum NeutralPatch {

    /// A band is uniform when the standard deviation of its luminance is at most this fraction of its mean.
    private static let maxBandVariation = 0.10
    /// Bands at or above this mean luminance are judged neutral by relative chroma.
    private static let neutralLuminanceFloor = 0.05
    /// A band at or above `neutralLuminanceFloor` is neutral when its relative chroma is at most this.
    /// Loose enough for a warm or cool cast on a white or grey band.
    private static let maxRelativeChroma = 0.35
    /// A band below `neutralLuminanceFloor` is neutral when its channel spread (max − min, linear)
    /// is at most this. Relative chroma is noise there; a few codes of tint is still a cast.
    private static let maxAbsoluteSpread = 0.02

    /// Mean of a band's pixels when they are uniform and neutral; nil otherwise, or when empty.
    static func uniformNeutralMean(of pixels: [LinearRGB]) -> LinearRGB? {
        guard !pixels.isEmpty else { return nil }
        let mean = ColorSampler.mean(pixels)
        let meanLuminance = mean.luminance
        let variance = pixels.reduce(0.0) { sum, pixel in
            let deviation = pixel.luminance - meanLuminance
            return sum + deviation * deviation
        } / Double(pixels.count)

        guard variance.squareRoot() <= maxBandVariation * meanLuminance, isNeutral(mean) else { return nil }
        return mean
    }

    static func isNeutral(_ mean: LinearRGB) -> Bool {
        isNeutral(mean, maxChroma: maxRelativeChroma)
    }

    // MARK: Placed circles

    /// A placed circle straddles two surfaces when its 90th-percentile luminance is more than this
    /// factor above its 10th percentile…
    private static let maxPlacedRatio = 2.0
    /// …and more than this apart in linear luminance, so sensor noise and sheen on a dark card are not a step.
    private static let minPlacedStep = 0.02
    /// A placed circle at or above `neutralLuminanceFloor` is used when its relative chroma is at most
    /// this: a grey card under warm room light still passes, wood, skin and most filament do not.
    private static let maxPlacedChroma = 0.6

    /// Robust mean of a card circle placed in review (by the user, or carried from the live preview).
    /// The user said which card it is on, so only gross mistakes are refused: glare specks, dust and
    /// noise are dropped by `ColorSampler` instead of failing the circle. Nil when the circle straddles
    /// two surfaces (a card edge), when it is clearly colored, or when empty.
    static func placedMean(of pixels: [LinearRGB]) -> LinearRGB? {
        // An all-clipped circle keeps its plain mean, so the correction reports it as clipped.
        guard let sample = ColorSampler.sample(pixels) else { return nil }
        let luminances = pixels.map(\.luminance).sorted()
        let low = luminances[luminances.count / 10]
        let high = luminances[luminances.count * 9 / 10]
        let straddles = high > maxPlacedRatio * low && high - low > minPlacedStep
        guard !straddles, isNeutral(sample.color, maxChroma: maxPlacedChroma) else { return nil }
        return sample.color
    }

    private static func isNeutral(_ mean: LinearRGB, maxChroma: Double) -> Bool {
        if mean.luminance >= neutralLuminanceFloor {
            return mean.chroma <= maxChroma
        }
        return mean.maxChannel - min(mean.r, mean.g, mean.b) <= maxAbsoluteSpread
    }
}

// MARK: - Card patch roles

/// The role a card patch plays, in display order (white, grey, black).
nonisolated enum PatchRole: String, Codable, CaseIterable, Sendable {
    case white, grey, black
}

/// A card patch with the role its circle or label gives it.
nonisolated struct RolePatch: Equatable, Sendable {
    let role: PatchRole
    let color: LinearRGB
}

// MARK: - ColorCorrection

nonisolated enum ColorCorrection {

    /// Linear reflectance of the card's patches, from common grey-card specifications:
    /// white near 90 %, 18 % grey, black near 3 %.
    static let nominalWhite = 0.90
    static let nominalGrey = 0.18
    static let nominalBlack = 0.031
    /// A patch darker than this luminance cannot be white-balanced from.
    static let tooDarkLevel = 0.004
    /// Adjacent card patches must each step up by at least this luminance factor to be trusted as
    /// different patches (the card patch finder's ladder and the circles' labels alike).
    static let patchStepRatio = 1.5
    /// A single usable patch must be at least this bright to white-balance from.
    static let minLonePatchLuminance = 0.05

    /// Why a card patch was not used for correction, or why the card's labels were not trusted.
    nonisolated enum PatchNote: Equatable, Sendable {
        case clipped
        case tooDark
        /// The usable black, grey and white patches do not each step up in luminance (by `patchStepRatio`) in that order.
        case labelsOutOfOrder
    }

    /// A corrected color, whether the card's brightness was mapped, and why any patches were dropped.
    nonisolated struct Result: Equatable, Sendable {
        let color: LinearRGB
        let correctedBrightness: Bool
        let notes: [PatchNote]
    }

    /// Corrects `color` using the card's role-labelled `patches`.
    ///
    /// Clipped patches and patches too dark or with a zero channel are dropped, each
    /// adding a note in input order. A lone usable patch must also reach
    /// `minLonePatchLuminance`, else it is dropped as too dark. Nil when no patch is usable.
    ///
    /// Usable patches must then step up in luminance black < grey < white, each by at least `patchStepRatio`; if not, the
    /// result is white balance only, with `.labelsOutOfOrder`. White balance comes from
    /// the grey patch, else the white one, else the black one.
    ///
    /// Three usable patches map brightness per channel, after white balance, through
    /// (black, 0.031), (grey, 0.18), (white, 0.90), extending the end segments past the
    /// ends and clamping to 0...1. Where a channel has grey not above black or white
    /// not above grey, the map is refused and the white-black stretch is used instead.
    ///
    /// Two usable patches are stretched so they land on their nominal values (white and
    /// black, else grey and black, else white and grey), unless the higher one is not
    /// brighter than the lower one in every channel. Otherwise the result is white
    /// balance only.
    static func correct(_ color: LinearRGB, patches: [RolePatch]) -> Result? {
        let assessment = assess(patches)
        let usable = assessment.usable
        guard !usable.isEmpty else { return nil }
        var notes = assessment.notes

        let grey = usable.first { $0.role == .grey }?.color
        let white = usable.first { $0.role == .white }?.color
        let black = usable.first { $0.role == .black }?.color

        let ordered = [black, grey, white].compactMap { $0 }
        let inOrder = zip(ordered, ordered.dropFirst()).allSatisfy { $0.luminance * patchStepRatio <= $1.luminance }
        if !inOrder { notes.append(.labelsOutOfOrder) }

        guard let reference = grey ?? white ?? black else { return nil }
        let gains = whiteBalanceGains(from: reference)
        let balancedColor = balanced(color, gains: gains)

        if !inOrder {
            return Result(color: clampedToUnit(balancedColor), correctedBrightness: false, notes: notes)
        }

        if let black, let grey, let white {
            let low = balanced(black, gains: gains)
            let mid = balanced(grey, gains: gains)
            let high = balanced(white, gains: gains)
            if ascends(low.r, mid.r, high.r), ascends(low.g, mid.g, high.g), ascends(low.b, mid.b, high.b) {
                return Result(
                    color: LinearRGB(
                        r: curve(balancedColor.r, black: low.r, grey: mid.r, white: high.r),
                        g: curve(balancedColor.g, black: low.g, grey: mid.g, white: high.g),
                        b: curve(balancedColor.b, black: low.b, grey: mid.b, white: high.b)),
                    correctedBrightness: true,
                    notes: notes)
            }
        }

        let pair: (low: LinearRGB, lowNominal: Double, high: LinearRGB, highNominal: Double)?
        if let white, let black {
            pair = (black, nominalBlack, white, nominalWhite)
        } else if let grey, let black {
            pair = (black, nominalBlack, grey, nominalGrey)
        } else if let white, let grey {
            pair = (grey, nominalGrey, white, nominalWhite)
        } else {
            pair = nil
        }

        if let pair {
            let low = balanced(pair.low, gains: gains)
            let high = balanced(pair.high, gains: gains)
            // A channel where the higher patch is not brighter cannot be stretched.
            if high.r > low.r, high.g > low.g, high.b > low.b {
                func map(_ value: Double, _ low: Double, _ high: Double) -> Double {
                    stretch(value, from: low, to: high, lowNominal: pair.lowNominal, highNominal: pair.highNominal)
                }
                return Result(
                    color: LinearRGB(
                        r: map(balancedColor.r, low.r, high.r),
                        g: map(balancedColor.g, low.g, high.g),
                        b: map(balancedColor.b, low.b, high.b)),
                    correctedBrightness: true,
                    notes: notes)
            }
        }
        return Result(color: clampedToUnit(balancedColor), correctedBrightness: false, notes: notes)
    }

    /// Why each dropped patch in `patches` is not used for correction, in input order,
    /// by the same rules as `correct`. Used by callers that report dropped patches
    /// when `correct` finds nothing usable.
    static func droppedNotes(for patches: [RolePatch]) -> [PatchNote] {
        assess(patches).notes
    }

    /// Why `patch` is not used for correction, or nil when it is usable on its own
    /// terms. Clipped is checked first. The lone-patch luminance floor depends on the
    /// other patches and is applied by `correct`.
    static func dropNote(for patch: LinearRGB) -> PatchNote? {
        if patch.maxChannel >= ColorSampler.clipLevel { return .clipped }
        if patch.r > 0, patch.g > 0, patch.b > 0, patch.luminance >= tooDarkLevel { return nil }
        return .tooDark
    }

    // MARK: - Private

    /// Per-channel gains that make `patch` neutral at its own luminance.
    /// Only called with usable patches, whose channels are all positive.
    private static func whiteBalanceGains(from patch: LinearRGB) -> LinearRGB {
        let luminance = patch.luminance
        return LinearRGB(r: luminance / patch.r, g: luminance / patch.g, b: luminance / patch.b)
    }

    private static func balanced(_ color: LinearRGB, gains: LinearRGB) -> LinearRGB {
        LinearRGB(r: color.r * gains.r, g: color.g * gains.g, b: color.b * gains.b)
    }

    /// True when `low < mid < high`; the three-point map needs each step to rise.
    private static func ascends(_ low: Double, _ mid: Double, _ high: Double) -> Bool {
        low < mid && mid < high
    }

    /// One channel of the three-point map: the segment through (black, 0.031) and (grey, 0.18)
    /// below grey, and through (grey, 0.18) and (white, 0.90) from grey up. The end segments
    /// extend past black and past white. Clamped to 0...1.
    private static func curve(_ value: Double, black: Double, grey: Double, white: Double) -> Double {
        if value < grey {
            return unit(nominalBlack + (value - black) * (nominalGrey - nominalBlack) / (grey - black))
        }
        return unit(nominalGrey + (value - grey) * (nominalWhite - nominalGrey) / (white - grey))
    }

    /// Maps `value` so that `low` becomes `lowNominal` and `high` becomes `highNominal`, clamped to 0...1.
    private static func stretch(_ value: Double, from low: Double, to high: Double,
                                lowNominal: Double, highNominal: Double) -> Double {
        unit(lowNominal + (value - low) * (highNominal - lowNominal) / (high - low))
    }

    /// The usable patches, and the notes for the dropped ones. The lone-patch floor is applied here.
    private static func assess(_ patches: [RolePatch]) -> (usable: [RolePatch], notes: [PatchNote]) {
        var notes: [PatchNote] = []
        var usable: [RolePatch] = []
        for patch in patches {
            if let note = dropNote(for: patch.color) {
                notes.append(note)
            } else {
                usable.append(patch)
            }
        }
        if usable.count == 1, usable[0].color.luminance < minLonePatchLuminance {
            usable = []
            notes.append(.tooDark)
        }
        return (usable, notes)
    }

    private static func clampedToUnit(_ color: LinearRGB) -> LinearRGB {
        LinearRGB(r: unit(color.r), g: unit(color.g), b: unit(color.b))
    }

    /// Clamps to 0...1; NaN becomes 0.
    private static func unit(_ value: Double) -> Double {
        value.isNaN ? 0 : min(max(value, 0), 1)
    }
}
