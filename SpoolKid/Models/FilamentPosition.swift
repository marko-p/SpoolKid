//
//  FilamentPosition.swift
//  SpoolKid
//
//  Purpose: Where an ACE bay's filament is between the ACE and its toolhead, as far as the printer reports it. A hub or splitter has no sensor the printer names, so it is never shown.
//

//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

import Foundation

nonisolated enum FilamentPosition: Equatable, Sendable {
    /// In the ACE, not fed out.
    case parked
    /// Being fed, not at the toolhead yet.
    case moving(Int)
    /// At the toolhead's extruder, but not (or no longer) loaded.
    case atToolhead(Int)
    case loaded(Int)
    case returning
    /// A failed load or unload whose filament is not at the toolhead. Where it
    /// stopped is unknown: a load can fail before anything leaves the ACE.
    case stoppedBefore(Int)

    /// Nil when the bay is empty or the printer's state doesn't say where the
    /// filament is. `isInUse` is false for a bay that shares its toolhead with
    /// the one the printer feeds from.
    static func of(_ bay: AceBay, channel: FeedChannel?, isInUse: Bool) -> FilamentPosition? {
        guard bay.hasFilament else { return nil }
        guard let toolhead = bay.toolhead, isInUse else { return bay.motion == .idle ? .parked : nil }
        guard let channel else { return nil }
        switch channel.phase {
        case .loading: return channel.atExtruder == true ? .atToolhead(toolhead) : .moving(toolhead)
        case .unloading: return .returning
        case .failed:
            return channel.atExtruder.map { $0 ? .atToolhead(toolhead) : .stoppedBefore(toolhead) }
        case .idle, .loaded, .unloaded: break
        }
        if channel.headLoaded == true { return .loaded(toolhead) }
        // The ACE moves the filament on its own (taking a spool in, an Eject).
        guard bay.motion == .idle || bay.motion == .following else { return nil }
        if channel.atExtruder == true { return .atToolhead(toolhead) }
        return channel.hasFilamentToLoad ? .parked : nil
    }
}
