//
//  KlipperSlotDisplay.swift
//  SpoolKid
//
//  Purpose: What a Klipper printer's heads and gates show: the head card's
//  contents (drawn like a U1's), a gate's caption, and the Assign popup's line.
//

//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

import Foundation

extension ToolheadDisplay {
    nonisolated static func make(
        klipper slot: KlipperSlot, spool: Spool?, extruder: ExtruderState?, isInUse: Bool, isMultiHead: Bool, printing: Bool
    ) -> ToolheadDisplay {
        // The only head is always the one in use, which says nothing.
        let activity: Activity? = isInUse ? (printing ? .printing : (isMultiHead ? .active : nil)) : nil
        let notes = KlipperSlotText.missingNote(slot, spool: spool).map { [$0] } ?? []
        let filamentLabel = spool?.filament.material ?? slot.material ?? slot.spoolID.map { "#\($0)" }
        let emptyText: String? = filamentLabel == nil
            ? String(localized: "Empty", comment: "Printer tab, toolhead card: nothing is loaded.")
            : nil
        let brand = spool.map { $0.filament.vendor?.name ?? $0.filament.name } ?? slot.filamentName
        let temperatureText: String? = extruder?.temperature.map { temperature in
            if let target = extruder?.target, target > 0 { "\(temperature) / \(target) °C" } else { "\(temperature) °C" }
        }
        let glow: Glow = if let target = extruder?.target, target > 0 {
            .full
        } else if let temperature = extruder?.temperature, temperature >= warmThreshold {
            .faint
        } else {
            .none
        }
        let weightLeft = spool?.remainingWeightText

        var spoken = [slot.name]
        spoken.append(contentsOf: [filamentLabel ?? emptyText, brand, activity?.label, temperatureText].compactMap { $0 })
        if let weightLeft {
            spoken.append(String(localized: "\(weightLeft) left", comment: "VoiceOver part of a spool row: the remaining weight. %@ is the weight spelled out, such as \"244 grams\"."))
        }
        spoken.append(contentsOf: notes)

        return ToolheadDisplay(
            number: slot.number ?? 0, isActive: isMultiHead && isInUse, filamentLabel: filamentLabel,
            fill: filamentLabel == nil ? nil : KlipperSlotText.colors(slot, spool: spool), emptyText: emptyText, brand: brand,
            activity: activity, temperatureText: temperatureText,
            compactTemperatureText: extruder?.temperature.map { "\($0)°" }, glow: glow, loadText: nil,
            nozzleText: nil, weightLeftText: weightLeft, sourceLabel: nil, attention: [], notes: notes,
            accessibilityLabel: spoken.joined(separator: ", ")
        )
    }
}

nonisolated enum KlipperSlotText {
    /// Under a gate's swatch: Loaded and Empty say more than the material.
    static func caption(_ slot: KlipperSlot, spool: Spool?) -> String {
        switch slot.fill {
        case .loaded, .empty: state(slot.fill)
        case .ready, .unknown: spool?.filament.material ?? slot.material ?? slot.spoolID.map { "#\($0)" } ?? state(slot.fill)
        }
    }

    static func state(_ fill: KlipperSlotFill) -> String {
        switch fill {
        case .loaded: String(localized: "Loaded", comment: "Printer tab, toolhead card: filament is at the toolhead.")
        case .empty: String(localized: "Empty", comment: "Printer tab, toolhead card: nothing is loaded.")
        case .ready: String(localized: "Ready", comment: "Printer tab: an ACE 2 Pro bay holds filament and nothing is moving.")
        case .unknown: String(localized: "Unknown", comment: "Name for a filament that has neither a brand nor a name.")
        }
    }

    /// The Library spool's colors, else what the printer reports, else none.
    static func colors(_ slot: KlipperSlot, spool: Spool?) -> FilamentColors {
        spool?.filament.colors ?? FilamentColors(hexes: slot.colorHex.map { [$0] } ?? [])
    }

    static func missingNote(_ slot: KlipperSlot, spool: Spool?) -> String? {
        guard spool == nil, let id = slot.spoolID else { return nil }
        return String(localized: "Spool #\(id) isn't in the Library.",
                      comment: "Printer tab, grey note under a Prusa head: Spoolman Connect assigns a spool id that SpoolKid's Library doesn't list. %lld is the Spoolman id.")
    }

    /// The popup: where the spool is now, else what it replaces, and a second
    /// line when the gate can't be told which spool it is. Then the numbers
    /// there are another Spoolman's and name no Library spool.
    static func assignLine(spool: Spool, slot: KlipperSlot, targets: [KlipperSlot], spools: [Spool], sendsSpoolID: Bool) -> String {
        let line = PrusaAssignLine.line(
            spool: spool, heldBy: sendsSpoolID ? targets.first { $0.id != slot.id && $0.spoolID == spool.id }?.name : nil,
            current: sendsSpoolID ? slot.spoolID.flatMap { id in spools.first { $0.id == id } } : nil, currentID: slot.spoolID
        )
        guard !sendsSpoolID else { return line }
        return line + "\n" + String(localized: "The printer gets the material and color only, so the filament used won't be deducted from this spool.", comment: "Assign Spool popup, second line, for a slot of a multi-material unit on a Klipper printer: the printer can't be told which Library spool it is (its Spoolman support is off, or it uses another Spoolman), so nothing tracks the spool's use.")
    }
}
