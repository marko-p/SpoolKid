//
//  AceSpoolOfferSection.swift
//  SpoolKid
//
//  Purpose: "Assign ‹spool›" for the spool an ACE bay's tag offers to the
//  toolhead it feeds (`AceSpoolOffer`), in the toolhead and bay sheets. The
//  sheet hosts the usual Assign Spool popup; nothing is sent before it.
//  The host is the sheet, not this section: the section goes the moment the
//  assignment lands, while the confirmation may still be finishing.
//

//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

import SwiftUI

/// Put it in a Form; it shows nothing without an offer, or while FeedControls
/// offers Set Filament for the same spool.
struct AceSpoolOfferSection: View {
    let offered: Spool?
    let toolhead: ToolheadState
    let bay: AceBay?
    let isEnabled: Bool
    let assign: (PendingAssignment) -> Void

    @EnvironmentObject private var printer: PrinterService

    private var feedOffer: FeedControlsAction? {
        FeedControlsPlan.actions(channel: printer.feed[toolhead.index], sensorLoaded: toolhead.isLoaded, bay: bay, activity: .idle, running: false)
            .first { $0.isFeed }
    }

    var body: some View {
        if let offered, AceSpoolOffer.showsButton(feedOffer: feedOffer) {
            Section {
                ToolheadBigButton(
                    title: String(localized: "Assign \(offered.listTitle)", comment: "Toolhead and bay sheet big button: put the Library spool whose tag the ACE bay read on this toolhead. The placeholder is the spool's name."),
                    systemImage: "arrow.left.arrow.right", prominent: true
                ) {
                    assign(PendingAssignment(spool: offered, tag: ToolheadAssignmentWarning.pickedTag(for: offered), toolhead: toolhead.index))
                }
                .disabled(!isEnabled)
            }
            .listRowInsets(EdgeInsets())
            .listRowBackground(Color.clear)
        }
    }
}
