//
//  PrusaToolheadDisplay.swift
//  SpoolKid
//
//  Purpose: What a Prusa head's drawing shows, in the U1 toolhead card's
//  terms (`ToolheadDisplay`): the spool Spoolman Connect has at the head
//  (or at its active MMU slot), else the material the printer reports.
//  Pure: the Printer tab only draws what this returns.
//

//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

import Foundation

extension ToolheadDisplay {
    /// `assigned` is the Library spool at the head; `assignedID` the id
    /// Spoolman Connect holds there, which may name a spool the Library
    /// doesn't list. `isMultiHead` marks the heads not printing as parked
    /// (a tool changer docks them).
    nonisolated static func make(
        prusa head: PrusaHead, assigned: Spool?, assignedID: Int?, printerMaterial: String?,
        printing: Bool, isMultiHead: Bool, attention: [String]
    ) -> ToolheadDisplay {
        let number = head.index + 1
        let notes = PrusaHeadNotes.notes(assigned: assigned, assignedID: assignedID, printerMaterial: printerMaterial)
        let activity: Activity? = if head.isActive {
            printing ? .printing : .active
        } else if isMultiHead {
            .parked
        } else {
            nil
        }

        let filamentLabel: String? = if let assigned {
            assigned.filament.material ?? printerMaterial
        } else if let assignedID {
            "#\(assignedID)"
        } else {
            printerMaterial
        }
        let emptyText: String? = filamentLabel == nil
            ? String(localized: "Empty", comment: "Printer tab, toolhead card: nothing is loaded.")
            : nil
        let brand = assigned?.filament.vendor?.name ?? assigned?.filament.name

        let temperatureText: String? = head.nozzleTemp.map { temperature in
            if let target = head.nozzleTarget, target > 0 { "\(temperature) / \(target) °C" } else { "\(temperature) °C" }
        }
        let glow: Glow = if let target = head.nozzleTarget, target > 0 {
            .full
        } else if let temperature = head.nozzleTemp, temperature >= warmThreshold {
            .faint
        } else {
            .none
        }
        let nozzleText = assigned == nil ? head.nozzleDiameter.map { "\($0.formatted()) mm" } : nil
        let sourceLabel: String? = assignedID != nil
            ? "Spoolman Connect"
            : (printerMaterial != nil ? String(localized: "Printer", comment: "Printer tab, small label on a Prusa head: the material shown is the one the printer reports.") : nil)

        var spoken = [head.name]
        if let filamentLabel { spoken.append(filamentLabel) } else if let emptyText { spoken.append(emptyText) }
        if let brand { spoken.append(brand) }
        if let sourceLabel { spoken.append(sourceLabel) }
        if let activity { spoken.append(activity.label) }
        if let temperatureText { spoken.append(temperatureText) }
        if let left = assigned?.remainingWeightText {
            spoken.append(String(localized: "\(left) left", comment: "VoiceOver part of a spool row: the remaining weight. %@ is the weight spelled out, such as \"244 grams\"."))
        }
        spoken.append(contentsOf: attention)
        spoken.append(contentsOf: notes)

        return ToolheadDisplay(
            number: number,
            isActive: head.isActive,
            filamentLabel: filamentLabel,
            fill: assigned?.filament.colors,
            emptyText: emptyText,
            brand: brand,
            activity: activity,
            temperatureText: temperatureText,
            compactTemperatureText: head.nozzleTemp.map { "\($0)°" },
            glow: glow,
            loadText: nil,
            nozzleText: nozzleText,
            weightLeftText: assigned?.remainingWeightText,
            sourceLabel: sourceLabel,
            attention: attention,
            notes: notes,
            accessibilityLabel: spoken.joined(separator: ", ")
        )
    }
}

nonisolated enum PrusaHeadNotes {
    /// Grey notes, never a warning: the printer reports another material than
    /// the assigned spool's (the printer's wins), or the assigned spool is not
    /// in the Library.
    static func notes(assigned: Spool?, assignedID: Int?, printerMaterial: String?) -> [String] {
        var notes: [String] = []
        if assigned == nil, let assignedID {
            notes.append(String(localized: "Spool #\(assignedID) isn't in the Library.",
                                comment: "Printer tab, grey note under a Prusa head: Spoolman Connect assigns a spool id that SpoolKid's Library doesn't list. %lld is the Spoolman id."))
        }
        if let material = assigned?.filament.material, let printerMaterial,
           material.caseInsensitiveCompare(printerMaterial) != .orderedSame {
            notes.append(String(localized: "Printer reports \(printerMaterial)",
                                comment: "Printer tab, grey note under a Prusa head: the printer's own material for the head differs from the assigned spool's. %@ is a material such as PETG."))
        }
        return notes
    }
}
