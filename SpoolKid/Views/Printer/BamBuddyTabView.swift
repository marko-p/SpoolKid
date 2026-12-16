//
//  BamBuddyTabView.swift
//  SpoolKid
//
//  Purpose: The Printer tab when the printer is a Bambu Lab one behind
//  BamBuddy: each AMS and external slot and what the printer says it holds
//  (issue #1). The slots come from BamBuddy; SpoolKid keeps none of its own.
//  Each slot can mount a spool (the guided session, opened on the slot) and
//  write a slot tag, which mounts whatever spool is scanned before it.
//

//
// Copyright (c) 2026 Greg Stephens. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

import SwiftUI

struct BamBuddyTabView: View {
    @EnvironmentObject private var store: SpoolDataStore
    @ObservedObject private var bamBuddy = BamBuddyService.shared
    @Environment(\.scenePhase) private var scenePhase
    @State private var showSettings = false
    @State private var refreshError: String?
    @Environment(\.readerAvailability) private var readers
    @StateObject private var nfcManager = NFCManager()
    @State private var mountTarget: MountTarget?
    @AppStorage(AppConfig.bamBuddyURLKey) private var address = ""

    struct MountTarget: Identifiable {
        let slot: BambuSlot
        let name: String
        var id: BambuSlot { slot }
    }

    var body: some View {
        NavigationStack {
            content
                .navigationDestination(isPresented: $showSettings) { BamBuddySettingsView() }
        }
        .task { await connectIfNeeded() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { Task { await connectIfNeeded() } }
        }
        .sheet(item: $mountTarget, onDismiss: { Task { await refresh() } }) { target in
            NavigationStack {
                LocationAssignmentView(initialLocationName: target.name, initialPrinterSlot: target.slot)
            }
        }
        .onChange(of: nfcManager.lastLocationWrite) { _, result in
            switch result {
            case .written(let uid):
                // The tag may have labelled a location before; it no longer does.
                if let uid { _ = store.locationRegistry?.detachTag(uid: uid) }
            case .blocked:
                store.postSaveNotice(String(localized: "That tag identifies a spool or filament. Unlink it from the Tags tab first, or use another tag.", comment: "Notice when writing a printer slot tag onto a tag that a spool or filament already uses."), record: bamBuddy.selectedPrinter?.name ?? "BamBuddy")
            case .failed(let reason):
                store.postSaveNotice(reason, record: bamBuddy.selectedPrinter?.name ?? "BamBuddy")
            case nil:
                break
            }
        }
    }

    @ViewBuilder
    private var content: some View {
        if BamBuddyService.isConfigured(address: address) {
            slotList
        } else {
            BamBuddySettingsView()
        }
    }

