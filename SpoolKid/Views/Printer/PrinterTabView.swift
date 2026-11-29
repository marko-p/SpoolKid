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
    /// Scan Tag reads with the device's own NFC; the toolheads read through their sheets.
    @Environment(\.readerAvailability) private var readers
    @StateObject private var scanner = NFCManager()
    @State private var openToolhead: ToolheadState?
    @State private var showSettings = false
    @State private var scanned: PendingAssignment?
    @State private var toConfirm: PendingAssignment?
    @State private var scanProblem: String?
    @State private var refreshProblem: String?
    @State private var toolheadWidth: CGFloat = 0
    @State private var viewportSize: CGSize = .zero

    private var isOnline: Bool { printer.connection == .online }

    var body: some View {
        NavigationStack {
            Group {
                if printer.connection == .notConfigured {
                    PrinterSettingsView()
                } else if printer.connection == .needsSignIn {
                    PrinterSignInView()
                } else {
                    toolheadGrid
                        // The drawn printer names the page; a title only
                        // pushed the cards off screen (owner, 2026-11-09).
                        .toolbar(.hidden, for: .navigationBar)
                }
            }
            .navigationTitle("Printer")
            .navigationDestination(isPresented: $showSettings) { PrinterSettingsView() }
        }
        // The app can open on this tab, and then Tags, which otherwise loads
        // the spools, has not appeared.
        .onAppear { Task { await store.fetchSpools() } }
        .task { if !isOnline { await printer.connect() } }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active, !isOnline { Task { await printer.connect() } }
        }
        .onChange(of: scanner.isScanning) { _, isScanning in
            if !isScanning { finishScan() }
        }
        .sheet(item: $openToolhead) { toolhead in
            ToolheadSheetView(index: toolhead.index)
        }
        .sheet(item: $toConfirm) { pending in
            AssignSpoolView(pending: pending)
        }
        .confirmationDialog(
            "Which toolhead?",
            isPresented: Binding(get: { scanned != nil }, set: { if !$0 { scanned = nil } }),
            presenting: scanned
        ) { pending in
            ForEach(printer.toolheads) { toolhead in
                Button(toolhead.name) {
                    var chosen = pending
                    chosen.toolhead = toolhead.index
                    toConfirm = chosen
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
        .alert("Can't Use This Tag", isPresented: Binding(get: { scanProblem != nil }, set: { if !$0 { scanProblem = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(scanProblem ?? "")
        }
    }

    private var toolheadGrid: some View {
        ScrollView {
            VStack(spacing: 16) {
                VStack(spacing: 16) {
                    header
                        .frame(maxWidth: headerWidth)
                    if let job = printer.live.job {
                        Text(job.summary())
                            .font(.subheadline).foregroundStyle(.secondary)
                            .lineLimit(1).truncationMode(.middle)
                            .frame(maxWidth: .infinity)
                    }
                }
                toolheadRow
                    .opacity(isOnline ? 1 : 0.5)
            }
            .frame(maxWidth: .infinity)
            .padding()
        }
        .onGeometryChange(for: CGSize.self) { CGSize(width: $0.size.width, height: $0.size.height) } action: { viewportSize = $0 }
        .refreshable { await refresh() }
        .floatingBottomBar(alignedToTabBar: false) {
            HStack(spacing: 24) {
                BottomBarButton(title: String(localized: "Refresh", comment: "Printer tab bottom bar icon button: reload the toolhead state."), systemImage: "arrow.clockwise", large: true) {
                    Task { await refresh() }
                }
                if readers.deviceReadsNFC {
                    BottomBarButton(title: String(localized: "Scan Tag", comment: "Printer tab bottom bar icon button: read an NFC tag at an RFID reader."), systemImage: "wave.3.right", prominent: true, large: true) {
                        scanner.startScanning(rejectingLocationTags: true)
                    }
                    .disabled(!isOnline || printer.activity.blocksWrites)
                }
            }
        }
    }

    /// What is on the screen besides the header and the row: padding, the gap
    /// under the top block, and the job line with its gap.
    private var fixedHeight: CGFloat { 32 + 16 + (printer.live.job == nil ? 0 : 36) }

    /// The header's width: 420 pt, less (down to 300) on a wide screen where
    /// that lets the toolheads show full detail.
    private var headerWidth: CGFloat {
        guard viewportSize.height > 0 else { return PrinterRowLayout.headerMaxWidth }
        return PrinterRowLayout.headerWidth(availableWidth: viewportSize.width - 32, availableHeight: viewportSize.height, fixedHeight: fixedHeight)
    }

    /// The width of one toolhead: the row fills what is left under the header
    /// and job line, down to the floating bar. Until measured, the full cap.
    private var toolheadMaxWidth: CGFloat {
        guard viewportSize.height > 0 else { return PrinterRowLayout.maxToolheadWidth }
        let availableHeight = viewportSize.height - fixedHeight - PrinterRowLayout.headerHeight(width: headerWidth)
        return PrinterRowLayout.toolheadWidth(rowWidth: viewportSize.width - 32, availableHeight: availableHeight)
    }

    private var toolheadRow: some View {
        let detail = ToolheadDisplay.Detail.forWidth(toolheadWidth)
        return HStack(alignment: .top, spacing: 8) {
            ForEach(printer.toolheads) { toolhead in
                let spool = ToolheadSpoolMatch.spool(for: toolhead, printer: printer, store: store)
                let attention = attentionLines(for: toolhead, spool: spool)
                let display = ToolheadDisplay.make(
                    toolhead: toolhead,
                    extruder: printer.live.extruders[toolhead.index],
                    activeToolhead: printer.live.activeToolhead,
                    activity: printer.activity,
                    weightLeftText: spool?.remainingWeightText,
                    attention: attention
                )
                VStack(spacing: 6) {
                    Button { openToolhead = toolhead } label: {
                        U1ToolheadView(display: display, detail: detail)
                            .frame(maxWidth: toolheadMaxWidth)
                    }
                    .buttonStyle(.plain)
                    .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { toolheadWidth = $0 }
                    if detail == .full {
                        ForEach(attention, id: \.self) { line in
                            Text(line)
                                .font(.caption).foregroundStyle(.orange)
                                .multilineTextAlignment(.center)
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity)
    }

    /// The printer's note, then an unlinked tag, then a mismatch with the Library spool.
    private func attentionLines(for toolhead: ToolheadState, spool: Spool?) -> [String] {
        var lines: [String] = []
        if let note = printer.notes[toolhead.index]?.message { lines.append(note) }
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

    private var header: some View {
        Button { showSettings = true } label: {
            PrinterOutlineHeader(name: printerName, detail: printer.capabilities?.stack.label, status: stateLabel)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var printerName: String {
        let saved = UserDefaults.standard.string(forKey: AppConfig.printerNameKey) ?? ""
        return saved.isEmpty ? printer.profile.name : saved
    }

    private var stateLabel: String {
        switch printer.connection {
        case .online: printer.activity.label
        case .connecting: String(localized: "Connecting…", comment: "Printer status shown on the drawn printer's screen: the app is connecting.")
        case .needsSignIn: String(localized: "Sign In", comment: "Printer status shown on the drawn printer's screen: the printer wants a sign-in.")
        case .offline, .notConfigured: String(localized: "Offline", comment: "Printer status shown on the drawn printer's screen: the printer can't be reached.")
        }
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
    /// The spool id first, where it names a spool of this Library, then the tag.
    static func spool(for toolhead: ToolheadState, printer: PrinterService, store: SpoolDataStore) -> Spool? {
        let shared = PrinterService.sharesSpoolman(printerServer: printer.spoolmanServer, connectionTarget: store.connectionTarget)
        if shared, let id = toolhead.spoolID, let spool = store.spools.first(where: { $0.id == id }) { return spool }
        return toolhead.tagUID.flatMap { SpoolMappingService.spool(in: store.spools, claiming: $0) }
    }
}
