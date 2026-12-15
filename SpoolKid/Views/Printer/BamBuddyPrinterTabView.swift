//
//  BamBuddyPrinterTabView.swift
//  SpoolKid
//
//  Purpose: The Printer tab of a Bambu printer reached through BamBuddy: the info card and the AMS cards, live, with a bottom bar of Refresh, Load, Unload and Scan Tag. The U1 has its own PrinterTabView.
//

//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//


import SwiftUI

struct BamBuddyPrinterTabView: View {
    @ObservedObject var service: BamBuddyPrinterService
    @EnvironmentObject private var store: SpoolDataStore
    @EnvironmentObject private var registry: PrinterRegistry
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.readerAvailability) private var readers
    @StateObject private var nfcManager = NFCManager()
    @State private var slotWriteBlocked: String?
    @State private var slotWriteFailure: String?
    @State private var layout = BambuPrinterLayoutStore()
    @State private var showCustomize = false
    @State private var showSettings = false
    @State private var showsAdd = false
    @State private var mountSlot: SlotTagPayload?
    /// The slot whose sheet is open, and what to run once that sheet has closed (Mount, Write Slot Tag).
    @State private var sheetSlot: BambuSlot?
    @State private var afterSheet: (() -> Void)?
    /// The unit whose dryer sheet is open.
    @State private var dryerUnit: Int?
    /// Whether this tab is the one showing. The tab view keeps hidden tabs alive, so polling follows this, not the view's life.
    @State private var isShowing = false
    /// Load is picking a slot, and the slot picked, awaiting its confirmation.
    @State private var isPickingLoad = false
    @State private var loadTarget: BambuSlot?
    @State private var confirmingUnload = false
    /// The outcome of a bar command, shown from the tab: no sheet that could close mid-command hosts it.
    @State private var outcome: BambuCommandOutcome?
    /// The spool a scan found, awaiting the choice of its slot, and the Mount that choice starts.
    @State private var scannedSpool: Spool?
    @State private var pendingMount: PendingMount?
    @State private var scanProblem: String?
    /// Why Mount is unavailable, told when Scan Tag is tapped.
    @State private var mountProblem: String?

    private var isOnline: Bool { service.connection == .online && service.status?.connected == true }

    private var bar: BambuBarState {
        BambuBarState.make(
            status: service.status, isOnline: isOnline, isBusy: service.isBusy,
            mountAvailability: service.mountAvailability)
    }

    private var newestSpool: Spool? { BamBuddySpoolMatch.newest(in: store.spools) }

    private struct MountSession: Identifiable {
        let slot: SlotTagPayload
        var id: String { "\(slot.slot.ams)-\(slot.slot.tray)" }
    }

    private struct DryerSession: Identifiable {
        let unit: Int
        var id: Int { unit }
    }

    /// Polling runs while a printer's tab is showing: a new service or a change of visibility restarts it.
    private struct PollKey: Equatable {
        let service: ObjectIdentifier
        let showing: Bool
    }

    /// The service is part of the key: a switch to another printer must check its Mount availability too.
    private struct NewestKey: Equatable {
        let service: ObjectIdentifier
        let id: Int?
        let registered: Date?
    }

    private var dialogs: some View {
        stack
        .onChange(of: nfcManager.isScanning) { _, isScanning in
            if !isScanning { finishScan() }
        }
        // A pick that can no longer be made (the printer went offline or started printing) ends.
        .onChange(of: bar.loadEnabled) { _, enabled in
            if !enabled { isPickingLoad = false }
        }
        .confirmationDialog(
            loadTarget.flatMap { slot in service.status.map { BambuLoadText.confirmTitle(slot: slot, status: $0) } } ?? "",
            isPresented: Binding(get: { loadTarget != nil }, set: { if !$0 { loadTarget = nil } }),
            titleVisibility: .visible, presenting: loadTarget
        ) { slot in
            Button("Load") {
                isPickingLoad = false
                run { await service.load(slot) }
            }
        } message: { slot in
            if let line = service.status.flatMap({ BambuLoadText.unloadFirstLine(status: $0, loading: slot) }) { Text(line) }
        }
        .confirmationDialog(
            service.status.map { BambuBarState.unloadTitle(status: $0) } ?? "",
            isPresented: $confirmingUnload, titleVisibility: .visible
        ) {
            Button("Unload") { run { await service.unload() } }
        }
        .confirmationDialog(
            "Which slot?",
            isPresented: Binding(get: { scannedSpool != nil }, set: { if !$0 { scannedSpool = nil } }),
            presenting: scannedSpool
        ) { spool in
            ForEach(allSlots, id: \.self) { slot in
                Button(slot.name(in: service.status?.units ?? [])) {
                    // After this dialog has gone: a popup raised from a dialog's own button is silently not shown.
                    Task {
                        try? await Task.sleep(for: .milliseconds(350))
                        pendingMount = PendingMount(spool: spool, slot: slot)
                    }
                }
            }
        } message: { spool in
            Text(spool.listTitle)
        }
        .mountSpoolConfirmation($pendingMount, service: service)
        .alert(
            outcome?.alertTitle ?? "",
            isPresented: Binding(get: { outcome != nil }, set: { if !$0 { outcome = nil } }),
            presenting: outcome
        ) { _ in
            Button("OK", role: .cancel) {}
        } message: { outcome in
            if let message = outcome.alertMessage { Text(message) }
        }
        .alert("Mount Unavailable", isPresented: Binding(get: { mountProblem != nil }, set: { if !$0 { mountProblem = nil } })) {
        Button("OK", role: .cancel) {}
    } message: {
        Text(mountProblem ?? "")
    }
    .alert("Can't Use This Tag", isPresented: Binding(get: { scanProblem != nil }, set: { if !$0 { scanProblem = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(scanProblem ?? "")
        }
    }

    var body: some View {
        dialogs
        .onAppear {
            isShowing = true
            Task { await store.fetchSpools() }
        }
        // Starts while the tab shows, and when a switch brings a new service; a repeat start is a no-op.
        .task(id: PollKey(service: ObjectIdentifier(service), showing: isShowing)) {
            if isShowing { service.start() }
        }
        .onDisappear {
            isShowing = false
            service.stop()
        }
        .onChange(of: scenePhase) { _, phase in
            // A hidden tab never restarts polling when the app comes back.
            guard isShowing else { return }
            if phase == .active {
                service.start()
                Task { await service.checkMountAvailability(newestSpool: newestSpool) }
            } else if phase == .background {
                service.stop()
            }
        }
        .task(id: NewestKey(service: ObjectIdentifier(service), id: newestSpool?.id, registered: newestSpool?.registered)) {
            await service.checkMountAvailability(newestSpool: newestSpool)
        }
    }

    private func amsCards(_ status: BamBuddyStatus) -> some View {
        BambuAmsCards(
            cards: BambuAmsCardDisplay.cards(
                status: status, serial: service.printer.bambuddy?.serial ?? "",
                assignments: service.assignments, spools: store.spools),
            isOnline: isOnline,
            showsDryer: true,
            pickable: isPickingLoad ? BambuBarState.pickableSlots(in: status) : nil,
            isBusy: service.isBusy,
            onDry: { dryerUnit = $0 },
            onSlot: { slot in
                if isPickingLoad { loadTarget = slot } else { sheetSlot = slot }
            }
        )
    }

    private var stack: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    if layout.isVisible(.status) { infoCard }
                    if layout.isVisible(.ams), let status = service.status { amsCards(status) }
                }
                .frame(maxWidth: .infinity)
                .padding()
            }
            .background(Color(.systemGroupedBackground).ignoresSafeArea())
            .refreshable { await service.refresh() }
            .floatingBottomBar(alignedToTabBar: false) {
                if isPickingLoad { pickBar } else { normalBar }
            }
            .navigationTitle("Printer")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    PrinterPickerMenu(
                        registry: registry,
                        title: registry.selected?.name ?? "",
                        rows: PrinterMenuRows.rows(printers: registry.printers, selected: registry.selected?.id, busy: service.isBusy),
                        showsAdd: $showsAdd,
                        showsSettings: $showSettings
                    )
                    .equatable()
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button { showCustomize = true } label: { Image(systemName: "slider.horizontal.3") }
                        .accessibilityLabel(Text("Customize Printer tab", comment: "VoiceOver label of the Printer tab's toolbar button that opens the list of cards to show or hide."))
                }
            }
            .sheet(isPresented: $showCustomize, onDismiss: { layout = BambuPrinterLayoutStore() }) {
                CardCustomizeView(
                    store: layout,
                    footer: Text("The external spool holder is shown with the AMS units.", comment: "Footer of a Bambu printer's Printer tab Customize list: where the external spool holder card appears."),
                    onDone: { showCustomize = false }
                )
            }
            .sheet(item: $sheetSlot, onDismiss: {
                afterSheet?()
                afterSheet = nil
            }) { slot in
                BambuSlotSheet(
                    slot: slot, service: service,
                    canWriteTag: readers.deviceReadsNFC && service.printer.bambuddy?.serial.isEmpty == false,
                    onMount: { slot in
                        afterSheet = {
                            guard let serial = service.printer.bambuddy?.serial, let units = service.status?.units else { return }
                            mountSlot = SlotTagPayload(serial: serial, slot: slot, name: slot.name(in: units))
                        }
                    },
                    onWriteTag: { slot in
                        afterSheet = {
                            guard let serial = service.printer.bambuddy?.serial, !serial.isEmpty, let units = service.status?.units else { return }
                            // A tag that has an owner is refused, as a location tag refuses it.
                            nfcManager.writeSlotTag(
                                SlotTagPayload(serial: serial, slot: slot, name: slot.name(in: units)),
                                blockedUIDs: store.ownedTagUIDs
                            )
                        }
                    }
                )
            }
            .sheet(item: Binding(get: { mountSlot.map(MountSession.init) }, set: { mountSlot = $0?.slot })) { session in
                NavigationStack { LocationAssignmentView(presetSlot: session.slot, mountService: service) }
            }
            .sheet(item: Binding(get: { dryerUnit.map(DryerSession.init) }, set: { dryerUnit = $0?.unit })) { session in
                BambuDryerSheet(unitID: session.unit, service: service)
            }
            .onChange(of: nfcManager.lastSlotWrite) { _, result in
                switch result {
                case .blocked(let uid):
                    let holder = store.owner(ofTagUID: uid).label
                    slotWriteBlocked = holder.isEmpty
                        ? String(localized: "That tag already belongs to something else. Release it there first.", comment: "Alert message when a slot tag cannot be written because the tag has an owner that could not be named.")
                        : String(localized: "That tag belongs to \(holder). Release it there first.", comment: "Alert message when a slot tag cannot be written because the tag has an owner. %@ is the spool, filament or location that holds it.")
                case .failed(let reason): slotWriteFailure = reason
                case .written, nil: break
                }
            }
            .alert("Tag Can't Be Used", isPresented: Binding(
                get: { slotWriteBlocked != nil }, set: { if !$0 { slotWriteBlocked = nil } }
            ), presenting: slotWriteBlocked) { _ in
                Button("OK", role: .cancel) {}
            } message: { Text($0) }
            .alert("Slot Tag Not Written", isPresented: Binding(
                get: { slotWriteFailure != nil }, set: { if !$0 { slotWriteFailure = nil } }
            ), presenting: slotWriteFailure) { _ in
                Button("OK", role: .cancel) {}
            } message: { Text($0) }
            .navigationDestination(isPresented: $showSettings) {
                if let id = registry.selected?.id { PrinterSettingsView(mode: .edit(id)) }
            }
            .navigationDestination(isPresented: $showsAdd) { PrinterSettingsView(mode: .add) }
        }
    }

    /// Every slot of the printer, in order: the AMS and HT trays, then the external holder.
    private var allSlots: [BambuSlot] {
        (service.status?.units ?? []).flatMap { unit in unit.trays.map { BambuSlot(ams: unit.id, tray: $0.id) } } + [.external]
    }

    private var normalBar: some View {
        HStack(spacing: FloatingBottomBarMetrics.largeButtonSpacing) {
            BottomBarButton(
                title: service.runningCommand == .reread
                    ? String(localized: "Re-reading…", comment: "Bambu printer bottom bar: the Refresh button's title while the printer is re-reading the RFID tags of its AMS slots.")
                    : String(localized: "Refresh", comment: "Printer tab bottom bar icon button: reload the toolhead state."),
                systemImage: "arrow.clockwise", large: true
            ) {
                run { await service.rereadTags() }
            }
            .disabled(!bar.refreshEnabled)
            BottomBarButton(title: String(localized: "Load", comment: "Bambu printer bottom bar icon button: pick a slot to load."), systemImage: "arrow.down.to.line", large: true) {
                isPickingLoad = true
            }
            .disabled(!bar.loadEnabled)
            BottomBarButton(title: String(localized: "Unload", comment: "Bambu printer bottom bar icon button: unload the loaded filament."), systemImage: "arrow.up.to.line", large: true) {
                confirmingUnload = true
            }
            .disabled(!bar.unloadEnabled)
            if readers.deviceReadsNFC {
                BottomBarButton(title: String(localized: "Scan Tag", comment: "Printer tab bottom bar icon button: read an NFC tag at an RFID reader."), systemImage: "wave.3.right", prominent: true, large: true) {
                    if case .unavailable(let reason) = service.mountAvailability {
                        mountProblem = reason
                    } else {
                        nfcManager.startScanning(rejectingLocationTags: true)
                    }
                }
                .disabled(!bar.scanEnabled)
            }
        }
    }

    /// While Load picks a slot: one line, and Cancel.
    private var pickBar: some View {
        VStack(spacing: 10) {
            Text("Tap a slot to load", comment: "Bambu printer bottom bar: the line shown while picking which slot to Load. The user taps an AMS slot.")
                .font(.subheadline)
                .padding(.horizontal, 14).padding(.vertical, 8)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
            BottomBarButton(title: String(localized: "Cancel", comment: "Printer tab, batch Load or Unload: leave the toolhead picking without starting."), systemImage: "xmark", large: true) {
                isPickingLoad = false
            }
        }
    }

    /// Runs a command; anything but a confirmed result is told in an alert.
    private func run(_ command: @escaping () async -> BambuCommandOutcome) {
        Task {
            let result = await command()
            if result != .confirmed { outcome = result }
        }
    }

    /// Resolves a scan as the U1 tab does: the tag's link, then the spool id it names. A slot or location tag is no spool.
    private func finishScan() {
        guard let result = nfcManager.scanResult else { return }
        nfcManager.scanResult = nil
        if result.slotTag != nil {
            scanProblem = String(localized: "This is a slot tag, not a spool tag.", comment: "Bambu printer Printer tab alert: the scanned tag is a SpoolKid slot tag, but a spool's tag was needed.")
            return
        }
        if result.locationTag != nil {
            scanProblem = String(localized: "This is a location tag, not a spool tag.", comment: "Bambu printer Printer tab alert: the scanned tag is a location tag, but a spool's tag was needed.")
            return
        }
        let spool = result.cardUID.flatMap { SpoolMappingService.spool(in: store.spools, claiming: $0) }
            ?? result.tagData?.spoolmanId.flatMap { id in store.spools.first { $0.id == id } }
        guard let spool else {
            scanProblem = String(localized: "No Library spool is linked to this tag.", comment: "Printer tab alert after scanning a tag: no spool in the Library has this tag.")
            return
        }
        scannedSpool = spool
    }

    /// The info card; its clock ticks every 30 s so the time left stays current.
    private var infoCard: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            PrinterInfoCard(display: PrinterInfoCardDisplay.make(
                bambuddy: service.status, connection: service.connection,
                model: service.printer.bambuddy?.modelName ?? "Bambu Lab",
                address: service.printer.address, now: context.date
            ))
        }
    }
}