    private var slotList: some View {
        List {
            Section {
                statusRow
            }

            if let status = bamBuddy.status, let printerId = bamBuddy.selectedPrinterId {
                ForEach(status.ams.sorted { $0.id < $1.id }, id: \.id) { unit in
                    Section {
                        ForEach(unit.tray.sorted { $0.id < $1.id }, id: \.id) { tray in
                            slotRow(BambuSlot(printerId: printerId, amsId: unit.id, trayId: tray.id), tray: tray, status: status)
                        }
                    } header: {
                        Text(verbatim: unitTitle(unit))
                    }
                }
                let external = status.slots(printerId: printerId).filter(\.isExternal)
                if !external.isEmpty {
                    Section {
                        ForEach(external, id: \.self) { slot in
                            slotRow(slot, tray: status.tray(at: slot), status: status)
                        }
                    } header: {
                        Text("External", comment: "Section header in the Bambu Printer tab for the external spool holders.")
                    }
                }
            }

            if store.capabilities.kind != .spoolman {
                Section {
                    Label(String(localized: "Mount needs Spoolman as SpoolKid's library, because BamBuddy assigns Spoolman spools.", comment: "Warning in BamBuddy settings when SpoolKid's library is not Spoolman."), systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.orange)
                }
            }
        }
        .navigationTitle(Text(verbatim: bamBuddy.selectedPrinter?.name ?? "BamBuddy"))
        .refreshable { await refresh() }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    showSettings = true
                } label: {
                    Label {
                        Text("Printer Settings", comment: "Toolbar button in the Bambu Printer tab that opens BamBuddy settings.")
                    } icon: {
                        Image(systemName: "gearshape")
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var statusRow: some View {
        switch bamBuddy.connection {
        case .connecting:
            HStack {
                ProgressView()
                Text("Connecting…", comment: "Shown while SpoolKid connects to BamBuddy.")
            }
        case .offline(let reason):
            Label(reason, systemImage: "exclamationmark.triangle").foregroundStyle(.red)
        case .online, .notConfigured:
            if bamBuddy.selectedPrinterId == nil {
                Button {
                    showSettings = true
                } label: {
                    Text("Choose a printer in BamBuddy settings.", comment: "Bambu Printer tab row when BamBuddy has several printers and none is chosen.")
                }
            } else if let status = bamBuddy.status {
                Label {
                    Text(status.connected
                         ? String(localized: "Printer connected to BamBuddy", comment: "Bambu Printer tab status when BamBuddy is connected to the printer.")
                         : String(localized: "Printer offline in BamBuddy", comment: "Bambu Printer tab status when BamBuddy cannot reach the printer."))
                } icon: {
                    Image(systemName: status.connected ? "checkmark.circle.fill" : "wifi.slash")
                        .foregroundStyle(status.connected ? .green : .orange)
                }
            } else if let refreshError {
                Label(refreshError, systemImage: "exclamationmark.triangle").foregroundStyle(.red)
            } else {
                ProgressView()
            }
        }
    }

    private func unitTitle(_ unit: BamBuddyAMSUnit) -> String {
        // The unit's own name: the first slot's name up to the separator.
        let name = BambuSlot(printerId: 0, amsId: unit.id, trayId: 0).displayName()
        return name.components(separatedBy: " · ").first ?? name
    }

    private func slotRow(_ slot: BambuSlot, tray: BamBuddyTray?, status: BamBuddyPrinterStatus) -> some View {
        let name = slot.displayName(numberExternal: status.hasSeveralExternalHolders)
        return HStack(spacing: 12) {
            Circle()
                .fill(tray?.colorHex.flatMap { Color(hex: $0) } ?? Color.secondary.opacity(0.15))
                .overlay(Circle().strokeBorder(.secondary.opacity(0.4), lineWidth: 1))
                .frame(width: 28, height: 28)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: name).font(.body)
                Text(tray?.materialLabel ?? String(localized: "Empty", comment: "What a Bambu printer slot holds when it has no filament set."))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if store.capabilities.kind == .spoolman {
                Menu {
                    Button {
                        mountTarget = MountTarget(slot: slot, name: tagName(for: name))
                    } label: {
                        Label {
                            Text("Mount a Spool…", comment: "Menu item on a Bambu printer slot row that starts mounting a spool in the slot.")
                        } icon: {
                            Image(systemName: "arrow.down.to.line")
                        }
                    }
                    if readers.deviceReadsNFC {
                        Button {
                            nfcManager.writeLocationTag(
                                .printerSlot(slot, name: tagName(for: name)),
                                // A spool's or filament's tag is refused: it would
                                // stop identifying that spool.
                                blockedUIDs: store.tagMappedUIDs.union(store.filamentTagUIDs)
                            )
                        } label: {
                            Label {
                                Text("Write Slot Tag", comment: "Menu item on a Bambu printer slot row that writes an NFC tag standing for the slot.")
                            } icon: {
                                Image(systemName: "wave.3.right")
                            }
                        }
                        .disabled(nfcManager.isScanning)
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                        .imageScale(.large)
                        .accessibilityLabel(Text("Slot Actions", comment: "Accessibility label of the menu button on a Bambu printer slot row."))
                }
            }
        }
        .accessibilityIdentifier("bambuddy.slot.\(slot.amsId).\(slot.trayId)")
    }

    /// The name on a slot tag and in the session: "P1S AMS 1 · Slot 2".
    private func tagName(for slotName: String) -> String {
        guard let printer = bamBuddy.selectedPrinter?.name else { return slotName }
        return "\(printer) \(slotName)"
    }

    private func connectIfNeeded() async {
        if bamBuddy.connection != .online {
            await bamBuddy.connect()
        } else {
            await refresh()
        }
    }

    private func refresh() async {
        if bamBuddy.connection != .online {
            await bamBuddy.connect()
        } else {
            refreshError = await bamBuddy.refreshStatus()
        }
    }
}
