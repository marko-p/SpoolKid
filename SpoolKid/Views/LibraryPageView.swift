//
//  LibraryPageView.swift
//  SpoolKid
//
//  Purpose: The screen for one LibraryPage. The compact Library pushes it; the
//  wide Library shows it in the right column. Views render and route.
//

//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

import SwiftUI

struct LibraryPageView: View {
    let page: LibraryPage
    /// Pushed from another page: its own rows open nothing (the one-level rule).
    var isNested = false
    @ObservedObject var nfcManager: NFCManager
    @EnvironmentObject private var store: SpoolDataStore

    var body: some View {
        switch page {
        case .spool(let id): SpoolPageView(store: store, spoolID: id, isNested: isNested)
        case .filament(let id): FilamentPageView(store: store, filamentID: id, isNested: isNested)
        case .manufacturer(let id): ManufacturerPageView(store: store, vendorID: id, isNested: isNested)
        case .location(let name): LocationDetailView(store: store, locationName: name)
        case .manufacturerPicker(let id): FilamentManufacturerPickerPage(filamentID: id)
        case .weigh(let id): WeighSessionView(initialSpool: id.flatMap { id in store.spools.first { $0.id == id } })
        case .locations: ManageLocationsView()
        case .emptySpools: EmptySpoolListView(mode: .manage)
        case .settings: SettingsView()
        case .backendSettings: SpoolmanSettingsView()
        case .diagnostics: DiagnosticsHubView(nfcManager: nfcManager)
        case .colorMatching(let start): LoadoutPlannerView(start: start)
        }
    }
}
