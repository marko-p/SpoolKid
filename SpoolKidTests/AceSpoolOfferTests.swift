//
//  AceSpoolOfferTests.swift
//  SpoolKidTests
//
//  Purpose: The spool an ACE bay's tag offers to the toolhead it feeds, and
//  the source a toolhead card names for data the bay's tag put there.
//

//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

import Testing
@testable import SpoolKid

@MainActor
struct AceSpoolOfferTests {
    private let magenta = Spool(
        id: 37,
        filament: Filament(id: 33, name: "Full Spectrum Magenta", material: "PLA", vendor: Vendor(id: 7, name: "Snapmaker"), colorHex: "D93B90"),
        extra: ["card_uids": CardUIDsCodec.encode(["507FE169", "F0A2E169"])],
        statusId: nil, externalId: nil, purchaseDate: nil
    )

    private func bay(uid: String? = "F0A2E169", color: String? = "D93B90", toolhead: Int? = 2) -> AceBay {
        AceBay(
            lane: 3, hasFilament: true, motion: .idle, isBlocked: false, error: nil,
            tagUID: uid, tagMaterial: "PLA", tagBrand: "Snapmaker", tagColorHex: color, materialSet: true, toolhead: toolhead
        )
    }

    private func head(vendor: String? = "Generic", colors: [String] = ["D93B90"], spoolID: Int? = nil) -> ToolheadState {
        ToolheadState(index: 2, material: "PLA", vendor: vendor, colorHexes: colors, alpha: 255,
                      isLoaded: true, isOfficial: false, spoolID: spoolID)
    }

    private func offer(_ head: ToolheadState, bay: AceBay?, route: PrinterUsageRoute? = .spoolman, assignsSpoolID: Bool = true) -> Spool? {
        AceSpoolOffer.spool(for: head, bay: bay, spools: [magenta], route: route, assignsSpoolID: assignsSpoolID)
    }

    @Test func offersTheClaimingSpoolOverGenericData() {
        #expect(offer(head(), bay: bay())?.id == 37)
    }

    @Test func noOfferWhenTheHeadHoldsTheSpool() {
        #expect(offer(head(vendor: "Snapmaker", spoolID: 37), bay: bay()) == nil)
    }

    @Test func noOfferWhenMatchedWithoutSpoolID() {
        #expect(offer(head(vendor: "Snapmaker"), bay: bay(), route: nil, assignsSpoolID: false) == nil)
        #expect(offer(head(vendor: "Snapmaker"), bay: bay(), route: .filaman, assignsSpoolID: true) == nil)
    }

    @Test func offersWhenTheHeadHoldsAnotherSpool() {
        #expect(offer(head(vendor: "Snapmaker", spoolID: 35), bay: bay())?.id == 37)
    }

    @Test func noOfferWithoutBayUnreadTagOrUnclaimedUID() {
        #expect(offer(head(), bay: nil) == nil)
        #expect(offer(head(), bay: bay(uid: nil)) == nil)
        #expect(offer(head(), bay: bay(uid: "DEADBEEF")) == nil)
    }

    @Test func aLowercaseBayUIDStillFindsTheSpool() {
        #expect(offer(head(), bay: bay(uid: "f0a2e169"))?.id == 37)
    }

    @Test func sourceIsAceTagForBayData() {
        #expect(AceSpoolOffer.source(for: head(), bay: bay()) == .aceTag)
        #expect(AceSpoolOffer.source(for: head(), bay: bay(color: "d93b90")) == .aceTag)
        #expect(AceSpoolOffer.source(for: head(colors: ["000000"]), bay: bay()) == .byHand)
        #expect(AceSpoolOffer.source(for: head(spoolID: 37), bay: bay()) == .spoolman)
        #expect(AceSpoolOffer.source(for: head(), bay: nil) == .byHand)
        #expect(AceSpoolOffer.source(for: head(), bay: bay(uid: nil)) == .byHand)
    }

    @Test func aceTagIsLabelled() {
        #expect(ToolheadState.Source.aceTag.label == "ACE tag")
    }

    @Test func buttonHidesBehindSetFilament() {
        #expect(!AceSpoolOffer.showsButton(feedOffer: .setFilament))
        #expect(AceSpoolOffer.showsButton(feedOffer: .unload))
        #expect(AceSpoolOffer.showsButton(feedOffer: .load))
        #expect(AceSpoolOffer.showsButton(feedOffer: nil))
    }

    private func unit(_ bays: [AceBay]) -> AceStatus {
        AceStatus(units: [AceUnit(
            object: "ace2k a", name: "a", isLinked: true, chamberC: nil, humidity: nil,
            dryer: AceDryer(state: .idle, targetC: nil, remainingMinutes: nil, durationMinutes: nil, fault: nil, mode: nil, humidityAllowed: false, lastTempC: nil, lastMinutes: nil),
            bays: bays
        )])
    }

    private func lane(_ number: Int, motion: AceBayMotion) -> AceBay {
        AceBay(lane: number, hasFilament: true, motion: motion, isBlocked: false, error: nil,
               tagUID: "F0A2E169", tagMaterial: "PLA", tagBrand: "Snapmaker", tagColorHex: "D93B90", materialSet: true, toolhead: 0)
    }

    @Test func onlyTheBayFeedingASharedHeadOffers() {
        let following = lane(1, motion: .following), idle = lane(2, motion: .idle)
        let ace = unit([following, idle])
        #expect(AceSpoolOffer.bayOffers(following, unit: "ace2k a", ace: ace))
        #expect(!AceSpoolOffer.bayOffers(idle, unit: "ace2k a", ace: ace))
        #expect(AceSpoolOffer.bayOffers(idle, unit: "ace2k a", ace: unit([idle])))
        #expect(!AceSpoolOffer.bayOffers(bay(toolhead: nil), unit: "ace2k a", ace: unit([bay(toolhead: nil)])))
    }
}
