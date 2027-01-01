//
//  AceText.swift
//  SpoolKid
//
//  Purpose: The wording the Printer tab shows for an ACE 2 Pro unit: its title,
//  the collapsed summary line, the dryer and bay states, and the time left.
//  Pure and testable without a printer. Every sentence is one catalog entry
//  with placeholders; system-formatted values (temperatures, humidity,
//  durations) are passed in as placeholders, and the unit name and material
//  codes are data, not words.
//

//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

import Foundation

nonisolated enum AceText {

    // MARK: - Title

    /// "ACE 2 Pro" for a single unit or an unnamed one; "ACE 2 Pro · b" when
    /// several units are shown and this one has a name.
    static func title(_ unit: AceUnit, unitCount: Int, locale: Locale = .current) -> String {
        // A multiACE unit with no name is told apart by its place (0-based on the wire, 1-based here).
        let label = unit.name ?? unit.multiAce.map { String($0.index + 1) }
        guard unitCount > 1, let name = label else { return "ACE 2 Pro" }
        return String(localized: LocalizedStringResource("ACE 2 Pro · \(name)", locale: locale, comment: "Printer tab: title of one ACE 2 Pro unit when the printer has several. ACE 2 Pro is the product name and stays as is. The placeholder is the unit's name, a letter such as b, or its number such as 2."))
    }

    // MARK: - Unsupported version

    /// The note shown in place of the units when multiACE reports an API version this app does not read; nil otherwise.
    static func unsupportedNote(for version: Int?, locale: Locale = .current) -> String? {
        guard version != nil else { return nil }
        return String(localized: LocalizedStringResource("This multiACE version isn't supported yet.", locale: locale, comment: "Printer tab: shown in place of the ACE units when the printer's multiACE reports a version of its interface this app does not know yet."))
    }

    // MARK: - Summary

    /// The collapsed line: chamber temperature, humidity and dryer, or
    /// "Not connected" when the printer has not proven the link.
    static func summary(_ unit: AceUnit, locale: Locale = .current) -> String {
        guard unit.isLinked else {
            return String(localized: LocalizedStringResource("Not connected", locale: locale, comment: "Printer tab: summary of an ACE 2 Pro unit the printer cannot reach or has not linked yet."))
        }
        let dryer = dryerSummary(unit, locale: locale)
        guard let chamber = unit.chamberC, let humidity = unit.humidity else { return dryer }
        let temperature = celsius(chamber, locale: locale)
        let moisture = percent(humidity, locale: locale)
        return String(localized: LocalizedStringResource("\(temperature) · \(moisture) · \(dryer)", locale: locale, comment: "Printer tab: collapsed summary line of an ACE 2 Pro unit. Placeholders in order: the chamber temperature such as 25.8 °C, the humidity such as 17 %, and the dryer line such as Heating to 45 °C · 9 min left."))
    }

    // MARK: - Readings

    /// The chamber temperature and humidity, such as "25.8 °C · 17 %"; nil
    /// until the unit reports valid readings.
    static func readings(_ unit: AceUnit, locale: Locale = .current) -> String? {
        guard let chamber = unit.chamberC, let humidity = unit.humidity else { return nil }
        let temperature = celsius(chamber, locale: locale)
        let moisture = percent(humidity, locale: locale)
        return String(localized: LocalizedStringResource("\(temperature) · \(moisture)", locale: locale, comment: "Printer tab: an ACE 2 Pro unit's chamber readings. Placeholders in order: the chamber temperature such as 25.8 °C, and the humidity such as 17 %."))
    }

    // MARK: - Badge

    /// The card's status badge, as the printer card's "Printing": "Drying"
    /// while the dryer runs (starting, heating or drying; owner 2026-12-06),
    /// else nil. An unknown state claims nothing.
    static func badge(_ unit: AceUnit, locale: Locale = .current) -> String? {
        guard unit.isLinked else { return nil }
        switch unit.dryer.state {
        case .starting, .heating, .drying:
            return String(localized: LocalizedStringResource("Drying", locale: locale, comment: "Printer tab: the ACE 2 Pro dryer is drying and the temperature is not known. Also the ACE card's status badge while the dryer runs."))
        case .idle, .cooldown, .fault, .other:
            return nil
        }
    }

    // MARK: - Auto-dry

    /// "Auto-drying" while a multiACE unit's humidity auto-dry runs, "Auto-dry on"
    /// when it is switched on and idle; nil when off or for an ace2k unit.
    static func autoDryLabel(_ unit: AceUnit, locale: Locale = .current) -> String? {
        guard let autoDry = unit.multiAce?.autoDry, autoDry.enabled || autoDry.running else { return nil }
        if autoDry.running {
            return String(localized: LocalizedStringResource("Auto-drying", locale: locale, comment: "Printer tab: the ACE unit's humidity auto-dry is running now."))
        }
        return String(localized: LocalizedStringResource("Auto-dry on", locale: locale, comment: "Printer tab: the ACE unit's humidity auto-dry is switched on and waiting for the air to get humid."))
    }

    /// The dryer line, then the auto-dry label when there is one.
    static func dryerSummary(_ unit: AceUnit, locale: Locale = .current) -> String {
        [dryerLine(unit.dryer, locale: locale), autoDryLabel(unit, locale: locale)].compactMap { $0 }.joined(separator: " · ")
    }

    // MARK: - Dryer

    static func dryerLine(_ dryer: AceDryer, locale: Locale = .current) -> String {
        switch dryer.state {
        case .idle:
            return String(localized: LocalizedStringResource("Idle", locale: locale, comment: "Printer tab: the ACE 2 Pro dryer is not running."))
        case .starting:
            return String(localized: LocalizedStringResource("Starting…", locale: locale, comment: "Printer tab: the ACE 2 Pro dryer is starting up."))
        case .heating:
            return timed(dryer, locale: locale, withTarget: { target, left in
                if let left {
                    String(localized: LocalizedStringResource("Heating to \(target) · \(left) left", locale: locale, comment: "Printer tab: the ACE 2 Pro dryer is heating up to a target, with time left. Placeholders in order: the target temperature such as 45 °C, and the time such as 9 min or 1 hr, 14 min. The word left is part of this sentence."))
                } else {
                    String(localized: LocalizedStringResource("Heating to \(target)", locale: locale, comment: "Printer tab: the ACE 2 Pro dryer is heating up to a target. The placeholder is the target temperature such as 45 °C."))
                }
            }, withoutTarget: String(localized: LocalizedStringResource("Heating", locale: locale, comment: "Printer tab: the ACE 2 Pro dryer is heating up and the target is not known.")))
        case .drying:
            return timed(dryer, locale: locale, withTarget: { target, left in
                if let left {
                    String(localized: LocalizedStringResource("Drying at \(target) · \(left) left", locale: locale, comment: "Printer tab: the ACE 2 Pro dryer is drying at a temperature, with time left. Placeholders in order: the temperature such as 45 °C, and the time such as 1 hr, 14 min or 9 min. The word left is part of this sentence."))
                } else {
                    String(localized: LocalizedStringResource("Drying at \(target)", locale: locale, comment: "Printer tab: the ACE 2 Pro dryer is drying at a temperature. The placeholder is the temperature such as 45 °C."))
                }
            }, withoutTarget: String(localized: LocalizedStringResource("Drying", locale: locale, comment: "Printer tab: the ACE 2 Pro dryer is drying and the temperature is not known. Also the ACE card's status badge while the dryer runs.")))
        case .cooldown:
            return String(localized: LocalizedStringResource("Cooling down", locale: locale, comment: "Printer tab: the ACE 2 Pro dryer is cooling down after a drying run."))
        case .fault:
            guard let fault = dryer.fault, !fault.isEmpty else {
                return String(localized: LocalizedStringResource("Fault", locale: locale, comment: "Printer tab: the ACE 2 Pro dryer reports a fault with no text."))
            }
            return String(localized: LocalizedStringResource("Fault: \(fault)", locale: locale, comment: "Printer tab: the ACE 2 Pro dryer reports a fault. The placeholder is the fault text the printer sent."))
        case .other(let raw):
            return spelledOut(raw)
        }
    }

    // MARK: - Bays

    /// `position` replaces "Ready" and the motion words where the printer says
    /// where the filament is; `short` leaves the toolhead out, for a card that
    /// names it under the text.
    static func bayState(_ bay: AceBay, position: FilamentPosition? = nil, short: Bool = false, locale: Locale = .current) -> String {
        if !bay.hasFilament {
            return String(localized: LocalizedStringResource("Empty", locale: locale, comment: "Printer tab: an ACE 2 Pro bay has no filament in it."))
        }
        if bay.isBlocked {
            return String(localized: LocalizedStringResource("Blocked", locale: locale, comment: "Printer tab: an ACE 2 Pro bay's filament is blocked and cannot move."))
        }
        // The error text is the printer's own words, so it is shown as it is
        // and never hidden behind a motion word.
        if let error = bay.error, !error.isEmpty {
            return error
        }
        if let position { return Self.position(position, short: short, locale: locale) }
        switch bay.motion {
        case .loading:
            return String(localized: LocalizedStringResource("Loading", locale: locale, comment: "Printer tab: an ACE 2 Pro bay is loading filament in."))
        case .feeding:
            return String(localized: LocalizedStringResource("Feeding", locale: locale, comment: "Printer tab: an ACE 2 Pro bay is feeding filament to the toolhead."))
        case .idle, .following:
            return String(localized: LocalizedStringResource("Ready", locale: locale, comment: "Printer tab: an ACE 2 Pro bay holds filament and is ready to feed."))
        case .unloading, .rollingBack:
            return String(localized: LocalizedStringResource("Unloading", locale: locale, comment: "Printer tab: an ACE 2 Pro bay is unloading filament, including rolling back a failed load."))
        case .other(let raw):
            return spelledOut(raw)
        }
    }

    // MARK: - Filament position

    static func position(_ position: FilamentPosition, short: Bool = false, locale: Locale = .current) -> String {
        func name(_ toolhead: Int) -> String { "T\(toolhead + 1)" }
        let text: LocalizedStringResource = switch position {
        case .parked:
            short
                ? LocalizedStringResource("Parked (filament position)", defaultValue: "Parked", locale: locale, comment: "Printer tab, ACE bay on its card, short form with little room: where an ACE bay's filament is: in the ACE, not fed to the toolhead.")
                : LocalizedStringResource("Parked in ACE", locale: locale, comment: "Printer tab, state row: where an ACE bay's filament is: in the ACE, not fed to the toolhead.")
        case .moving where short:
            LocalizedStringResource("Moving (filament position)", defaultValue: "Moving", locale: locale, comment: "Printer tab, ACE bay on its card, short form with little room: where an ACE bay's filament is: being fed to the toolhead, not there yet.")
        case .moving(let toolhead):
            LocalizedStringResource("Moving to \(name(toolhead))", locale: locale, comment: "Printer tab, state row: where an ACE bay's filament is: being fed to the toolhead, not there yet. The placeholder is the toolhead such as T2.")
        case .atToolhead where short:
            LocalizedStringResource("At toolhead (filament position)", defaultValue: "At toolhead", locale: locale, comment: "Printer tab, ACE bay on its card, short form with little room: where an ACE bay's filament is: at the toolhead, but not loaded.")
        case .atToolhead(let toolhead):
            LocalizedStringResource("At \(name(toolhead))", locale: locale, comment: "Printer tab, state row: where an ACE bay's filament is: at the toolhead, but not loaded. The placeholder is the toolhead such as T2.")
        case .loaded where short:
            LocalizedStringResource("Loaded", locale: locale, comment: "Printer tab, toolhead card: filament is at the toolhead.")
        case .loaded(let toolhead):
            LocalizedStringResource("Loaded in \(name(toolhead))", locale: locale, comment: "Printer tab, state row: where an ACE bay's filament is: loaded in the toolhead. The placeholder is the toolhead such as T2.")
        case .returning:
            short
                ? LocalizedStringResource("Returning (filament position)", defaultValue: "Returning", locale: locale, comment: "Printer tab, ACE bay on its card, short form with little room: where an ACE bay's filament is: being pulled back to the ACE.")
                : LocalizedStringResource("Returning to ACE", locale: locale, comment: "Printer tab, state row: where an ACE bay's filament is: being pulled back to the ACE.")
        case .stoppedBefore where short:
            LocalizedStringResource("Stopped (filament position)", defaultValue: "Stopped", locale: locale, comment: "Printer tab, ACE bay on its card, short form with little room: where an ACE bay's filament is: a load or unload failed and the filament is not at the toolhead; where exactly is unknown.")
        case .stoppedBefore(let toolhead):
            LocalizedStringResource("Stopped before \(name(toolhead))", locale: locale, comment: "Printer tab, state row: where an ACE bay's filament is: a load or unload failed and the filament is not at the toolhead; where exactly is unknown. The placeholder is the toolhead such as T2.")
        }
        return String(localized: text)
    }

    // MARK: - Time left

    /// The system-formatted duration only, such as "9 min" or "1 hr, 14 min".
    /// The sentence that shows it carries the word "left".
    static func timeLeft(minutes: Int, locale: Locale = .current) -> String {
        Duration.seconds(minutes * 60).formatted(
            .units(allowed: [.hours, .minutes], width: .abbreviated).locale(locale)
        )
    }

    // MARK: - Helpers

    /// The dryer's target and time left, when known, around one sentence.
    private static func timed(
        _ dryer: AceDryer,
        locale: Locale,
        withTarget: (_ target: String, _ left: String?) -> String,
        withoutTarget: String
    ) -> String {
        guard let target = dryer.targetC else { return withoutTarget }
        let left = dryer.remainingMinutes.map { timeLeft(minutes: $0, locale: locale) }
        return withTarget(celsius(Double(target), locale: locale), left)
    }

    /// A temperature in degrees Celsius, formatted by the system for the locale.
    static func celsius(_ value: Double, locale: Locale) -> String {
        Measurement(value: value, unit: UnitTemperature.celsius).formatted(
            .measurement(width: .abbreviated, usage: .asProvided,
                         numberFormatStyle: .number.precision(.fractionLength(0...1)))
            .locale(locale)
        )
    }

    /// A relative humidity, formatted by the system's percent style for the locale.
    private static func percent(_ value: Double, locale: Locale) -> String {
        (value / 100).formatted(.percent.precision(.fractionLength(0...1)).locale(locale))
    }

    /// Printer states we do not name yet show as the printer sent them, with
    /// underscores read as spaces. The text is data, so it is not translated.
    private static func spelledOut(_ raw: String) -> String {
        raw.replacingOccurrences(of: "_", with: " ")
    }
}

/// One drying profile the Printer tab offers for an ACE 2 Pro dryer.
nonisolated struct AceDryingPreset: Identifiable, Equatable, Sendable {
    /// The material code, such as PLA. Not translated.
    let material: String
    let tempC: Int
    let hours: Int

    var id: String { material }

    static let all: [AceDryingPreset] = [
        AceDryingPreset(material: "PLA", tempC: 45, hours: 6),
        AceDryingPreset(material: "PETG", tempC: 60, hours: 6),
        AceDryingPreset(material: "ABS", tempC: 65, hours: 6),
        AceDryingPreset(material: "ASA", tempC: 65, hours: 6),
        AceDryingPreset(material: "TPU", tempC: 50, hours: 6),
        AceDryingPreset(material: "PA", tempC: 65, hours: 8),
    ]
}
