//
//  SlotTagCard.swift
//  SpoolKid
//
//  Purpose: The scan hub's answer to a Bambu slot tag. The selected printer's slot offers Mount a Spool Here; another saved printer offers a switch; a printer the app does not know gets a plain sentence.
//

//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

import SwiftUI

struct SlotTagCard: View {
    let payload: SlotTagPayload
    @EnvironmentObject private var registry: PrinterRegistry
    @State private var switchRefusal: String?

    var body: some View {
        let resolution = SlotTagResolution.resolve(
            payload: payload, printers: registry.printers, selectedID: registry.selected?.id
        )
        VStack(spacing: 16) {
            switch resolution {
            case .selected:
                if let service = registry.bambuddy {
                    SelectedSlotCard(payload: payload, service: service)
                } else {
                    Text(verbatim: payload.name).font(.title2.weight(.semibold))
                }
            case .other(let printer):
                Text(resolution.message ?? "").multilineTextAlignment(.center)
                Button {
                    if !registry.select(printer.id) {
                        switchRefusal = PrinterRegistry.AddResult.busy.message
                    }
                } label: {
                    Text("Switch to \(printer.name)", comment: "Button on the scan result for a Bambu slot tag whose printer is saved but not showing. %@ is that printer's name.")
                }
                .buttonStyle(.borderedProminent)
                if let switchRefusal {
                    Text(switchRefusal).font(.subheadline).foregroundStyle(.red).multilineTextAlignment(.center)
                }
            case .unknown:
                Text(resolution.message ?? "").multilineTextAlignment(.center)
            }
        }
        .padding()
    }
}

private struct SelectedSlotCard: View {
    let payload: SlotTagPayload
    @ObservedObject var service: BamBuddyPrinterService
    @EnvironmentObject private var store: SpoolDataStore
    @State private var session: SlotTagPayload?

    var body: some View {
        let units = service.status?.units ?? []
        let name = service.status == nil ? payload.name : payload.slot.name(in: units)
        VStack(spacing: 16) {
            Label {
                Text("Printer slot · \(name)", comment: "Heading of the scan result for a Bambu slot tag. %@ is the slot's name, for example AMS 1 · Slot 2.")
            } icon: {
                Image(systemName: "printer.fill")
            }
            .font(.subheadline)
            .foregroundStyle(.secondary)

            tray

            Button("Mount a Spool Here") { session = payload }
                .buttonStyle(.borderedProminent)
                .disabled(service.mountAvailability != .available || service.isMounting)

            switch service.mountAvailability {
            case .available:
                EmptyView()
            case .checking:
                HStack(spacing: 8) {
                    ProgressView()
                    Text("Checking whether this printer can mount spools…", comment: "Shown under Mount a Spool Here on the scan result for a Bambu slot tag while the printer's Mount availability is being checked.")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
            case .unavailable(let reason):
                Text(verbatim: reason).font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
        }
        // The Printer tab may never have been opened (or the printer was switched here): check now.
        .task(id: ObjectIdentifier(service)) {
            if store.spools.isEmpty { await store.fetchSpools() }
            await service.ensureMountReady(spools: store.spools)
        }
        .sheet(item: Binding(get: { session.map(Session.init) }, set: { session = $0?.payload })) { session in
            NavigationStack { LocationAssignmentView(presetSlot: session.payload, mountService: service) }
        }
    }

    private struct Session: Identifiable {
        let payload: SlotTagPayload
        var id: String { "\(payload.slot.ams)-\(payload.slot.tray)" }
    }

    /// The tray the way the Printer tab shows it.
    @ViewBuilder
    private var tray: some View {
        if let tray = service.status?.tray(at: payload.slot) {
            HStack(spacing: 12) {
                if tray.isLoaded {
                    FilamentSwatch(colors: FilamentColors(hexes: tray.colorHex.map { [$0] } ?? []), size: 28)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(verbatim: tray.material ?? "").font(.body)
                        if let sub = tray.subBrand, sub != tray.material {
                            Text(verbatim: sub).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                } else {
                    Circle().strokeBorder(Color.swatchBorder, style: StrokeStyle(lineWidth: 1, dash: [3])).frame(width: 28, height: 28)
                    Text("Empty").foregroundStyle(.secondary)
                }
            }
        }
    }
}
