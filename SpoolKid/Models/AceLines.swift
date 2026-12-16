//
//  AceLines.swift
//  SpoolKid
//
//  Purpose: The lines drawn from the ACE 2 Pro bays to the printer's toolheads
//  on the Printer tab: which bays get a line, whether each is the active feed,
//  an alternate, or empty, its colour, and which way the filament is moving.
//

//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

nonisolated enum AceLineKind: Equatable, Sendable {
    /// The bay that feeds its toolhead.
    case active
    /// Filament is loaded, but another bay feeds the same toolhead.
    case alternate
    /// No filament in the bay.
    case empty
}

nonisolated enum AceLineFlow: Equatable, Sendable {
    case none
    case toToolhead
    case fromToolhead
}

nonisolated struct AceLine: Equatable, Sendable {
    let key: AceBayKey
    /// The 0-based toolhead the line runs to.
    let toolhead: Int
    let kind: AceLineKind
    /// Nil for an empty bay.
    let colorHex: String?
    let flow: AceLineFlow
}

nonisolated enum AceLines {
    /// One line per bay that has a toolhead on a linked unit, in unit then lane
    /// order. `colorHex` supplies the colour of a bay that holds filament.
    static func lines(for status: AceStatus, colorHex: (AceUnit, AceBay) -> String?) -> [AceLine] {
        status.units.flatMap { unit -> [AceLine] in
            guard unit.isLinked else { return [] }
            return unit.bays.compactMap { bay -> AceLine? in
                guard let toolhead = bay.toolhead else { return nil }
                let key = AceBayKey(unit: unit.object, lane: bay.lane)
                let kind: AceLineKind
                if !bay.hasFilament {
                    kind = .empty
                } else if status.feeder(of: toolhead) == key {
                    kind = .active
                } else {
                    kind = .alternate
                }
                return AceLine(
                    key: key,
                    toolhead: toolhead,
                    kind: kind,
                    colorHex: kind == .empty ? nil : colorHex(unit, bay),
                    flow: flow(of: bay.motion)
                )
            }
        }
    }

    private static func flow(of motion: AceBayMotion) -> AceLineFlow {
        switch motion {
        case .loading, .feeding: .toToolhead
        // A following lane only tracks its loaded toolhead and reads Ready, so it doesn't flow.
        case .following, .idle, .other: .none
        case .unloading, .rollingBack: .fromToolhead
        }
    }
}
