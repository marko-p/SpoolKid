//
//  PrusaPrinterTabView.swift
//  SpoolKid
//
//  Purpose: The Printer tab for a Prusa printer reached through Prusa
//  Connect Local, laid out like the U1's: the info card, the camera card,
//  one drawn head per tool (the spool Spoolman Connect has there, else the
//  printer's material), and the bottom bar Refresh, Load, Unload and Scan
//  Tag. A head opens its sheet; Scan Tag asks which head, then the Assign
//  popup confirms.
//

//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

import SwiftUI

struct PrusaPrinterTabView: View {
    @ObservedObject var service: PrusaConnectPrinterService
    @EnvironmentObject private var store: SpoolDataStore
    @EnvironmentObject private var registry: PrinterRegistry
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.readerAvailability) private var readers
    @StateObject private var nfcManager = NFCManager()
    @State private var layout = PrusaPrinterLayoutStore()
    @State private var showCustomize = false
    @State private var showSettings = false
    @State private var showsAdd = false
    /// Whether this tab is the one showing. The tab view keeps hidden tabs alive, so polling follows this.
    @State private var isShowing = false
    @State private var openHead: PrusaHead?
    @State private var scannedSpool: Spool?
    @State private var pending: PendingPrusaAssign?
    @State private var confirmsLoad = false
    @State private var confirmsUnload = false
    @State private var feedOutcome: PrusaCommandOutcome?
    @State private var scanProblem: String?
    @State private var assignProblem: String?
    @State private var refreshProblem: String?
    @State private var viewportWidth: CGFloat = 0
    @State private var showsSetupGuide = false

    private var isOnline: Bool { service.connection == .online }
    private var activeHead: PrusaHead? { service.activeHead }
    private var canFeed: Bool { isOnline && !service.isPrinting && !service.isBusy && activeHead != nil }

    /// Polling runs while the tab is showing: a new service or a change of visibility restarts it.
    private struct PollKey: Equatable {
        let service: ObjectIdentifier
        let showing: Bool
    }

    /// Availability is re-checked when the service or the backend's spools change.
    private struct SpoolsKey: Equatable {
        let service: ObjectIdentifier
        let target: String
        let ids: [Int]
    }

    var body: some View {
        dialogs
            .onAppear {
                isShowing = true
                Task { await store.fetchSpools() }
            }
            .task(id: PollKey(service: ObjectIdentifier(service), showing: isShowing)) {
                if isShowing { service.start() }
            }
            .onDisappear {
                isShowing = false
                service.stop()
                service.stopCameras()
            }
            .onChange(of: scenePhase) { _, phase in
                guard isShowing else { return }
                if phase == .active {
                    service.start()
                    Task { await service.ensureAssignReady(spools: store.spools) }
                } else if phase == .background {
                    service.stop()
                }
            }
            .task(id: SpoolsKey(service: ObjectIdentifier(service), target: store.connectionTarget, ids: store.spools.map(\.id))) {
                await service.ensureAssignReady(spools: store.spools)
            }
    }

    private var dialogs: some View {
        stack
            .onChange(of: nfcManager.isScanning) { _, isScanning in
                if !isScanning { finishScan() }
            }
            .confirmationDialog(
                Text("Which head?", comment: "Prusa printer tab: after a spool tag was scanned, the dialog asking which head or MMU slot to assign the spool to."),
                isPresented: Binding(get: { scannedSpool != nil }, set: { if !$0 { scannedSpool = nil } }),
                presenting: scannedSpool
            ) { spool in
                ForEach(service.targets) { target in
                    Button(target.name) {
                        // After this dialog has gone: a popup raised from a dialog's own button is silently not shown.
                        Task {
                            try? await Task.sleep(for: .milliseconds(350))
                            pending = PendingPrusaAssign(spool: spool, target: target)
                        }
                    }
                }
            } message: { spool in
                Text(spool.listTitle)
            }
            .prusaAssignConfirmation($pending, service: service)
            .confirmationDialog(loadTitle, isPresented: $confirmsLoad, titleVisibility: .visible) {
                Button("Load") { feed { await service.load(material: loadMaterial) } }
            } message: {
                Text("The printer loads filament into its active head.", comment: "Confirmation message before Load on a Prusa printer: Prusa Connect's Load acts on the head the printer has active.")
            }
            .confirmationDialog(
                Text("Unload \(activeHead?.name ?? "")?", comment: "Confirmation title before Unload on a Prusa printer. The placeholder is the head, such as Head 1."),
                isPresented: $confirmsUnload, titleVisibility: .visible
            ) {
                Button("Unload") { feed { await service.unload() } }
            }
            .alert(
                feedOutcome == .sent
                    ? String(localized: "Sent", comment: "Alert title after Load or Unload on a Prusa printer: Prusa Connect took the command.")
                    : String(localized: "Couldn't Send", comment: "Alert title when Load or Unload on a Prusa printer was refused."),
                isPresented: Binding(get: { feedOutcome != nil }, set: { if !$0 { feedOutcome = nil } }),
                presenting: feedOutcome
            ) { _ in
                Button("OK", role: .cancel) {}
            } message: { outcome in
                Text(outcome.message ?? PrusaFeedText.sent)
            }
            .alert(Text("Can't Assign", comment: "Alert title on a Prusa printer's Printer tab: Assign is off, with the reason."),
                   isPresented: Binding(get: { assignProblem != nil }, set: { if !$0 { assignProblem = nil } })) {
                if service.setupProblem != nil {
                    Button {
                        // After the alert has gone: a sheet raised from an alert's own button is not shown.
                        Task {
                            try? await Task.sleep(for: .milliseconds(350))
                            showsSetupGuide = true
                        }
                    } label: {
                        Text("How to Set Up", comment: "Button that opens the Spoolman Connect setup guide.")
                    }
                }
                Button("OK", role: .cancel) {}
            } message: {
                Text(assignProblem ?? "")
            }
            .alert("Can't Use This Tag", isPresented: Binding(get: { scanProblem != nil }, set: { if !$0 { scanProblem = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(scanProblem ?? "")
            }
            .alert("Can't Read Tags", isPresented: Binding(get: { refreshProblem != nil }, set: { if !$0 { refreshProblem = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(refreshProblem ?? "")
            }
    }

    private var stack: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    if layout.isVisible(.status) { infoCard }
                    if let problem = service.setupProblem {
                        SpoolmanConnectReminderCard(problem: problem) { showsSetupGuide = true }
                    }
                    if layout.isVisible(.camera), !service.cameras.isEmpty {
                        PrinterCameraCard(source: CameraCardSource(
                            isOnline: isOnline, cameras: service.cameras,
                            feed: { service.cameraFeed(for: $0) }, show: { service.showCameras($0) }))
                    }
                    headRow
                        .opacity(isOnline ? 1 : 0.5)
                        .disabled(!isOnline && service.device == nil)
                }
                .frame(maxWidth: .infinity)
                .padding()
            }
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { viewportWidth = $0 }
            .background(Color(.systemGroupedBackground).ignoresSafeArea())
            .refreshable { await refresh() }
            .floatingBottomBar(alignedToTabBar: false) { normalBar }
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
            .sheet(isPresented: $showCustomize, onDismiss: { layout = PrusaPrinterLayoutStore() }) {
                CardCustomizeView(
                    store: layout,
                    footer: Text("The heads are always shown.", comment: "Footer of a Prusa printer's Printer tab Customize list: the head cards can't be hidden."),
                    onDone: { showCustomize = false }
                )
            }
            .sheet(isPresented: $showsSetupGuide) {
                SpoolmanConnectGuideView(
                    problem: service.setupProblem, prusaConnectAddress: service.printer.address,
                    checkAgain: { await service.ensureAssignReady(spools: store.spools) })
            }
            .sheet(item: $openHead) { head in
                PrusaHeadSheet(headID: head.toolID, service: service)
            }
            .navigationDestination(isPresented: $showSettings) {
                if let id = registry.selected?.id { PrinterSettingsView(mode: .edit(id)) }
            }
            .navigationDestination(isPresented: $showsAdd) { PrinterSettingsView(mode: .add) }
        }
    }

    // MARK: - Heads

    /// One head's width: an equal share of the row, at most the U1 card's cap.
    private var headWidth: CGFloat {
        let count = CGFloat(max(service.heads.count, 1))
        let share = (viewportWidth - 32 - PrinterRowLayout.spacing * (count - 1)) / count
        return max(0, min(PrinterRowLayout.maxToolheadWidth, share))
    }

    @ViewBuilder
    private var headRow: some View {
        if service.heads.isEmpty {
            if service.device != nil {
                Text("Prusa Connect reports no heads for this printer.", comment: "Prusa printer tab: the printer's tool list is empty.")
                    .foregroundStyle(.secondary)
            }
        } else {
            let detail = ToolheadDisplay.Detail.forWidth(headWidth)
            HStack(alignment: .top, spacing: PrinterRowLayout.spacing) {
                ForEach(service.heads) { head in
                    let shown = shownTarget(head)
                    let id = shown.flatMap { service.assignedSpoolID($0.toolID) }
                    let spool = id.flatMap { id in store.spools.first { $0.id == id } }
                    let display = ToolheadDisplay.make(
                        prusa: head, assigned: spool, assignedID: id,
                        printerMaterial: shown.flatMap { PrusaHeads.material(at: $0.toolID, in: service.heads) } ?? head.material,
                        printing: service.isPrinting, isMultiHead: service.heads.count > 1, attention: [])
                    VStack(spacing: 6) {
                        Button { openHead = head } label: {
                            U1ToolheadView(display: display, detail: detail)
                                .frame(maxWidth: headWidth)
                        }
                        .buttonStyle(.plain)
                        if detail == .full {
                            ForEach(display.notes, id: \.self) { line in
                                Text(line).font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
                            }
                        }
                        ForEach(head.slots) { slot in slotRow(slot) }
                    }
                }
            }
            .frame(maxWidth: .infinity)
        }
    }

    /// A head with an MMU shows the active slot's spool; without one, its own.
    private func shownTarget(_ head: PrusaHead) -> PrusaTarget? {
        let mine = service.targets.filter { $0.head == head.index }
        if head.slots.isEmpty { return mine.first }
        let active = head.slots.first { $0.isActive }?.toolID
        return mine.first { $0.toolID == active }
    }

    /// One MMU slot under its head: swatch and the spool (or the printer's material).
    private func slotRow(_ slot: PrusaSlot) -> some View {
        let spool = service.assignedSpoolID(slot.toolID).flatMap { id in store.spools.first { $0.id == id } }
        return HStack(spacing: 6) {
            FilamentSwatch(colors: spool?.filament.colors ?? FilamentColors(hexes: []), size: 18)
            Text(verbatim: "\(slot.index + 1)").font(.caption.weight(.semibold))
            Text(spool?.filament.material ?? slot.material ?? "–").font(.caption).foregroundStyle(.secondary).lineLimit(1)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: [slot.name, spool?.listTitle ?? slot.material].compactMap { $0 }.joined(separator: ", ")))
    }

    // MARK: - Bar

    private var normalBar: some View {
        HStack(spacing: FloatingBottomBarMetrics.largeButtonSpacing) {
            BottomBarButton(title: String(localized: "Refresh", comment: "Printer tab bottom bar icon button: reload the toolhead state."), systemImage: "arrow.clockwise", large: true) {
                Task { await refresh() }
            }
            .disabled(service.isBusy)
            BottomBarButton(title: String(localized: "Load", comment: "Bambu printer bottom bar icon button: pick a slot to load."), systemImage: "arrow.down.to.line", large: true) {
                confirmsLoad = true
            }
            .disabled(!canFeed)
            BottomBarButton(title: String(localized: "Unload", comment: "Bambu printer bottom bar icon button: unload the loaded filament."), systemImage: "arrow.up.to.line", large: true) {
                confirmsUnload = true
            }
            .disabled(!canFeed)
            if readers.deviceReadsNFC {
                BottomBarButton(title: String(localized: "Scan Tag", comment: "Printer tab bottom bar icon button: read an NFC tag at an RFID reader."), systemImage: "wave.3.right", prominent: true, large: true) {
                    if case .unavailable(let reason) = service.availability {
                        assignProblem = reason
                    } else if service.isPrinting {
                        assignProblem = PrusaAssignAvailability.printingReason
                    } else {
                        nfcManager.startScanning(rejectingLocationTags: true)
                    }
                }
                .disabled(service.isBusy || service.targets.isEmpty)
            }
        }
    }

    private var loadMaterial: String? {
        guard let head = activeHead else { return nil }
        let target = shownTarget(head)
        let spool = target.flatMap { service.assignedSpoolID($0.toolID) }.flatMap { id in store.spools.first { $0.id == id } }
        return PrusaLoadText.material(assigned: spool, printer: head.material)
    }

    private var loadTitle: Text {
        let name = activeHead?.name ?? ""
        if let material = loadMaterial {
            return Text("Load \(material) into \(name)?", comment: "Confirmation title before Load on a Prusa printer. First placeholder is the material sent, such as PLA; second the head, such as Head 1.")
        }
        return Text("Load into \(name)?", comment: "Confirmation title before Load on a Prusa printer when no material is known. The placeholder is the head, such as Head 1.")
    }

    private func feed(_ action: @escaping () async -> PrusaCommandOutcome) {
        Task { feedOutcome = await action() }
    }

    private func refresh() async {
        if let problem = await service.refresh() { refreshProblem = problem }
        await store.fetchSpools()
        await service.ensureAssignReady(spools: store.spools)
    }

    /// Resolves a scan as the U1 tab does: the tag's link, then the spool id it names.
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
        if service.targets.count == 1, let only = service.targets.first {
            pending = PendingPrusaAssign(spool: spool, target: only)
        } else {
            scannedSpool = spool
        }
    }

    /// The info card; its clock ticks every 30 s so the time left stays current.
    private var infoCard: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            PrinterInfoCard(display: PrinterInfoCardDisplay.make(
                prusa: service.device, connection: service.connection,
                model: service.printer.prusaConnect?.modelName.map { "Prusa \($0)" } ?? "Prusa",
                address: service.printer.address, now: context.date
            ))
        }
    }
}
