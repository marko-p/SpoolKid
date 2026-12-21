//
//  AceBaySheet.swift
//  SpoolKid
//
//  Purpose: One ACE 2 Pro bay: what is in it, which toolhead it feeds, its
//  state, and the actions for it (Load, Unload, Set Filament, Eject, Stop).
//  The sheet reads the bay live, so it follows the printer; nothing is shown
//  as done until the printer's own state says so.
//

//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

import SwiftUI

/// Reads the unit and bay live from the printer and the Library spool from the store.
struct AceBaySheet: View {
    let selection: AceBaySelection
    @EnvironmentObject private var printer: PrinterService
    @EnvironmentObject private var store: SpoolDataStore

    var body: some View {
        let units = printer.ace.units
        let unit = units.first { $0.id == selection.unit }
        let bay = unit?.bays.first { $0.lane == selection.lane }
        let toolhead = bay?.toolhead.flatMap { index in printer.toolheads.first { $0.index == index } }
        AceBayContent(
            unit: unit, bay: bay,
            spool: bay?.tagUID.flatMap { SpoolMappingService.spool(in: store.spools, claiming: $0) },
            offeredSpool: offeredSpool(unit: unit, bay: bay, toolhead: toolhead),
            lane: selection.lane
        )
    }
}

extension AceBaySheet {
    /// Only the bay that feeds its head offers: an idle bay sharing the head
    /// holds a spool that isn't in it.
    private func offeredSpool(unit: AceUnit?, bay: AceBay?, toolhead: ToolheadState?) -> Spool? {
        guard let unit, let bay, let toolhead,
              AceSpoolOffer.bayOffers(bay, unit: unit.object, ace: printer.ace) else { return nil }
        return AceSpoolOffer.spool(for: toolhead, printer: printer, store: store)
    }
}

/// The sheet without a store, so previews need no connection.
struct AceBayContent: View {
    let unit: AceUnit?
    let bay: AceBay?
    /// The Library spool linked to the bay's tag.
    let spool: Spool?
    /// That spool, while the toolhead the bay feeds doesn't show it (`AceSpoolOffer`).
    var offeredSpool: Spool? = nil
    /// The bay number, for the title when the bay has vanished.
    let lane: Int

    @EnvironmentObject private var printer: PrinterService
    @Environment(\.dismiss) private var dismiss
    @State private var confirmingEject = false
    @State private var working: Work?
    @State private var unconfirmed: String?
    @State private var failure: String?
    /// Hosted here, not in the offer's section, which goes once the spool lands.
    @State private var assigning: PendingAssignment?
    @State private var assigningNow = false

    private enum Work { case ejecting, stopping }

    private var toolhead: ToolheadState? {
        bay?.toolhead.flatMap { index in printer.toolheads.first { $0.index == index } }
    }

    private var isReachable: Bool { printer.connection == .online && (unit?.isLinked ?? false) }

    private var channel: FeedChannel? { bay?.toolhead.flatMap { printer.feed[$0] } }

    private var isRunning: Bool {
        FeedControlsPlan.isRunning(
            channel: channel, tracked: (bay?.toolhead).map { printer.runningFeed.contains($0) } == true
        )
    }

    /// An Eject, or the Stop itself, is in flight on this bay: no feed action, but Stop stays.
    private var isEjecting: Bool {
        working != nil || printer.ejecting.contains { $0.unit == unit?.object && $0.lane == (bay?.lane ?? lane) }
    }

    private var plan: [FeedControlsAction] {
        FeedControlsPlan.actions(channel: channel, sensorLoaded: toolhead?.isLoaded == true, bay: bay, activity: printer.activity, running: isRunning, ejecting: isEjecting, sharesHead: sharesHead)
    }

    private var sharesHead: Bool { bay.map(printer.ace.sharesHead) ?? false }

