//
//  FeedControls.swift
//  SpoolKid
//
//  Purpose: Load, Unload and Set Filament for one toolhead, shared by the
//  toolhead sheet and the ACE bay sheet. `FeedControlsPlan` decides what is
//  offered; the view only draws it and sends it. A Load or Unload counts as
//  done only when the printer says so (`PrinterService.load` and `unload`).
//

//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

import SwiftUI

nonisolated enum FeedControlsAction: Equatable, Sendable {
    case load, unload, setFilament, eject, stop

    var isFeed: Bool { self == .load || self == .unload || self == .setFilament }
}

/// Which controls a toolhead's feed channel and its ACE bay offer. Pure rules.
nonisolated enum FeedControlsPlan {
    /// The feed action first (Load, Unload or Set Filament), then Eject, then Stop.
    /// The feed channel's `channel_state` decides between Load and Unload: only
    /// `load_finish` is a loaded head, and filament waiting at the feeder
    /// (`preload_finish`, or after a failed load or an unload) is Load, or Set
    /// Filament when the bay's material is not set. `sensorLoaded`
    /// (`filament_exist`, which is the feeder's presence) decides only when
    /// there is no channel state. A print or a running feed leaves no feed
    /// action. Stop is offered only while the lane moves and no feed runs on
    /// the toolhead: a running Load or Unload holds Klipper's G-code queue, so
    /// a Stop sent then would wait behind it. An Eject (`ejecting`) hides the
    /// feed actions but not Stop: it returns at once and holds no queue. Eject
    /// is never offered for the bay in a loaded toolhead (`feedsLoadedHead`).
    static func actions(
        channel: FeedChannel?, sensorLoaded: Bool, bay: AceBay?, activity: PrinterActivity, running: Bool,
        ejecting: Bool = false, sharesHead: Bool = false
    ) -> [FeedControlsAction] {
        var actions: [FeedControlsAction] = []
        if !activity.blocksWrites, !ejecting, !isRunning(channel: channel, tracked: running) {
            if headLoaded(channel: channel, sensorLoaded: sensorLoaded) {
                actions.append(.unload)
            } else if hasFilamentToLoad(channel: channel, bay: bay) {
                actions.append(bay?.materialSet == false ? .setFilament : .load)
            }
            if let bay, bay.hasFilament,
               !feedsLoadedHead(bay: bay, channel: channel, sensorLoaded: sensorLoaded, sharesHead: sharesHead) {
                actions.append(.eject)
            }
        }
        if let bay, isMoving(bay.motion), !isRunning(channel: channel, tracked: running) { actions.append(.stop) }
        return actions
    }

    /// Whether filament reaches the toolhead: the channel's state, else the sensor.
    static func headLoaded(channel: FeedChannel?, sensorLoaded: Bool) -> Bool {
        channel?.headLoaded ?? sensorLoaded
    }

    /// Whether this bay's filament runs into a loaded toolhead, so an Eject
    /// would pull it out of a cold head and could snap it there (live pass
    /// 2026-12-01). When several bays share the head (`sharesHead`), only the
    /// one the adapter keeps moving with it is in it; an idle one is not.
    static func feedsLoadedHead(bay: AceBay, channel: FeedChannel?, sensorLoaded: Bool, sharesHead: Bool) -> Bool {
        guard bay.toolhead != nil, headLoaded(channel: channel, sensorLoaded: sensorLoaded) else { return false }
        return !sharesHead || bay.motion != .idle
    }

    /// Filament sits at the feeder, ready for Load. Without a channel the bay says so.
    private static func hasFilamentToLoad(channel: FeedChannel?, bay: AceBay?) -> Bool {
        guard let channel else { return bay?.hasFilament == true }
        if channel.state.isEmpty { return channel.filamentDetected || bay?.hasFilament == true }
        return channel.hasFilamentToLoad
    }

    /// A feed the app tracks, or one the channel reports moving (started elsewhere).
    static func isRunning(channel: FeedChannel?, tracked: Bool) -> Bool {
        tracked || channel?.phase == .loading || channel?.phase == .unloading
    }

    private static func isMoving(_ motion: AceBayMotion) -> Bool {
        switch motion {
        case .loading, .feeding, .unloading, .rollingBack: true
        case .idle, .following, .other: false
        }
    }
}

