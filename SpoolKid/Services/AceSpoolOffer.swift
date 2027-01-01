//
//  AceSpoolOffer.swift
//  SpoolKid
//
//  Purpose: The Library spool an ACE 2 Pro bay's tag offers to the toolhead
//  the bay feeds. The printer's SpoolLink reads only the toolheads' own
//  readers, so a tag the bay read never reaches a spool there; the app
//  offers it instead, and the user assigns it (never automatically).
//

//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

import Foundation

enum AceSpoolOffer {
    /// The spool claiming the bay's tag, unless the toolhead already shows
    /// what assigning it would send. In Spool ID mode a tag no spool claims
    /// falls back to the `SM<id>` SKU, the only identifier an ACE keeps.
    static func spool(for toolhead: ToolheadState, bay: AceBay?, spools: [Spool],
                      route: PrinterUsageRoute?, assignsSpoolID: Bool, spoolIDMode: Bool = false) -> Spool? {
        guard let bay, let spool = claimingSpool(bay: bay, spools: spools, spoolIDMode: spoolIDMode) else { return nil }
        guard case .send(let assignment, _) = ToolheadImportAssignment.send(spool: spool, route: route, assignsSpoolID: assignsSpoolID)
        else { return spool }
        return PrinterCommands.confirms(assignment, state: toolhead) ? nil : spool
    }

    private static func claimingSpool(bay: AceBay, spools: [Spool], spoolIDMode: Bool) -> Spool? {
        if let uid = bay.tagUID, let spool = SpoolMappingService.spool(in: spools, claiming: uid) { return spool }
        guard spoolIDMode, let sku = bay.sku, let id = SpoolLinkSKU.spoolID(fromSKU: sku) else { return nil }
        return spools.first { $0.id == id }
    }

    static func spool(for toolhead: ToolheadState, printer: PrinterService, store: SpoolDataStore) -> Spool? {
        spool(
            for: toolhead, bay: printer.ace.bay(feeding: toolhead.index), spools: store.spools,
            route: printer.usageRoute(connectionTarget: store.connectionTarget),
            assignsSpoolID: printer.capabilities?.assignsSpoolID == true,
            spoolIDMode: store.tagIdentity.honorsSpoolID
        )
    }

    /// Whether `bay` is the one feeding its head (`AceStatus.feeder(of:)`): an
    /// idle bay that shares a head holds a spool that isn't in it.
    static func bayOffers(_ bay: AceBay, unit: String, ace: AceStatus) -> Bool {
        guard let toolhead = bay.toolhead else { return false }
        return ace.feeder(of: toolhead) == AceBayKey(unit: unit, lane: bay.lane)
    }

    /// The sheets' button stands aside when FeedControls already offers
    /// "Set Filament from ‹spool›": one button for one thing.
    static func showsButton(feedOffer: FeedControlsAction?) -> Bool {
        feedOffer != .setFilament
    }

    /// Data the bay's tag put on the toolhead reads "ACE tag", not "Set by hand";
    /// a spool multiACE bound to the bay reads "Spoolman", whatever the tag says.
    static func source(for toolhead: ToolheadState, bay: AceBay?, ace: AceStatus = AceStatus(units: [])) -> ToolheadState.Source {
        let source = toolhead.source
        if source == .byHand, ace.boundSpoolID(for: toolhead) != nil { return .spoolman }
        guard source == .byHand, bay?.tagUID != nil, let tagColor = bay?.tagColorHex,
              let first = toolhead.colorHexes.first,
              first.caseInsensitiveCompare(tagColor) == .orderedSame else { return source }
        return .aceTag
    }
}
