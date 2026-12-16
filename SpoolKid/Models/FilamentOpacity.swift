//
//  FilamentOpacity.swift
//  SpoolKid
//
//  Purpose: Turns a filament's TD, or an 8-digit color's own alpha, into the
//  colour alpha tags and toolheads carry (0 transparent … 255 opaque), and
//  decides what alpha a write gets.
//  TD is read as the thickness that blocks 90% of light, HueForge's working
//  meaning. The inverse is for display only, marked as an estimate: TD is
//  measured, a tag's alpha may be a guess, so nothing is ever stored from it.
//

//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

import Foundation

/// `nonisolated`: pure rules, used from the codecs and tests.
nonisolated enum FilamentOpacity {
    static let opaque = 255
    /// The wall thickness, in mm, the alpha describes.
    static let referenceThickness = 1.0

    /// Opaque without a valid TD: a value `TransmissionDistance` rejects says
    /// nothing about the filament, and TD 0 would divide by zero.
    static func alpha(forTD td: Double?) -> Int {
        guard let td, TransmissionDistance.isValid(td) else { return opaque }
        return Int((Double(opaque) * (1 - pow(10, -referenceThickness / td))).rounded())
    }

    /// A tag's alpha as something worth keeping. Nil for 255 (opaque), for 0
    /// (a writer that left the byte blank: no filament is invisible) and for
    /// anything that is not a byte.
    static func stated(alpha: Int) -> Int? {
        (1..<opaque).contains(alpha) ? alpha : nil
    }

    /// The TD an alpha stands for, for display only; nil when the alpha is
    /// not stated or lands outside `TransmissionDistance`'s range.
    static func estimatedTD(alpha: Int) -> Double? {
        guard let alpha = stated(alpha: alpha) else { return nil }
        let td = TransmissionDistance.rounded(-referenceThickness / log10(1 - Double(alpha) / Double(opaque)))
        return TransmissionDistance.isValid(td) ? td : nil
    }

    /// The toolhead sheet's line under the filament: the Library's measured
    /// TD, else one estimated from the printer's alpha (marked ≈), then the
    /// printer's own opacity. Nil when there is neither.
    static func toolheadText(alpha: Int, libraryTD: Double?) -> String? {
        let measured = libraryTD.flatMap { TransmissionDistance.isValid($0) ? $0 : nil }
        let td = measured.map {
            String(localized: "TD \(TransmissionDistance.displayText($0))", comment: "Printer toolhead sheet: the filament's measured transmission distance. %@ is a value such as 3.5 mm. TD abbreviates transmission distance.")
        } ?? estimatedTD(alpha: alpha).map {
            String(localized: "TD ≈ \(TransmissionDistance.displayText($0))", comment: "Printer toolhead sheet: a transmission distance estimated from the printer's opacity value. %@ is a value such as 3.5 mm. TD abbreviates transmission distance.")
        }
        let opacity = stated(alpha: alpha).map(displayText(alpha:))
        let parts = [td, opacity].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    static func displayText(alpha: Int) -> String {
        let percent = Int((Double(alpha) / Double(opaque) * 100).rounded())
        return String(localized: "Opacity \(percent.formatted(.percent))", comment: "Printer toolhead sheet: the printer's opacity value. %@ is the percentage, already formatted, such as 55%.")
    }

    /// The alpha an 8-digit color (`RRGGBBAA`, as Spoolman stores a
    /// translucent filament) states. Nil for a 6-digit color, an opaque or
    /// blank alpha pair, or anything that is not a color.
    static func hexAlpha(_ hex: String) -> Int? {
        guard let normalized = FilamentColors.normalizedHex(hex), normalized.count == 8,
              let alpha = Int(normalized.suffix(2), radix: 16) else { return nil }
        return stated(alpha: alpha)
    }

    /// `rgb` with `alpha` appended as a hex pair when it is stated: the color
    /// a backend keeps for a translucent tag (issue #30).
    static func hex(rgb: String, alpha: Int?) -> String {
        guard let alpha = alpha.flatMap(stated(alpha:)), let normalized = FilamentColors.normalizedHex(rgb) else { return rgb }
        return String(normalized.prefix(6)) + String(format: "%02X", alpha)
    }

    /// The Write Tag form offers the switch for a filament with a TD or a
    /// color with its own alpha, on a format that has somewhere to put it.
    static func offersWriteSwitch(hexAlpha: Int? = nil, td: Double?, format: TagFormat) -> Bool {
        guard format.carriesAlpha else { return false }
        if hexAlpha.flatMap(stated(alpha:)) != nil { return true }
        guard let td else { return false }
        return TransmissionDistance.isValid(td)
    }

    /// The alpha a tag write carries, nil for opaque. The color's own alpha
    /// wins (what the user set in their backend, issue #30), then TD; with
    /// neither, the alpha the source tag carried stays, so rewriting a format
    /// with no TD field does not turn a translucent tag opaque.
    static func alphaToWrite(hexAlpha: Int? = nil, td: Double?, carried: Int?, format: TagFormat, enabled: Bool) -> Int? {
        guard enabled, format.carriesAlpha else { return nil }
        if let hexAlpha = hexAlpha.flatMap(stated(alpha:)) { return hexAlpha }
        if let td, TransmissionDistance.isValid(td) { return stated(alpha: alpha(forTD: td)) }
        return carried.flatMap(stated(alpha:))
    }
}
