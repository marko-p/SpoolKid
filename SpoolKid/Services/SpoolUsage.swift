//
//  SpoolUsage.swift
//  SpoolKid
//
//  Purpose: Pure usage and weight text for spool lists, and per-filament stock
//  totals for the grouped spool list's filament headers. Views render these
//  strings and numbers; the rules live here (conventions A2/A3).
//

//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

import Foundation

/// A filament's stock across its active spools: how many there are and what
/// they still hold. `remaining` is nil when none of the active spools has a
/// known weight, so unknown is never shown or sorted as "0 g".
///
/// `nonisolated`: the target sets `SWIFT_DEFAULT_ACTOR_ISOLATION = MainActor`;
/// this pure value type must stay usable from nonisolated contexts.
nonisolated struct FilamentStock: Equatable, Sendable {
    var spoolCount: Int
    var remaining: Double?
}

nonisolated enum SpoolUsage {
    /// Grams consumed from a spool, or nil when it cannot be told.
    ///
    /// A stored `usedWeight` above zero wins. Otherwise the figure is derived
    /// from the starting weight and what remains, because the on-device Library
    /// stores weigh-ins as `remainingWeight` and does not keep `usedWeight` in
    /// step. The basis is `DashboardStatsService.weightBasis(for:)`, the same
    /// one the fill fraction uses.
    static func effectiveUsedWeight(of spool: Spool) -> Double? {
        if let used = spool.usedWeight, used > 0 { return used }
        if let remaining = spool.remainingWeight,
           let basis = DashboardStatsService.weightBasis(for: spool) {
            return max(0, basis - remaining)
        }
        return spool.usedWeight
    }

    /// True when nothing indicates the spool was ever used: no last-used date
    /// and no consumed weight.
    static func isUnused(_ spool: Spool) -> Bool {
        spool.lastUsed == nil && (effectiveUsedWeight(of: spool) ?? 0) <= 0
    }

    /// "used 2 days ago", "used just now", "used" or "unused". A last-used date
    /// under a minute old, or in the future (clock skew between phone and
    /// server), reads "just now" rather than a negative or zero-second figure.
    static func text(for spool: Spool, now: Date = Date(), locale: Locale = .current) -> String {
        guard let lastUsed = spool.lastUsed else {
            return isUnused(spool)
                ? String(localized: "unused", comment: "Spool usage state in a spool row: the spool has never been used.")
                : String(localized: "used", comment: "Spool usage state in a spool row: the spool has been used, but no date is known.")
        }
        if now.timeIntervalSince(lastUsed) < 60 {
            return String(localized: "used just now", comment: "Spool usage state in a spool row: the spool was used less than a minute ago.")
        }
        let formatter = RelativeDateTimeFormatter()
        formatter.dateTimeStyle = .named
        formatter.unitsStyle = .short
        formatter.locale = locale
        let ago = formatter.localizedString(for: lastUsed, relativeTo: now)
        return String(localized: "used \(ago)", comment: "Spool usage state in a spool row. %@ is a relative time such as \"2 days ago\" or \"yesterday\".")
    }

    /// Whole grams under 1000 ("244 g"), otherwise kilograms to one decimal
    /// with a trailing ".0" dropped ("2.8 kg", "2 kg"). Negative input reads
    /// "0 g".
    static func weightText(_ grams: Double, locale: Locale = .current) -> String {
        let (number, isKilograms) = weightParts(grams, locale: locale)
        return isKilograms
            ? String(localized: "\(number) kg", comment: "A spool weight in kilograms. %@ is the number, for example 2.8.")
            : String(localized: "\(number) g", comment: "A spool weight in grams. %@ is the whole number, for example 244.")
    }

    /// `weightText` in words, for VoiceOver: "244 grams", "1 kilogram",
    /// "2.8 kilograms". Same rounding as `weightText`; only a figure of exactly 1
    /// is singular.
    static func spokenWeight(_ grams: Double, locale: Locale = .current) -> String {
        let (number, isKilograms) = weightParts(grams, locale: locale)
        switch (isKilograms, number == "1") {
        case (true, true): return String(localized: "1 kilogram", comment: "Spoken weight for VoiceOver: exactly one kilogram.")
        case (true, false): return String(localized: "\(number) kilograms", comment: "Spoken weight for VoiceOver in kilograms. %@ is the number, for example 2.8.")
        case (false, true): return String(localized: "1 gram", comment: "Spoken weight for VoiceOver: exactly one gram.")
        case (false, false): return String(localized: "\(number) grams", comment: "Spoken weight for VoiceOver in grams. %@ is the whole number, for example 244.")
        }
    }

    /// The figure and unit both renderings share, so they cannot round apart.
    private static func weightParts(_ grams: Double, locale: Locale) -> (number: String, isKilograms: Bool) {
        let whole = max(0, grams).rounded()
        guard whole >= 1000 else { return (Int(whole).formatted(.number.grouping(.never).locale(locale)), false) }
        // Rounded to one decimal the way printf always did (1050 g is 1.1 kg,
        // 1950 g is 1.9 kg); only the display of the result follows the locale.
        let kilograms = Double(String(format: "%.1f", whole / 1000)) ?? whole / 1000
        return (kilograms.formatted(.number.precision(.fractionLength(0...1)).grouping(.never).locale(locale)), true)
    }

    static func spoolCountText(_ count: Int) -> String {
        String(localized: "\(count) spools", comment: "Number of spools. %lld is the count; the catalog has plural forms.")
    }

    /// What a filament's stock reads as: "918 g · 1 spool", or "2 spools" when no
    /// active spool states a weight. `noSpoolsText` when there are no active spools.
    static func stockText(_ stock: FilamentStock?) -> String {
        guard let stock, stock.spoolCount > 0 else { return noSpoolsText }
        guard let remaining = stock.remaining else { return spoolCountText(stock.spoolCount) }
        let weight = weightText(remaining)
        let count = spoolCountText(stock.spoolCount)
        return String(localized: "\(weight) · \(count)", comment: "A filament's stock: remaining weight, then spool count. First %@ is a weight such as 918 g, second %@ is a spool count such as 1 spool.")
    }

    static var noSpoolsText: String { String(localized: "No spools", comment: "Stock text when a filament or manufacturer has no active spools.") }

    /// Stock per filament id. `spoolCount` and `remaining` count only
    /// non-archived spools.
    static func stock(of spools: [Spool]) -> [Int: FilamentStock] {
        var result: [Int: FilamentStock] = [:]
        for spool in spools {
            var entry = result[spool.filament.id] ?? FilamentStock(spoolCount: 0, remaining: nil)
            if spool.archived != true {
                entry.spoolCount += 1
                if let weight = spool.remainingWeight {
                    // A negative reading is an over-drawn spool: it holds nothing,
                    // it does not take grams off its neighbours.
                    entry.remaining = (entry.remaining ?? 0) + max(0, weight)
                }
            }
            result[spool.filament.id] = entry
        }
        return result
    }
}
