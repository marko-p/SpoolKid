//
//  PrinterTabView.swift
//  SpoolKid
//
//  Purpose: The Printer tab: what is in each toolhead, live, and the way to put
//  a Library spool into one. The scan has its own `NFCManager`, so Tags' scan
//  routing never sees it.
//

//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

import SwiftUI

/// A tapped ACE bay: the unit's object and the bay's lane, so the sheet reads live state.
struct AceBaySelection: Identifiable, Equatable {
    let unit: String
    let lane: Int
    var id: String { "\(unit)#\(lane)" }
}

/// A tapped ACE dryer: the unit's object, so the sheet reads live state.
struct AceDryerSelection: Identifiable, Equatable {
    let unit: String
    var id: String { unit }
}

/// A spool on its way to a toolhead.
struct PendingAssignment: Identifiable {
    let id = UUID()
    let spool: Spool
    let tag: ToolheadAssignmentWarning.SpoolTag
    var toolhead: Int?
}

struct PrinterTabView: View {
    @EnvironmentObject private var printer: PrinterService
    @EnvironmentObject private var store: SpoolDataStore
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @EnvironmentObject private var registry: PrinterRegistry
    /// Scan Tag reads with the device's own NFC; the toolheads read through their sheets.
    @Environment(\.readerAvailability) private var readers
    @StateObject private var scanner = NFCManager()
    @State private var openToolhead: ToolheadState?
    @State private var showSettings = false
    @State private var tagStoreMatch: PrinterTagStoreMatch.Outcome?
    @State private var showsAdd = false
    @State private var scanned: PendingAssignment?
    @State private var toConfirm: PendingAssignment?
    @State private var assigningScanned = false
    @State private var confirmingAssignAll = false
    @State private var assigningAll = false
    @State private var scanProblem: String?
    @State private var refreshProblem: String?
    @State private var toolheadWidth: CGFloat = 0
    @State private var viewportSize: CGSize = .zero
    /// The info card's measured height in the side layout, so the toolhead row fits under it.
    @State private var infoCardHeight: CGFloat = AceWideLayout.infoCardMinHeight
    /// Set by the group's taps.
    @State private var aceDryer: AceDryerSelection?
    @State private var aceBay: AceBaySelection?
    @State private var aceProblem: String?
    /// Toolheads being ticked for a batch Load or Unload; nil outside that mode.
    @State private var batchSelection: FeedBatchSelection?
    @State private var confirmingBatch = false
    @State private var batchProblem: String?
    @State private var layout = PrinterLayoutStore()
    @State private var showCustomize = false

    private var isOnline: Bool { printer.connection == .online }

    /// Issue #24: what the U1 reads against SpoolKid's tag stores. Nil while
    /// offline; a change of its `Trigger` re-runs the match, which acts once
    /// per printer and store.
    private var tagStoreMatchInputs: PrinterTagStoreMatch.Inputs? {
        guard isOnline, let id = registry.selected?.id else { return nil }
        return PrinterTagStoreMatch.inputs(printerID: id, printer: printer, store: store, defaults: .standard)
    }

    /// Picking toolheads for a batch, running one, or showing how it ended.
    private var inBatchMode: Bool { batchSelection != nil || printer.batch != nil }

    /// Taps on the ACE group do nothing: fixture units are not on the printer,
    /// and a batch owns the tab while it picks or runs.
    private var acePassive: Bool { usesFixture || inBatchMode }

    /// The toolheads whose own sheet would offer this action now.
    private func batchEligible(_ kind: FeedBatchKind) -> Set<Int> {
        Set(printer.toolheads.filter { toolhead in
            FeedBatch.isEligible(
                kind, channel: printer.feed[toolhead.index], sensorLoaded: toolhead.isLoaded,
                bay: printer.ace.bay(feeding: toolhead.index), activity: printer.activity,
                running: printer.runningFeed.contains(toolhead.index) || printer.ejecting.contains { $0.toolhead == toolhead.index }
            )
        }.map(\.index))
    }

    /// Why this toolhead shows a dash while toolheads are picked; nil otherwise.
    private func batchExclusion(_ toolhead: ToolheadState) -> String? {
        guard let kind = batchSelection?.kind, printer.batch == nil else { return nil }
        return FeedBatch.exclusionReason(
            kind, channel: printer.feed[toolhead.index], sensorLoaded: toolhead.isLoaded,
            bay: printer.ace.bay(feeding: toolhead.index), activity: printer.activity,
            running: printer.runningFeed.contains(toolhead.index) || printer.ejecting.contains { $0.toolhead == toolhead.index }
        )
    }