    var body: some View {
        NavigationStack {
            Form {
                if let unit, unit.isLinked, let bay {
                    spoolSection(bay)
                    if let toolhead {
                        AceSpoolOfferSection(
                            offered: offeredSpool, toolhead: toolhead, bay: bay,
                            isEnabled: isReachable && !printer.activity.blocksWrites && !assigningNow
                        ) { assigning = $0 }
                        // Not disabled while an assignment runs: Stop stays usable.
                        FeedControls(toolhead: toolhead, bay: bay, linkedSpool: spool, bayKey: AceBayKey(unit: unit.object, lane: bay.lane)) { if !assigningNow { assigning = $0 } }
                            .disabled(!isReachable)
                    }
                    bayActions(bay, in: unit)
                } else {
                    Section {
                        Text("Not connected", comment: "Bay sheet: the ACE 2 Pro unit this bay belongs to is not connected or has gone.")
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .navigationTitle(String(localized: "Bay \(bay?.lane ?? lane)", comment: "Bay sheet title. The placeholder is the bay number 1 to 4."))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } }
            }
            .alert(
                Text("Couldn't Finish", comment: "Bay sheet alert title: an Eject or Stop failed."),
                isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })
            ) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(failure ?? "")
            }
            .assignSpoolConfirmation($assigning, working: $assigningNow)
            .onChange(of: bay?.hasFilament) { unconfirmed = nil }
            .onChange(of: bay?.motion) { unconfirmed = nil }
            .safeAreaInset(edge: .bottom) {
                // Pinned, so the safety Stop shows at the sheet's half height too.
                if let unit, unit.isLinked, let bay { stopBar(bay, in: unit) }
            }
        }
        .presentationDetents([.medium, .large])
    }

    // MARK: - Spool

    private func spoolSection(_ bay: AceBay) -> some View {
        Section {
            if let spool {
                NavigationLink {
                    SpoolPageLink(spoolID: spool.id)
                } label: {
                    spoolRow(colors: spool.filament.colors, title: spool.listTitle, detail: spool.remainingWeightText.map {
                        String(localized: "\($0) left", comment: "Bay sheet: the Library spool's weight left. The placeholder is the weight such as 850 g.")
                    })
                }
                .frame(minHeight: 44)
            } else if bay.hasFilament {
                spoolRow(colors: bay.tagColorHex.map { FilamentColors(hexes: [$0]) } ?? FilamentColors(hexes: []), title: tagTitle(bay), detail: nil)
            } else {
                Text("Empty", comment: "Bay sheet: the bay holds no filament.").foregroundStyle(.secondary)
                    .frame(minHeight: 44, alignment: .leading)
            }
            if let toolhead {
                let name = toolhead.name
                Text("Feeds \(name)", comment: "Bay sheet: the toolhead this bay feeds. The placeholder is the toolhead such as T4.")
            }
            LabeledContent(String(localized: "State", comment: "Bay sheet row label: the bay's state, such as Ready or Blocked."), value: AceText.bayState(bay, headPhase: printer.headPhase(of: bay)))
            if bay.isBlocked {
                Text("The filament doesn't move. Clear the tube, then pull the filament out and push it in again.", comment: "Bay sheet: what to do when an ACE bay's filament is blocked.")
                    .font(.subheadline).foregroundStyle(.orange)
            }
        }
    }

    private func spoolRow(colors: FilamentColors, title: String, detail: String?) -> some View {
        HStack(spacing: 12) {
            FilamentSwatch(colors: colors, size: 44)
            VStack(alignment: .leading) {
                Text(title)
                if let detail { Text(detail).font(.subheadline).foregroundStyle(.secondary) }
            }
        }
    }

    /// The tag's brand, material and color, else "Unknown spool".
    private func tagTitle(_ bay: AceBay) -> String {
        let text = [bay.tagBrand, bay.tagMaterial].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " ")
        return text.isEmpty
            ? String(localized: "Unknown spool", comment: "Bay sheet: the bay holds filament whose tag the Library does not know and that carries no brand or material.")
            : text
    }

    // MARK: - Eject and Stop

    @ViewBuilder private func bayActions(_ bay: AceBay, in unit: AceUnit) -> some View {
        let actions = plan
        let offeredEject = FeedControlsPlan.actions(channel: channel, sensorLoaded: toolhead?.isLoaded == true, bay: bay, activity: .idle, running: false, sharesHead: sharesHead).contains(.eject)
        // Stays (disabled) while the Eject or Stop runs, even when the printer then
        // reports the channel moving: the button hosts the confirmation, and
        // removing it as that closes leaves the dialog presented, so the next
        // sheet fails ("already presenting"; live pass 2026-12-01).
        let showsEject = offeredEject || working != nil
        if showsEject || unconfirmed != nil {
            Section {
                if showsEject {
                    ToolheadBigButton(title: String(localized: "Eject", comment: "Bay sheet button: the ACE pulls the filament out of the bay."), systemImage: "eject", destructive: true) {
                        unconfirmed = nil
                        confirmingEject = true
                    }
                    .disabled(working != nil || !actions.contains(.eject) || !isReachable)
                    .confirmationDialog(
                        Text("Eject from bay \(bay.lane)?", comment: "Bay sheet: title of the Eject confirmation. The placeholder is the bay number 1 to 4."),
                        isPresented: $confirmingEject, titleVisibility: .visible
                    ) {
                        Button(String(localized: "Eject", comment: "Bay sheet: confirms the Eject."), role: .destructive) {
                            run(.ejecting) { await printer.eject(bay, of: unit) }
                        }
                        Button("Cancel", role: .cancel) {}
                    } message: {
                        Text("The ACE pulls the filament back out of bay \(bay.lane).", comment: "Bay sheet: what Eject does. The placeholder is the bay number 1 to 4.")
                    }
                }
            } footer: {
                VStack(alignment: .leading, spacing: 4) {
                    if printer.activity.blocksWrites {
                        Text("Not while a print is running.", comment: "Bay sheet footer: Eject is off while a print runs.")
                    }
                    if let unconfirmed { Text(unconfirmed).foregroundStyle(.orange) }
                }
                .font(.body)
                .padding(.horizontal)
            }
            .listRowInsets(EdgeInsets())
            .listRowBackground(Color.clear)
        }
    }

    /// What runs on the bay, and Stop while its lane moves.
    @ViewBuilder private func stopBar(_ bay: AceBay, in unit: AceUnit) -> some View {
        let offersStop = unit.canStopLane && plan.contains(.stop) && working != .stopping
        if working != nil || offersStop {
            VStack(spacing: 8) {
                if let working {
                    HStack(spacing: 12) {
                        ProgressView()
                        Text(working == .ejecting
                             ? String(localized: "Ejecting from bay \(bay.lane)…", comment: "Bay sheet: an Eject is running. The placeholder is the bay number 1 to 4.")
                             : String(localized: "Stopping…", comment: "Bay sheet: a Stop is running."))
                            .font(.body.weight(.semibold))
                    }
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .accessibilityElement(children: .combine)
                }
                if offersStop {
                    ToolheadBigButton(title: String(localized: "Stop", comment: "Bay sheet button: stop the ACE lane that is moving."), systemImage: "stop.fill", prominent: true) {
                        run(.stopping) { await printer.stopLane(bay, of: unit) }
                    }
                    .disabled(printer.connection != .online)
                }
            }
            .padding(.horizontal)
            .padding(.vertical, 12)
            .background(.bar)
        }
    }

    private func run(_ work: Work, _ action: @escaping () async -> PrinterActionOutcome) {
        working = work
        unconfirmed = nil
        Task {
            let outcome = await action()
            working = nil
            switch outcome {
            case .done, .stopped: break
            case .notConfirmed(let message): unconfirmed = message
            case .failed(let message): failure = message
            }
        }
    }
}

