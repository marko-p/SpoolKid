//
//  KlipperPrinterTabView.swift
//  SpoolKid
//
//  Purpose: The Printer tab for a Klipper printer that isn't a U1: the info and
//  camera cards, one card per multi-material unit Happy Hare runs, and the
//  print heads, drawn like the U1's. A head or gate opens its sheet; Scan Tag
//  asks which one, then the Assign popup confirms.
//

//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

import SwiftUI

struct KlipperPrinterTabView: View {
    @EnvironmentObject private var printer: PrinterService
    @EnvironmentObject private var store: SpoolDataStore
    @EnvironmentObject private var registry: PrinterRegistry
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.readerAvailability) private var readers
    @StateObject private var scanner = NFCManager()
    @State private var layout = KlipperPrinterLayoutStore()
    @State private var showCustomize = false
    @State private var showSettings = false
    @State private var showsAdd = false
    @State private var openSlot: OpenSlot?
    @State private var scannedSpool: Spool?
    @State private var pending: PendingKlipperAssign?
    @State private var scanProblem: String?
    @State private var assignProblem: String?
    @State private var viewportWidth: CGFloat = 0

    private struct OpenSlot: Identifiable {
        let id: KlipperSlotID
    }

    private var isOnline: Bool { printer.connection == .online }

    var body: some View {
        dialogs
            .onAppear { Task { await store.fetchSpools() } }
            // As on the U1's tab, the one connect site: a new service connects here.
            .task(id: ObjectIdentifier(printer)) { if !isOnline { await printer.connect() } }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active, !isOnline { Task { await printer.connect() } }
            }
            .onChange(of: scanner.isScanning) { _, isScanning in
                if !isScanning { finishScan() }
            }
    }

    private var dialogs: some View {
        stack
            .confirmationDialog(
                scanQuestion,
                isPresented: Binding(get: { scannedSpool != nil }, set: { if !$0 { scannedSpool = nil } }),
                presenting: scannedSpool
            ) { spool in
                ForEach(printer.klipperTargets) { target in
                    Button(target.name) {
                        // After this dialog has gone: a popup raised from a dialog's own button is silently not shown.
                        Task {
                            try? await Task.sleep(for: .milliseconds(350))
                            pending = PendingKlipperAssign(spool: spool, slot: target.id)
                        }
                    }
                }
            } message: { spool in
                Text(spool.listTitle)
            }
            .klipperAssignConfirmation($pending)
            .alert(Text("Can't Assign", comment: "Alert title on a Prusa printer's Printer tab: Assign is off, with the reason."),
                   isPresented: Binding(get: { assignProblem != nil }, set: { if !$0 { assignProblem = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(assignProblem ?? "")
            }
            .alert("Can't Use This Tag", isPresented: Binding(get: { scanProblem != nil }, set: { if !$0 { scanProblem = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(scanProblem ?? "")
            }
    }

    private var scanQuestion: Text {
        switch printer.klipperTargets.first?.id {
        case .gate: Text("Which gate?", comment: "Klipper printer tab: after a spool tag was scanned, the dialog asking which gate of the multi-material unit to assign the spool to.")
        case .lane: Text("Which lane?", comment: "Klipper printer tab: after a spool tag was scanned, the dialog asking which lane of the multi-material unit to assign the spool to. A lane is one filament slot of a unit run by AFC, such as a Box Turtle.")
        default: Text("Which toolhead?")
        }
    }

    private var stack: some View {
        NavigationStack {
            Group {
                if printer.connection == .needsSignIn {
                    PrinterSignInView()
                } else {
                    page
                }
            }
            .navigationTitle("Printer")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    PrinterPickerMenu(
                        registry: registry,
                        title: registry.selected?.name ?? "",
                        rows: PrinterMenuRows.rows(printers: registry.printers, selected: registry.selected?.id, busy: printer.isBusy),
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
            .sheet(isPresented: $showCustomize, onDismiss: { layout = KlipperPrinterLayoutStore() }) {
                CardCustomizeView(
                    store: layout,
                    footer: Text("The heads are always shown.", comment: "Footer of a Prusa printer's Printer tab Customize list: the head cards can't be hidden."),
                    onDone: { showCustomize = false }
                )
            }
            .sheet(item: $openSlot) { KlipperSlotSheet(slotID: $0.id) }
            .navigationDestination(isPresented: $showSettings) {
                if let id = registry.selected?.id { PrinterSettingsView(mode: .edit(id)) }
            }
            .navigationDestination(isPresented: $showsAdd) { PrinterSettingsView(mode: .add) }
        }
    }

    private var page: some View {
        ScrollView {
            VStack(spacing: 16) {
                if layout.isVisible(.status) { infoCard }
                if layout.isVisible(.camera), !printer.cameras.isEmpty { PrinterCameraCard() }
                if layout.isVisible(.units) {
                    ForEach(printer.klipper.units) { unit in
                        MmuUnitCard(unit: unit, isOnline: isOnline, spool: spool(at:)) { openSlot = OpenSlot(id: $0.id) }
                    }
                }
                heads.opacity(isOnline ? 1 : 0.5)
            }
            .frame(maxWidth: .infinity)
            .padding()
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { viewportWidth = $0 }
        .background(Color(.systemGroupedBackground).ignoresSafeArea())
        .refreshable { await refresh() }
        .floatingBottomBar(alignedToTabBar: false) { bar }
    }

    /// The info card; its clock ticks every 30 s so the time left stays current.
    private var infoCard: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            LiveStatusReader(printer: printer) { live in
                PrinterInfoCard(display: PrinterInfoCardDisplay.make(
                    connection: printer.connection, activity: printer.activity, live: live,
                    capabilities: printer.capabilities, profile: printer.profile, address: printer.address,
                    file: printer.printFile, now: context.date
                ))
            }
        }
    }

    private func spool(at slot: KlipperSlot) -> Spool? {
        printer.librarySpool(at: slot, in: store.spools, connectionTarget: store.connectionTarget)
    }

    // MARK: - Heads

    /// The heads in rows of four, each an equal share of its row, at most the U1 card's cap.
    private var heads: some View {
        let slots = printer.klipperHeads
        let perRow = min(max(slots.count, 1), PrinterRowLayout.count)
        let share = (viewportWidth - 32 - PrinterRowLayout.spacing * CGFloat(perRow - 1)) / CGFloat(perRow)
        let width = max(0, min(PrinterRowLayout.maxToolheadWidth, share))
        let rows = stride(from: 0, to: slots.count, by: perRow).map { Array(slots[$0..<min($0 + perRow, slots.count)]) }
        return VStack(spacing: 16) {
            ForEach(rows, id: \.first?.id) { row in
                HStack(alignment: .top, spacing: PrinterRowLayout.spacing) {
                    ForEach(row) { slot in head(slot, width: width, isMultiHead: slots.count > 1) }
                }
            }
            if needsSpoolVariables {
                Text("This printer has several print heads but one active spool. For a spool per head, add a spool_id variable to its T0, T1, … macros.", comment: "Klipper printer tab, note under the print head: the printer has several extruders but its tool macros hold no spool_id variable, so only one spool can be tracked. spool_id, T0 and T1 are names in the printer's configuration; keep them.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
        }
    }

    private var needsSpoolVariables: Bool {
        isOnline && printer.extruderCount > 1 && printer.klipper.tools.isEmpty && printer.klipper.units.isEmpty
    }

    private func head(_ slot: KlipperSlot, width: CGFloat, isMultiHead: Bool) -> some View {
        let isInUse = !isMultiHead || slot.number == printer.klipper.toolInUse
        let isPrinting = if case .printing = printer.activity { true } else { false }
        let detail = ToolheadDisplay.Detail.forWidth(width)
        return VStack(spacing: 6) {
            Button {
                // With a unit, the head holds the loaded gate's spool, and the gate is where it can be changed.
                openSlot = OpenSlot(id: printer.klipper.loaded(at: slot.id)?.id ?? slot.id)
            } label: {
                LiveStatusReader(printer: printer) { live in
                    // A toolchanger can share one extruder between its tools: it is then the tool in use's.
                    let own = isMultiHead ? slot.number.flatMap { live.extruders[$0] } : nil
                    U1ToolheadView(display: ToolheadDisplay.make(
                        klipper: slot, spool: spool(at: slot),
                        extruder: own ?? (isInUse ? live.extruders[live.activeToolhead ?? 0] : nil),
                        isInUse: isInUse, isMultiHead: isMultiHead, printing: isPrinting
                    ), detail: detail)
                }
                .frame(maxWidth: width)
            }
            .buttonStyle(.plain)
            if detail == .full, let note = KlipperSlotText.missingNote(slot, spool: spool(at: slot)) {
                Text(note).font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
        }
    }

    // MARK: - Bar

    private var bar: some View {
        HStack(spacing: FloatingBottomBarMetrics.largeButtonSpacing) {
            BottomBarButton(title: String(localized: "Refresh", comment: "Printer tab bottom bar icon button: reload the toolhead state."), systemImage: "arrow.clockwise", large: true) {
                Task { await refresh() }
            }
            if readers.deviceReadsNFC {
                BottomBarButton(title: String(localized: "Scan Tag", comment: "Printer tab bottom bar icon button: read an NFC tag at an RFID reader."), systemImage: "wave.3.right", prominent: true, large: true) {
                    if let first = printer.klipperTargets.first,
                       let refusal = printer.assignRefusal(for: first.id, connectionTarget: store.connectionTarget) {
                        assignProblem = refusal.message
                    } else {
                        scanner.startScanning(rejectingLocationTags: true)
                    }
                }
                .disabled(printer.klipperWriting)
            }
        }
    }

    private func refresh() async {
        if isOnline { await printer.rereadKlipper() } else { await printer.connect() }
        await store.fetchSpools()
    }

    /// Resolves a scan as the U1 tab does: the tag's link, then the spool id it names.
    private func finishScan() {
        guard let result = scanner.scanResult else { return }
        scanner.scanResult = nil
        let spool = result.cardUID.flatMap { SpoolMappingService.spool(in: store.spools, claiming: $0) }
            ?? result.tagData?.spoolmanId.flatMap { id in store.spools.first { $0.id == id } }
        guard let spool else {
            scanProblem = String(localized: "No Library spool is linked to this tag.", comment: "Printer tab alert after scanning a tag: no spool in the Library has this tag.")
            return
        }
        let targets = printer.klipperTargets
        if targets.count == 1, let only = targets.first {
            pending = PendingKlipperAssign(spool: spool, slot: only.id)
        } else {
            scannedSpool = spool
        }
    }
}