/// The feed section of a sheet. Put it in a Form; it shows nothing when no
/// Load, Unload or Set Filament applies.
struct FeedControls: View {
    let toolhead: ToolheadState
    let bay: AceBay?
    let linkedSpool: Spool?
    /// The bay this section sits in (a bay sheet): under multiACE Load comes from it.
    var bayKey: AceBayKey?
    /// Set Filament's assignment, confirmed by the sheet: this section can go
    /// while the write runs (the bay empties, the ACE unlinks).
    let assign: (PendingAssignment) -> Void

    @EnvironmentObject private var printer: PrinterService
    @State private var tapped: FeedControlsAction?
    @State private var confirming: FeedControlsAction?
    @State private var settingByHand = false
    @State private var unconfirmed: String?
    @State private var failure: String?

    private var channel: FeedChannel? { printer.feed[toolhead.index] }

    private var phase: FeedPhase? { channel?.phase }

    private var isRunning: Bool {
        FeedControlsPlan.isRunning(channel: channel, tracked: tapped != nil || printer.runningFeed.contains(toolhead.index))
    }

    /// What applies to this toolhead at all, whether or not it is allowed right now.
    private var offered: FeedControlsAction? {
        FeedControlsPlan.actions(channel: channel, sensorLoaded: toolhead.isLoaded, bay: bay, activity: .idle, running: false).first { $0.isFeed }
    }

    private var isAllowed: Bool {
        printer.connection == .online
            && FeedControlsPlan.actions(
                channel: channel, sensorLoaded: toolhead.isLoaded, bay: bay, activity: printer.activity, running: isRunning,
                ejecting: printer.ejecting.contains { $0.toolhead == toolhead.index }
            )
                .contains { $0.isFeed }
    }

