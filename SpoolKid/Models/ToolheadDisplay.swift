//
//  ToolheadDisplay.swift
//  SpoolKid
//
//  Purpose: What each toolhead card and its VoiceOver label show, decided
//  from the toolhead's filament data and the printer's live extruder state.
//  Pure: the views only draw what this returns.
//

//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

import CoreGraphics
import Foundation

nonisolated struct ToolheadDisplay: Equatable, Sendable {
    /// Cards narrower than this drop the live lines.
    nonisolated enum Detail: Equatable, Sendable {
        case compact, full

        static func forWidth(_ width: CGFloat) -> Detail {
            width >= 120 ? .full : .compact
        }
    }

    /// How warm the nozzle glows: full while heating to a target, faint
    /// while cooling above `warmThreshold`, none otherwise.
    nonisolated enum Glow: Equatable, Sendable {
        case none, faint, full
    }

    nonisolated enum Activity: Equatable, Sendable {
        case printing, active, parked

        var label: String {
            switch self {
            case .printing: String(localized: "Printing (toolhead)", comment: "Printer tab, toolhead card: this toolhead is printing the running job.")
            case .active: String(localized: "Active", comment: "Printer tab, toolhead card: this is the toolhead the printer is using, but nothing is printing.")
            case .parked: String(localized: "Parked", comment: "Printer tab, toolhead card: this toolhead is parked out of the way.")
            }
        }
    }

    /// Nozzles at or above this are shown as warm.
    static let warmThreshold = 50

    let number: Int
    let isActive: Bool
    let filamentLabel: String?
    let fill: FilamentColors?
    let emptyText: String?
    let brand: String?
    let activity: Activity?
    let temperatureText: String?
    let compactTemperatureText: String?
    let glow: Glow
    let loadText: String?
    let nozzleText: String?
    let weightLeftText: String?
    let sourceLabel: String?
    /// Problems or steps the user must take; these, and only these, draw the warning sign.
    let attention: [String]
    /// What happened, for information only (`ToolheadNote`): no warning sign.
    var notes: [String] = []
    let accessibilityLabel: String
    /// The source label is the orange "Spool found" cue (`AceSpoolOffer`).
    var sourceIsCue = false

    var showsWarning: Bool { !attention.isEmpty }

    /// `source` replaces the toolhead's own where the app knows more (the
    /// ACE bay's tag); `spoolFound` shows the cue in its place.
    static func make(
        toolhead: ToolheadState, extruder: ExtruderState?, activeToolhead: Int?,
        activity printerActivity: PrinterActivity, weightLeftText: String?, attention: [String], notes: [String] = [],
        source: ToolheadState.Source? = nil, spoolFound: Bool = false
    ) -> ToolheadDisplay {
        let number = toolhead.index + 1
        let isActive = activeToolhead == toolhead.index
        let activity: Activity? = if isActive {
            if case .printing(_) = printerActivity { .printing } else { .active }
        } else if extruder?.isParked == true {
            .parked
        } else {
            nil
        }

        let filamentLabel: String? = toolhead.hasData
            ? [toolhead.material, toolhead.subtype].compactMap { $0 }.joined(separator: " ")
            : nil
        let emptyText: String? = toolhead.hasData
            ? nil
            : (toolhead.isLoaded
                ? String(localized: "Unknown filament", comment: "Printer tab, toolhead card: filament is loaded but the printer holds no data about it.")
                : String(localized: "Empty", comment: "Printer tab, toolhead card: nothing is loaded."))

        let temperatureText: String? = extruder?.temperature.map { temperature in
            if let target = extruder?.target, target > 0 {
                "\(temperature) / \(target) °C"
            } else {
                "\(temperature) °C"
            }
        }

        let glow: Glow = if let target = extruder?.target, target > 0 {
            .full
        } else if let temperature = extruder?.temperature, temperature >= warmThreshold {
            .faint
        } else {
            .none
        }

        let loadText: String?
        if let detected = extruder?.filamentDetected {
            loadText = detected
                ? String(localized: "Loaded", comment: "Printer tab, toolhead card: filament is at the toolhead.")
                : String(localized: "No filament", comment: "Printer tab, toolhead card: no filament is at the toolhead.")
        } else if toolhead.hasData {
            loadText = toolhead.isLoaded
                ? String(localized: "Loaded", comment: "Printer tab, toolhead card: filament is at the toolhead.")
                : String(localized: "Not loaded", comment: "Printer tab, toolhead card: no filament is at the toolhead.")
        } else {
            loadText = nil
        }

        let nozzleText: String? = {
            guard !toolhead.hasData, let diameter = extruder?.nozzleDiameter, diameter > 0 else { return nil }
            return "\(diameter.formatted()) mm"
        }()

        let brand = toolhead.vendor
        let compactTemperatureText = extruder?.temperature.map { "\($0)°" }
        let weightText = weightLeftText.map {
            String(localized: "\($0) left", comment: "VoiceOver part of a spool row: the remaining weight. %@ is the weight spelled out, such as \"244 grams\".")
        }

        var spoken = ["T\(number)"]
        if let filamentLabel { spoken.append(filamentLabel) } else if let emptyText { spoken.append(emptyText) }
        if let brand { spoken.append(brand) }
        let sourceLabel = spoolFound
            ? String(localized: "Spool found", comment: "Printer tab, small orange label on a toolhead card: the ACE bay feeding this toolhead read a tag that belongs to a Library spool the toolhead doesn't have yet.")
            : (source ?? toolhead.source).label
        if let sourceLabel { spoken.append(sourceLabel) }
        if let activity { spoken.append(activity.label) }
        if let temperatureText { spoken.append(temperatureText) }
        if let weightText { spoken.append(weightText) }
        if let loadText { spoken.append(loadText) }
        spoken.append(contentsOf: attention)
        spoken.append(contentsOf: notes)

        return ToolheadDisplay(
            number: number,
            isActive: isActive,
            filamentLabel: filamentLabel,
            fill: toolhead.hasData ? toolhead.colors : nil,
            emptyText: emptyText,
            brand: brand,
            activity: activity,
            temperatureText: temperatureText,
            compactTemperatureText: compactTemperatureText,
            glow: glow,
            loadText: loadText,
            nozzleText: nozzleText,
            weightLeftText: weightLeftText,
            sourceLabel: sourceLabel,
            attention: attention,
            notes: notes,
            accessibilityLabel: spoken.joined(separator: ", "),
            sourceIsCue: spoolFound
        )
    }
}