    private var selectionEligible: Set<Int> {
        batchSelection.map { batchEligible($0.kind) } ?? []
    }

    var body: some View {
        NavigationStack {
            Group {
                if registry.selected == nil {
                    PrinterSettingsView(mode: .add)
                } else if printer.connection == .needsSignIn {
                    PrinterSignInView()
                } else {
                    toolheadGrid
                }
            }
            .navigationTitle("Printer")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if registry.selected != nil {
                    ToolbarItem(placement: .principal) {
                        PrinterPickerMenu(
                            registry: registry,
                            title: registry.selected?.name ?? "",
                            rows: PrinterMenuRows.rows(printers: registry.printers, selected: registry.selected?.id, busy: registry.service.isBusy),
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
            }
            .sheet(isPresented: $showCustomize, onDismiss: { layout = PrinterLayoutStore() }) {
                CardCustomizeView(
                    store: layout,
                    footer: Text("Toolheads are always shown.", comment: "Footer of the Printer tab's Customize list: the toolhead row cannot be hidden."),
                    onDone: { showCustomize = false }
                )
            }
            .navigationDestination(isPresented: $showSettings) {
                if let id = registry.selected?.id { PrinterSettingsView(mode: .edit(id)) }
            }
            .navigationDestination(isPresented: $showsAdd) { PrinterSettingsView(mode: .add) }
        }
        // The app can open on this tab, and then Tags, which otherwise loads
        // the spools, has not appeared.
        .onAppear { Task { await store.fetchSpools() } }
        // The one connect site: a new service (a switch, a removal, an added or re-addressed printer) connects here.
        .task(id: ObjectIdentifier(printer)) { if !isOnline { await printer.connect() } }
        .onChange(of: ObjectIdentifier(printer)) { _, _ in
            batchSelection = nil
            confirmingBatch = false
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active, !isOnline { Task { await printer.connect() } }
        }
        .onChange(of: scanner.isScanning) { _, isScanning in
            if !isScanning { finishScan() }
        }
        .onChange(of: selectionEligible) { _, eligible in batchSelection?.keep(only: eligible) }
        // The run takes over from the ticks once it has started.
        .onChange(of: printer.batch == nil) { _, isNil in if !isNil { batchSelection = nil } }
        .onDisappear { batchSelection = nil }
        // Keyed on the trigger, not the inputs: `run` flips a switch and
        // records the match, which would re-key the task and cancel it.
        .task(id: tagStoreMatchInputs.map(PrinterTagStoreMatch.Trigger.init)) {
            guard let inputs = tagStoreMatchInputs,
                  let outcome = await PrinterTagStoreMatch.run(inputs, store: store, defaults: .standard) else { return }
            tagStoreMatch = outcome
        }
        .alert(
            tagStoreMatch.map { PrinterTagStoreMatch.alertTitle($0.store) } ?? "",
            isPresented: Binding(get: { tagStoreMatch != nil }, set: { if !$0 { tagStoreMatch = nil } }),
            presenting: tagStoreMatch
        ) { _ in
            Button("OK") { tagStoreMatch = nil }
        } message: { outcome in
            Text(PrinterTagStoreMatch.alertMessage(
                outcome, printerName: registry.selected?.name ?? "", connectionRowLabel: store.capabilities.connectionRowLabel
            ))
        }
        .confirmationDialog(
            batchSelection.map { FeedBatchText.confirmTitle($0.kind, toolheads: $0.sorted) } ?? "",
            isPresented: $confirmingBatch, titleVisibility: .visible, presenting: batchSelection
        ) { selection in
            Button(FeedBatchText.runButton(selection.kind, count: selection.chosen.count)) { startBatch(selection) }
        } message: { selection in
            Text(FeedBatchText.confirmMessage(selection.kind))
        }
        .alert(Text("Can't Start", comment: "Printer tab alert title: a batch Load or Unload was refused before it started."), isPresented: Binding(get: { batchProblem != nil }, set: { if !$0 { batchProblem = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(batchProblem ?? "")
        }
        .sheet(item: $openToolhead) { toolhead in
            ToolheadSheetView(index: toolhead.index)
        }
        .sheet(item: $aceBay) { selection in
            AceBaySheet(selection: selection)
        }
        .sheet(item: $aceDryer) { selection in
            AceDryerSheet(unitID: selection.unit)
        }
        .assignSpoolConfirmation($toConfirm, working: $assigningScanned)
        .assignAllConfirmation(isPresented: $confirmingAssignAll, working: $assigningAll)
        .confirmationDialog(
            "Which toolhead?",
            isPresented: Binding(get: { scanned != nil }, set: { if !$0 { scanned = nil } }),
            presenting: scanned
        ) { pending in
            ForEach(printer.toolheads) { toolhead in
                Button(toolhead.name) {
                    var chosen = pending
                    chosen.toolhead = toolhead.index
                    // After this dialog has gone: a popup raised from a
                    // dialog's own button is silently not shown.
                    Task {
                        try? await Task.sleep(for: .milliseconds(350))
                        toConfirm = chosen
                    }
                }
            }
        } message: { pending in
            Text(pending.spool.listTitle)
        }
        .alert("Can't Read Tags", isPresented: Binding(get: { refreshProblem != nil }, set: { if !$0 { refreshProblem = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(refreshProblem ?? "")
        }
        .alert(Text("Dryer", comment: "Printer tab alert title: an ACE 2 Pro dryer change failed or the unit has not shown it."), isPresented: Binding(get: { aceProblem != nil }, set: { if !$0 { aceProblem = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(aceProblem ?? "")
        }
        .alert("Can't Use This Tag", isPresented: Binding(get: { scanProblem != nil }, set: { if !$0 { scanProblem = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(scanProblem ?? "")
        }
    }

    /// The printer's ACE units; in a debug build a launch argument swaps in fixture units.
    private var displayedUnits: [AceUnit] {
        #if DEBUG
        if AceFixture.requestsMultiAce { return AceFixture.multiAceUnits() }
        if AceFixture.requestedCount > 0 { return AceFixture.units(AceFixture.requestedCount) }
        #endif
        return printer.ace.units
    }

    /// The units the tab shows: none while the user hid the ACE cards, which
    /// also keeps wide screens on the portrait layout.
    private var shownUnits: [AceUnit] {
        layout.isVisible(.ace) ? displayedUnits : []
    }

    /// A printer lists its cameras when it connects; a stock U1 has its built-in one.
    private var showsCamera: Bool {
        layout.isVisible(.camera) && !printer.cameras.isEmpty
    }

    /// Fixture units do not exist on the printer, so nothing they offer may reach it.
    private var usesFixture: Bool {
        #if DEBUG
        return AceFixture.isActive
        #else
        return false
        #endif
    }

    private var layoutDecision: AceLayoutDecision {
        AceWideLayout.decide(
            viewport: viewportSize,
            isRegularWidth: horizontalSizeClass == .regular,
            isAccessibilityText: dynamicTypeSize.isAccessibilitySize,
            unitCount: shownUnits.count,
            order: registry.selected?.aceFillOrder ?? .acrossFirst
        )
    }

    private var toolheadGrid: some View {
        ScrollViewReader { proxy in
            ScrollView {
                Group {
                    switch layoutDecision {
                    case .portrait:
                        portraitContent
                    case .side(let metrics):
                        VStack(spacing: 16) {
                            sideContent(metrics)
                            // Below the fitted layout, so the toolheads keep their room.
                            if showsCamera { PrinterCameraCard().frame(maxWidth: metrics.centreWidth) }
                        }
                    }
                }
                .frame(maxWidth: .infinity)
                .padding()
            }
            // Under an open ACE group the marks would start below the bar.
            .onChange(of: inBatchMode) { _, entered in
                if entered { withAnimation { proxy.scrollTo(Self.toolheadRowID, anchor: .bottom) } }
            }
        }
        .onGeometryChange(for: CGSize.self) { CGSize(width: $0.size.width, height: $0.size.height) } action: { viewportSize = $0 }
        // The cards are secondary-grouped, so the page behind them must be grouped too.
        .background(Color(.systemGroupedBackground).ignoresSafeArea())
        .refreshable { await refresh() }
        .floatingBottomBar(alignedToTabBar: false) {
            if inBatchMode {
                batchBar
            } else {
                normalBar
            }
        }
    }

    private var normalBar: some View {
            HStack(spacing: FloatingBottomBarMetrics.largeButtonSpacing) {
                BottomBarButton(title: String(localized: "Refresh", comment: "Printer tab bottom bar icon button: reload the toolhead state."), systemImage: "arrow.clockwise", large: true) {
                    Task { await refresh() }
                }
                // Only on a printer with feed channels (the U1), where the
                // toolhead sheets offer Load and Unload too.
                if !printer.feed.isEmpty {
                    batchButton(.load)
                    batchButton(.unload)
                }
                if readers.deviceReadsNFC {
                    BottomBarButton(title: String(localized: "Scan Tag", comment: "Printer tab bottom bar icon button: read an NFC tag at an RFID reader."), systemImage: "wave.3.right", prominent: true, large: true) {
                        scanner.startScanning(rejectingLocationTags: true)
                    }
                    .disabled(!isOnline || printer.activity.blocksWrites || assigningScanned || assigningAll)
                }
            }
    }

    private func batchButton(_ kind: FeedBatchKind) -> some View {
        BottomBarButton(
            title: FeedBatchText.runButton(kind, count: 0),
            systemImage: kind == .load ? "arrow.down.to.line" : "arrow.up.to.line",
            large: true
        ) {
            batchSelection = FeedBatchSelection(kind: kind)
        }
        .disabled(!isOnline || printer.activity.blocksWrites || batchEligible(kind).isEmpty)
    }

    /// While a batch is picked, runs or has ended: one line saying where it
    /// stands, then Cancel and the run button, Cancel alone, or Done.
    private var batchBar: some View {
        VStack(spacing: 10) {
            Text(verbatim: batchStatusLine)
                .font(.subheadline)
                .multilineTextAlignment(.center)
                // A raw printer error ran to five lines and squeezed the cards (live pass 2026-12-03).
                .lineLimit(3).truncationMode(.middle)
                .padding(.horizontal, 14).padding(.vertical, 8)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
            HStack(spacing: FloatingBottomBarMetrics.largeButtonSpacing) {
                if let run = printer.batch {
                    if run.outcome == nil {
                        BottomBarButton(title: String(localized: "Cancel", comment: "Printer tab, batch Load or Unload: stop after the toolhead under way."), systemImage: "xmark", large: true) {
                            printer.cancelBatch()
                        }
                        .disabled(run.stopping)
                    } else {
                        BottomBarButton(title: String(localized: "Done", comment: "Printer tab, batch Load or Unload: close the finished batch and return to the toolheads."), systemImage: "checkmark", prominent: true, large: true) {
                            printer.dismissBatch()
                        }
                    }
                } else if let selection = batchSelection {
                    BottomBarButton(title: String(localized: "Cancel", comment: "Printer tab, batch Load or Unload: leave the toolhead picking without starting."), systemImage: "xmark", large: true) {
                        batchSelection = nil
                    }
                    BottomBarButton(
                        title: FeedBatchText.runButton(selection.kind, count: selection.chosen.count),
                        systemImage: selection.kind == .load ? "arrow.down.to.line" : "arrow.up.to.line",
                        prominent: true, large: true
                    ) {
                        confirmingBatch = true
                    }
                    .disabled(selection.chosen.isEmpty || !isOnline || printer.activity.blocksWrites)
                }
            }
        }
    }

    private var batchStatusLine: String {
        if let run = printer.batch {
            let status = FeedBatchText.status(run: run, liveAction: run.current.flatMap { printer.feed[$0]?.action })
            if case .failed(_?, _)? = run.outcome {
                let advice = String(localized: "If the printer shows an error, dismiss it on its screen first.", comment: "Feed controls alert: advice after a Load or Unload failed.")
                return status + "\n" + advice
            }
            return status
        }
        return batchSelection.map { FeedBatchText.prompt($0.kind) } ?? ""
    }

    private func startBatch(_ selection: FeedBatchSelection) {
        Task {
            // A refusal before START leaves no batch to show it; one that ran shows it in the bar.
            if case .failed(_, let reason) = await printer.runBatch(selection.kind, toolheads: selection.sorted), printer.batch == nil {
                batchProblem = reason
            }
        }
    }

    private func toggleBatch(_ toolhead: Int) {
        batchSelection?.toggle(toolhead, eligible: selectionEligible)
    }

    /// The info card; its clock ticks every 30 s so the ETA stays current.
    private func infoCard(compact: Bool = false) -> some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            LiveStatusReader(printer: printer) { live in
                PrinterInfoCard(display: PrinterInfoCardDisplay.make(
                    connection: printer.connection, activity: printer.activity, live: live,
                    capabilities: printer.capabilities, profile: printer.profile, address: printer.address,
                    file: printer.printFile, now: context.date
                ), compact: compact)
            }
        }
    }

    private var aceCards: some View {
        AceUnitCards(
            units: shownUnits,
            isOnline: isOnline,
            spool: { aceSpool($0) },
            position: { usesFixture ? nil : printer.position(of: $0) },
            busyUnits: printer.dryerBusy,
            openDryer: { if !acePassive { aceDryer = AceDryerSelection(unit: $0.id) } },
            openBay: { unit, bay in if !acePassive { aceBay = AceBaySelection(unit: unit.id, lane: bay.lane) } },
            stopDrying: { unit in
                guard !acePassive else { return }
                Task {
                    aceProblem = await printer.stopDrying(unit).message
                }
            }
        )
    }

    /// Shown in both layouts when the printer's multiACE reports a version this app does not read.
    @ViewBuilder private var unsupportedNote: some View {
        if layout.isVisible(.ace), let note = AceText.unsupportedNote(for: printer.ace.multiAce?.unsupportedVersion) {
            Text(note)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal)
        }
    }

    private var portraitContent: some View {
        VStack(spacing: 16) {
            if layout.isVisible(.status) { infoCard() }
            if showsCamera { PrinterCameraCard() }
            if !shownUnits.isEmpty { aceCards }
            unsupportedNote
            assignAllStrip
            toolheadRow(maxWidth: toolheadMaxWidth)
                .opacity(isOnline ? 1 : 0.5)
        }
    }

    /// ACE units beside the info card and toolhead row, joined to the toolheads by lines.
    private func sideContent(_ metrics: AceSideMetrics) -> some View {
        let units = shownUnits
        let slots = AceWideLayout.slots(
            unitCount: units.count,
            firstSide: registry.selected?.aceFirstSide ?? .left,
            order: registry.selected?.aceFillOrder ?? .acrossFirst
        )
        let statusHeight = layout.isVisible(.status) ? infoCardHeight : 0
        let rowRoom = viewportSize.height - 2 * AceWideLayout.padding - statusHeight - batchModeHeight
            - AceWideLayout.bandHeight
        let width = max(
            PrinterRowLayout.fullDetailWidth,
            PrinterRowLayout.toolheadWidth(rowWidth: metrics.centreWidth, availableHeight: rowRoom)
        )
        let lines = AceLines.lines(for: AceStatus(units: units)) { unit, bay in
            aceSpool(bay)?.filament.colors.primaryHex ?? bay.tagColorHex
        }
        return AceSideLayout(
            units: units, slots: slots, metrics: metrics, lines: lines, isOnline: isOnline,
            strip: { unit, side in
                AceUnitStrip(
                    unit: unit,
                    title: units.count == 1 ? "ACE 2 Pro" : AceText.title(unit, unitCount: units.count),
                    isOnline: isOnline,
                    side: side,
                    spool: { aceSpool($0) },
                    position: { usesFixture ? nil : printer.position(of: $0) },
                    isStopping: printer.dryerBusy.contains(unit.object),
                    openDryer: { if !acePassive { aceDryer = AceDryerSelection(unit: unit.object) } },
                    openBay: { bay in if !acePassive { aceBay = AceBaySelection(unit: unit.object, lane: bay.lane) } },
                    stopDrying: { if !acePassive { Task { aceProblem = await printer.stopDrying(unit).message } } }
                )
            },
            centre: {
                if layout.isVisible(.status) {
                    infoCard(compact: true)
                        .frame(width: metrics.centreWidth)
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { infoCardHeight = $0 }
                        .aceFrame(.centre)
                } else {
                    // The line router needs the centre column's frame.
                    Color.clear.frame(width: metrics.centreWidth, height: 0).aceFrame(.centre)
                }
            },
            row: {
                VStack(spacing: 8) {
                    unsupportedNote
                    assignAllStrip
                    toolheadRow(maxWidth: width)
                        .opacity(isOnline ? 1 : 0.5)
                }
            }
        )
    }

    /// Shown while ACE bays found spools their toolheads don't hold; gone in the batch mode.
    @ViewBuilder
    private var assignAllStrip: some View {
        let items = AssignAll.items(printer: printer, store: store)
        if !items.isEmpty, !inBatchMode {
            AssignAllStrip(items: items, spoolman: AssignAll.sendsSpoolmanID(printer: printer, store: store)) {
                confirmingAssignAll = true
            }
            .disabled(!isOnline || printer.activity.blocksWrites || assigningAll || assigningScanned)
        }
    }

    private func aceSpool(_ bay: AceBay) -> Spool? {
        bay.tagUID.flatMap { SpoolMappingService.spool(in: store.spools, claiming: $0) }
    }

    /// The batch mode adds a mark under each toolhead and a status line over
    /// the bar; the row makes room so the marks stay above the bar.
    private var batchModeHeight: CGFloat { inBatchMode ? 110 + Self.batchCaptionClearance : 0 }

    private static let batchCaptionClearance: CGFloat = 24

    /// The width of one toolhead in the portrait layout: the row fills the
    /// page's width, at most 160 pt each. The page scrolls, so height never limits it.
    private var toolheadMaxWidth: CGFloat {
        PrinterRowLayout.toolheadWidth(rowWidth: viewportSize.width - 32, availableHeight: .infinity)
    }

    private func toolheadRow(maxWidth: CGFloat) -> some View {
        let detail = ToolheadDisplay.Detail.forWidth(toolheadWidth)
        return HStack(alignment: .top, spacing: 8) {
            ForEach(printer.toolheads) { toolhead in
                let spool = ToolheadSpoolMatch.spool(for: toolhead, printer: printer, store: store)
                let bay = printer.ace.bay(feeding: toolhead.index)
                let offered = AceSpoolOffer.spool(for: toolhead, printer: printer, store: store)
                let attention = attentionLines(for: toolhead, spool: spool, offered: offered, bay: bay)
                let notes = printer.notes[toolhead.index].map { [$0.message] } ?? []
                VStack(spacing: 6) {
                    // In the batch mode a tap ticks the toolhead (or does
                    // nothing while a batch runs); it never opens the sheet.
                    Button {
                        if batchSelection != nil {
                            toggleBatch(toolhead.index)
                        } else if !inBatchMode {
                            openToolhead = toolhead
                        }
                    } label: {
                        LiveStatusReader(printer: printer) { live in
                            U1ToolheadView(display: ToolheadDisplay.make(
                                toolhead: toolhead,
                                extruder: live.extruders[toolhead.index],
                                activeToolhead: live.activeToolhead,
                                activity: printer.activity,
                                weightLeftText: spool?.remainingWeightText,
                                attention: attention,
                                notes: notes,
                                source: AceSpoolOffer.source(for: toolhead, bay: bay, ace: printer.ace),
                                spoolFound: offered != nil
                            ), detail: detail)
                        }
                        .frame(maxWidth: maxWidth)
                    }
                    .buttonStyle(.plain)
                    .anchorPreference(key: ToolheadInletKey.self, value: .top) { [toolhead.index: $0] }
                    .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { toolheadWidth = $0 }
                    if let marker = FeedBatchMarkerState.state(
                        toolhead: toolhead.index, selection: batchSelection, run: printer.batch,
                        eligible: selectionEligible, liveAction: printer.feed[toolhead.index]?.action
                    ) {
                        FeedBatchMarker(
                            state: marker, reason: batchExclusion(toolhead), toggle: printer.batch == nil ? { toggleBatch(toolhead.index) } : nil
                        )
                    }
                    if detail == .full {
                        ForEach(attention, id: \.self) { line in
                            Text(line)
                                .font(.caption).foregroundStyle(.orange)
                                .multilineTextAlignment(.center)
                        }
                        ForEach(notes, id: \.self) { line in
                            Text(line)
                                .font(.caption).foregroundStyle(.secondary)
                                .multilineTextAlignment(.center)
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity)
        // Lifts the marks' captions clear of the bar's soft edge (live pass 2026-12-03).
        .padding(.bottom, inBatchMode ? Self.batchCaptionClearance : 0)
        .id(Self.toolheadRowID)
    }

    private static let toolheadRowID = "toolheadRow"

    /// What needs the user (the warning sign): a spool the ACE bay offers,
    /// then an unlinked tag, then a mismatch with the Library spool. The
    /// printer's notes (`ToolheadNote`) are information and go apart.
    private func attentionLines(for toolhead: ToolheadState, spool: Spool?, offered: Spool?, bay: AceBay?) -> [String] {
        var lines: [String] = []
        if let offered, let bay {
            lines.append(String(localized: "\(offered.listTitle) in ACE bay \(bay.lane)", comment: "Printer tab, note under a toolhead card: the ACE bay feeding it read a tag of this Library spool. First placeholder is the spool's name, second the bay number 1 to 4."))
        }
        if case .unlinked = ToolheadTagImport.offer(for: toolhead, printer: printer, store: store) {
            lines.append(String(localized: "Tag not in Library", comment: "Printer tab, note on a toolhead: the NFC tag read there matches no spool in the Library."))
        }
        if let mismatch = ToolheadMismatch.of(toolhead, spool: spool)?.message { lines.append(mismatch) }
        return lines
    }

    private func refresh() async {
        if let problem = await printer.refresh() { refreshProblem = problem }
        await store.fetchSpools()
    }

    private func finishScan() {
        guard let result = scanner.scanResult else { return }
        scanner.scanResult = nil
        let spool = result.cardUID.flatMap { SpoolMappingService.spool(in: store.spools, claiming: $0) }
            ?? result.tagData?.spoolmanId.flatMap { id in store.spools.first { $0.id == id } }
        guard let spool else {
            scanProblem = String(localized: "No Library spool is linked to this tag.", comment: "Printer tab alert after scanning a tag: no spool in the Library has this tag.")
            return
        }
        scanned = PendingAssignment(
            spool: spool,
            tag: ToolheadScanTag.classify(result: result, spool: spool)
        )
    }
}

/// Reads `printer.live` in a body of its own, so a push redraws only this
/// content, four times a second, and never the page around it.
struct LiveStatusReader<Content: View>: View {
    let printer: PrinterService
    @ViewBuilder let content: (PrinterLiveStatus) -> Content

    var body: some View { content(printer.live) }
}

/// What a scan says about the spool's tag, for the warning.
enum ToolheadScanTag {
    static func classify(result: ScanResult, spool: Spool) -> ToolheadAssignmentWarning.SpoolTag {
        guard let format = result.format.flatMap({ tagFormat($0) }), let data = result.tagData else { return .unknownFormat }
        let library = FilamentTagData.from(spool: spool)
        let same = data.material.caseInsensitiveCompare(library.material) == .orderedSame
            && data.colorHex.caseInsensitiveCompare(library.colorHex) == .orderedSame
        return .scanned(format: format, differsAs: same ? nil : "\(data.material) \(data.colorHex)")
    }

    private static func tagFormat(_ detected: ScanResult.DetectedFormat) -> TagFormat? {
        switch detected {
        case .openSpool: .openSpool
        case .openPrintTag: .openPrintTag
        case .openTag3D: .openTag3D
        case .anycubicACE: .anycubicACE
        case .elegoo: .elegoo
        case .tigerTag: .tigerTag
        case .webUrl, .backendLabel, .ocr: nil
        }
    }
}

@MainActor
enum ToolheadSpoolMatch {
    /// The spool id first, where it names a spool of this Library, then the
    /// spool multiACE bound to the feeding bay, then the tag.
    static func spool(for toolhead: ToolheadState, printer: PrinterService, store: SpoolDataStore) -> Spool? {
        let shared = PrinterService.sharesSpoolman(printerServer: printer.spoolmanServer, connectionTarget: store.connectionTarget)
        if shared, let id = toolhead.spoolID, let spool = store.spools.first(where: { $0.id == id }) { return spool }
        if let id = printer.ace.boundSpoolID(for: toolhead),
           PrinterService.sharesSpoolman(printerServer: printer.ace.multiAce?.spoolmanURL, connectionTarget: store.connectionTarget),
           let spool = store.spools.first(where: { $0.id == id }) { return spool }
        return toolhead.tagUID.flatMap { SpoolMappingService.spool(in: store.spools, claiming: $0) }
    }
}