    var body: some View {
        Group {
          if offered != nil || isRunning || unconfirmed != nil || failure != nil || confirming != nil {
            Section {
                row
                    .alert(
                    Text("Couldn't Finish", comment: "Feed controls alert title: a Load or Unload on a toolhead failed."),
                    isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })
                ) {
                    Button("OK", role: .cancel) {}
                } message: {
                    Text(failureMessage)
                }
                .confirmationDialog(
                    confirmTitle, isPresented: Binding(get: { confirming != nil }, set: { if !$0 { confirming = nil } }),
                    titleVisibility: .visible
                ) {
                    if let confirming {
                        Button(buttonTitle(confirming)) { start(confirming) }
                    }
                    Button("Cancel", role: .cancel) {}
                } message: {
                    Text(confirmMessage)
                }
                .sheet(isPresented: $settingByHand) { ToolheadManualView(toolhead: toolhead) }
            } footer: {
                footer
            }
            .listRowInsets(EdgeInsets())
            .listRowBackground(Color.clear)
          }
        }
    }

    @ViewBuilder private var row: some View {
        if isRunning {
            HStack(spacing: 12) {
                ProgressView()
                Text(runningText).font(.body.weight(.semibold))
            }
            .frame(maxWidth: .infinity, minHeight: 50)
            .accessibilityElement(children: .combine)
        } else if let action = offered {
            ToolheadBigButton(title: buttonTitle(action), systemImage: symbol(action), prominent: true) { tap(action) }
                .disabled(!isAllowed)
        } else {
            // Keeps the alert and dialog presented when nothing is offered any more.
            Color.clear.frame(height: 1)
        }
    }

    @ViewBuilder private var footer: some View {
        VStack(alignment: .leading, spacing: 4) {
            if printer.activity.blocksWrites {
                Text("Not while a print is running.", comment: "Feed controls footer: Load, Unload and Set Filament are off while a print runs.")
            } else if offered == .setFilament {
                Text("The ACE can't read this spool's material from its tag. Set it before loading.", comment: "Feed controls footer under Set Filament: the ACE could not read the material from the spool's tag, so it must be set before Load.")
            }
            if let unconfirmed { Text(unconfirmed).foregroundStyle(.orange) }
        }
        .font(.body)
        .padding(.horizontal)
    }

    // MARK: - Actions

    private func tap(_ action: FeedControlsAction) {
        unconfirmed = nil
        switch action {
        case .load, .unload:
            confirming = action
        case .setFilament:
            if let linkedSpool {
                assign(PendingAssignment(
                    spool: linkedSpool, tag: ToolheadAssignmentWarning.pickedTag(for: linkedSpool), toolhead: toolhead.index
                ))
            } else {
                settingByHand = true
            }
        case .eject, .stop:
            break
        }
    }

    private func start(_ action: FeedControlsAction) {
        tapped = action
        unconfirmed = nil
        let index = toolhead.index
        Task {
            let outcome = action == .load ? await printer.load(toolhead: index, from: bayKey) : await printer.unload(toolhead: index)
            tapped = nil
            switch outcome {
            case .done, .stopped: break
            case .notConfirmed(let message): unconfirmed = message
            case .failed(let message): failure = message
            }
        }
    }

    // MARK: - Text

    private func buttonTitle(_ action: FeedControlsAction) -> String {
        let name = toolhead.name
        switch action {
        case .load:
            return String(localized: "Load \(name)", comment: "Feed controls button: load filament into a toolhead. The placeholder is the toolhead such as T4.")
        case .unload:
            return String(localized: "Unload \(name)", comment: "Feed controls button: unload filament from a toolhead. The placeholder is the toolhead such as T4.")
        case .setFilament:
            if let linkedSpool {
                let spool = linkedSpool.listTitle
                return String(localized: "Set Filament from \(spool)", comment: "Feed controls button: tell the printer what this bay holds, from the Library spool linked to its tag. The placeholder is the spool's name.")
            }
            return String(localized: "Set Filament", comment: "Feed controls button: tell the printer what this bay holds, by hand.")
        case .eject, .stop:
            return ""
        }
    }

    private func symbol(_ action: FeedControlsAction) -> String {
        switch action {
        case .load: "arrow.down.to.line"
        case .unload: "arrow.up.to.line"
        case .setFilament: linkedSpool == nil ? "pencil" : "arrow.left.arrow.right"
        case .eject: "eject"
        case .stop: "stop.fill"
        }
    }

    private var runningText: String {
        let name = toolhead.name
        if phase == .unloading || tapped == .unload {
            return String(localized: "Unloading \(name)…", comment: "Feed controls: an Unload is running on a toolhead. The placeholder is the toolhead such as T4.")
        }
        if phase == .loading || tapped == .load {
            return String(localized: "Loading \(name)…", comment: "Feed controls: a Load is running on a toolhead. The placeholder is the toolhead such as T4.")
        }
        return String(localized: "Working on \(name)…", comment: "Feed controls: the printer is moving filament on a toolhead for an action started elsewhere. The placeholder is the toolhead such as T4.")
    }

    private var confirmTitle: String {
        confirming.map(buttonTitle) ?? ""
    }

    private var confirmMessage: String {
        let name = toolhead.name
        if confirming == .load {
            return String(localized: "\(name) heats up and pulls the filament in.", comment: "Feed controls confirmation: what Load does. The placeholder is the toolhead such as T4.")
        }
        if let bay {
            let lane = bay.lane
            return String(localized: "\(name) heats up, and the ACE pulls the filament back out of bay \(lane).", comment: "Feed controls confirmation: what Unload does on a toolhead fed by an ACE. Placeholders in order: the toolhead such as T4, and the bay number 1 to 4.")
        }
        return String(localized: "\(name) heats up and pushes the filament back out.", comment: "Feed controls confirmation: what Unload does on a toolhead without an ACE. The placeholder is the toolhead such as T4.")
    }

    private var failureMessage: String {
        let advice = String(localized: "If the printer shows an error, dismiss it on its screen first.", comment: "Feed controls alert: advice after a Load or Unload failed.")
        return [failure, advice].compactMap { $0 }.joined(separator: "\n\n")
    }
}