/// The Spool page, built where the store is in scope.
private struct SpoolPageLink: View {
    let spoolID: Int
    @EnvironmentObject private var store: SpoolDataStore

    var body: some View { SpoolPageView(store: store, spoolID: spoolID) }
}

// MARK: - Previews

private enum BayPreview {
    static func bay(
        hasFilament: Bool = true, blocked: Bool = false, motion: AceBayMotion = .idle,
        materialSet: Bool? = true, toolhead: Int? = 3
    ) -> AceBay {
        AceBay(
            lane: 4, hasFilament: hasFilament, motion: motion, isBlocked: blocked, error: nil,
            tagUID: nil, tagMaterial: hasFilament ? "PLA" : nil, tagBrand: hasFilament ? "Prusament" : nil,
            tagColorHex: hasFilament ? "E53935" : nil, materialSet: materialSet, toolhead: toolhead
        )
    }

    static func sheet(_ bay: AceBay) -> some View {
        let unit = AceUnit(
            object: "ace2k", name: nil, isLinked: true, chamberC: 25.8, humidity: 17,
            dryer: AceDryer(state: .idle, targetC: nil, remainingMinutes: nil, durationMinutes: nil, fault: nil, mode: .manual, humidityAllowed: false, lastTempC: 45, lastMinutes: 360),
            bays: [bay]
        )
        return AceBayContent(unit: unit, bay: bay, spool: nil, lane: bay.lane)
            .environmentObject(PrinterService())
    }
}

#Preview("Ready") { BayPreview.sheet(BayPreview.bay()) }
#Preview("Blocked") { BayPreview.sheet(BayPreview.bay(blocked: true)) }
#Preview("Empty") { BayPreview.sheet(BayPreview.bay(hasFilament: false)) }
#Preview("Needs Set Filament") { BayPreview.sheet(BayPreview.bay(materialSet: false)) }
#Preview("Feeding") { BayPreview.sheet(BayPreview.bay(motion: .feeding)) }

#if DEBUG
/// A multiACE bay whose lane is moving: an ace2k unit would show Stop here, a multiACE unit must not.
#Preview("multiACE bay (no Stop)") {
    let unit = AceFixture.multiAceUnits()[0]
    let fixture = unit.bays[0]
    let moving = AceBay(
        lane: fixture.lane, hasFilament: fixture.hasFilament, motion: .feeding, isBlocked: false, error: nil,
        tagUID: fixture.tagUID, tagMaterial: fixture.tagMaterial, tagBrand: fixture.tagBrand,
        tagColorHex: fixture.tagColorHex, materialSet: fixture.materialSet, toolhead: fixture.toolhead,
        slot: fixture.slot, tagFormat: fixture.tagFormat, sku: fixture.sku
    )
    return AceBayContent(unit: unit, bay: moving, spool: nil, lane: moving.lane)
        .environmentObject(PrinterService())
}
#endif
