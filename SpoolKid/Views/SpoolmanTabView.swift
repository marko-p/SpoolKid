//
//  SpoolmanTabView.swift
//  SpoolKid
//
//  Purpose: The Library tab content — resource management for whichever backend
//  is active (Spoolman, FilaMan, or the on-device Library). The name is history:
//  this tab predates the other two backends and is shared by all three.
//  Features:
//  - The spool list is the tab's root (ManageSpoolsView in Library mode, grouped
//    by filament by default). Above it: the backend connection row with the
//    spool count (and, under Tag Links, the tagged count) under it, the
//    migrate / copy-tags offers, then the search field.
//  - A bottom toolbar: Locations, Empty Spools, Weigh Spools and Add Spool
//    (the Add Spool sheet).
//  - ContentUnavailableView when the active backend has no valid connection.
//  - Settings (and Diagnostics, when enabled) in the toolbar.
//

//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

import SwiftUI
import SwiftData
import TipKit

/// Equatable on its only input: `ContentView` observes `PrinterRegistry`, so
/// every live printer push re-renders it. Passed on to this tab, that rebuilt an
/// open menu several times a second and threw its scroll position away. What the
/// tab itself observes (stores, settings, environment) still updates it.
/// `ContentView` applies `.equatable()`.
struct SpoolmanTabView: View, Equatable {
    /// For `==`: the manager is main-actor isolated, its identity is not.
    private let nfcManagerID: ObjectIdentifier

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.nfcManagerID == rhs.nfcManagerID
    }

    /// Held only to hand to the Diagnostics hub, whose Tag Explorer needs a
    /// live NFC session. This tab does not scan anything itself.
    @ObservedObject var nfcManager: NFCManager

    /// Spelled out because the synthesized memberwise initializer would inherit
    /// the `private` of the stored properties below and stop `ContentView` from
    /// constructing this view.
    init(nfcManager: NFCManager) {
        _nfcManager = ObservedObject(wrappedValue: nfcManager)
        nfcManagerID = ObjectIdentifier(nfcManager)
    }

    @EnvironmentObject private var store: SpoolDataStore
    @EnvironmentObject private var spoolManService: SpoolmanService
    @Environment(\.modelContext) private var modelContext
    @Environment(\.scenePhase) private var scenePhase
    /// True while the root shows a launch-time sheet, which the tips'
    /// popovers would otherwise cover.
    @Environment(\.hidesFirstRunTips) private var hidesFirstRunTips

    /// The bar's four icons left to right, then the grouping tip, one at a
    /// time — the Tags tab's pattern, so two popovers never compete.
    @State private var tips = TipGroup(.ordered) {
        LocationsTip()
        EmptySpoolsTip()
        WeighSpoolsTip()
        AddSpoolTip()
        SpoolmanManageTip()
    }

    /// False while a screen is pushed over the list, or the tab is off
    /// screen: a popover anchored on this root would present over it.
    @State private var isRootOnScreen = false

    /// Also false from the tap that opens a screen, not only once the list has
    /// gone: that tap retires the button's tip and makes the next one current,
    /// which iOS 27 leaves up over the pushed screen. The split pushes nothing
    /// over the list.
    private var showsFirstRunTips: Bool {
        isRootOnScreen && !hidesFirstRunTips
            && (showsSplit || page == nil) && !showingAddSpoolFlow
    }

    /// Read for the grouping tip only; the list owns the setting.
    @AppStorage(AppConfig.spoolGroupingKey) private var groupingRaw: String = SpoolGrouping.filament.rawValue
    /// The system's row height. The spool list lowers its own for the compact
    /// spool rows; the rows above it get this back.
    @Environment(\.defaultMinListRowHeight) private var systemMinRowHeight
    /// The ACTIVE backend's validated-connection flag. Reading Spoolman's here
    /// is what made this whole tab render "No Spoolman Connection" on a
    /// FilaMan-only install (F34).
    private var availability = BackendAvailability()
    @AppStorage(AppConfig.spoolmanUrlKey) private var spoolmanUrl = ""

    /// Bumped by pull-to-refresh so the backend row re-probes along with it.
    @State private var reachabilityProbeToken = 0

    @AppStorage(AppConfig.diagnosticsEnabledKey) private var diagnosticsEnabled = false
    /// The one screen pushed from the Library root.
    @State private var page: LibraryPage?
    @State private var showingAddSpoolFlow = false
    /// Select mode for the root list. A stack's root gets no edit mode of its
    /// own (a pushed list does), so without this the list's Select reached the
    /// List but not `ManageSpoolsView`: no selection circles, no Archive bar.
    @State private var listEditMode: EditMode = .inactive
    @State private var unsyncedLocalRows: UnsyncedLocalRowCount = .counted(0)
    @State private var showMigrationSheet = false
    @State private var showNativeCopySheet = false
    @State private var showFilamanCopySheet = false
    /// What the open page and this tab tell each other (split only).
    @State private var detail = LibraryDetailChannel()
    /// Everything pushed on the wide Library's right column. One path, so a new
    /// sidebar selection or a fold can empty it (the split's own navigation
    /// controller keeps pushes that live anywhere else).
    @State private var detailPath: [LibraryPush] = []

    /// Whether the backend's library is usable right now. `isOnDeviceStorage`
    /// no longer needs a special case: the local backend declares no connection
    /// flag, which `BackendAvailability` already answers as available.
    private var isBackendAvailable: Bool {
        availability.isAvailable(store.capabilities)
            && ServerDownPresentation.decide(isDown: serverLink.isDown, hasLoadedRows: !store.spools.isEmpty) != .notConnected
    }

    @Environment(\.serverLink) private var serverLink

    @Environment(\.horizontalSizeClass) private var sizeClass

    /// Regular width (the unfolded Duo) shows the list and the open page side
    /// by side; every other case is the push stack. The not-connected screen
    /// is the stack's, in every width.
    private var showsSplit: Bool { isBackendAvailable && sizeClass == .regular }

    var body: some View {
        Group {
            if showsSplit { splitLayout } else { stackLayout }
        }
        .onAppear {
            let binding = $page
            detail.close = { binding.wrappedValue = nil }
            let path = $detailPath
            // A double tap would otherwise stack the same page twice.
            detail.push = { if path.wrappedValue.last != $0 { path.wrappedValue.append($0) } }
        }
        // A hold belongs to the page that set it; a fold or a new page ends it.
        .onChange(of: showsSplit) { detail.releaseAll(); detailPath = [] }
        .onChange(of: page) { detail.releaseAll(); detailPath = [] }
        .sheet(isPresented: $showingAddSpoolFlow) {
            AddSpoolFlowView(store: store)
        }
        .sheet(isPresented: $showMigrationSheet, onDismiss: {
            unsyncedLocalRows = MigrationService.unsyncedLocalRowCount(in: modelContext)
        }) {
            NavigationStack {
                MigrationReviewView(
                    service: MigrationService(
                        context: modelContext,
                        writer: store
                    )
                )
            }
        }
        .sheet(isPresented: $showNativeCopySheet) {
            NavigationStack {
                TagStoreCopyView(
                    target: .spoolmanTags,
                    intro: TagStoreText.copyIntoNativeIntro(count: nativeCopyCount)
                )
            }
        }
        .sheet(isPresented: $showFilamanCopySheet) {
            NavigationStack {
                TagStoreCopyView(
                    target: .filamanTags,
                    intro: TagStoreText.copyIntoFilamanIntro(count: filamanCopyCount)
                )
            }
        }
        .task {
            unsyncedLocalRows = MigrationService.unsyncedLocalRowCount(in: modelContext)
            await store.fetchFilaments()
            await store.fetchVendors()
        }
        // Spools refetch on every return, not once: Sort: Recent follows the
        // backend's `last_used`, which a print moves while SpoolKid is in the
        // background. The list's own `.onAppear` covers tab switches and pops.
        .onChange(of: scenePhase) { _, newPhase in
            if newPhase == .active {
                Task { await store.fetchSpools() }
            }
        }
        // A deleted spool, filament or manufacturer leaves nothing to show; the
        // right column returns to its placeholder. Split only: a compact stack
        // keeps its pages, which show their own "Not Found" state.
        .onChange(of: [store.spools.count, store.filaments.count, store.vendors.count]) {
            guard showsSplit, !store.isLoading, let open = page else { return }
            if open.isGone(
                spoolIDs: Set(store.spools.map(\.id)),
                filamentIDs: Set(store.filaments.map(\.id)),
                vendorIDs: Set(store.vendors.map(\.id))
            ) {
                page = nil
            }
        }
    }

    /// The list, with the root's own toolbar, banner and first-appearance work.
    /// `inSplit` leaves the Library bar to the right column and the page to the
    /// right column's stack.
    private func spoolList(inSplit: Bool) -> some View {
        ManageSpoolsView(
            libraryRows: AnyView(
                libraryRows
                    .environment(\.defaultMinListRowHeight, systemMinRowHeight)
                    .staleWhileServerDown()
            ),
            // Spools are already fetched by the list's own refresh.
            onRefresh: {
                await store.fetchFilaments()
                await store.fetchVendors()
                reachabilityProbeToken += 1
            },
            onShowSettings: { page = .settings },
            onOpen: { page = $0 },
            openPage: inSplit ? page : nil
        )
        .environment(\.editMode, $listEditMode)
        .safeAreaInset(edge: .top, spacing: 0) { ServerDownBanner(showsStaleNote: true) }
        .onAppear {
            isRootOnScreen = true
            // A sign-out that cannot be repaired from here is repaired in the form.
            // In the split the list appears once per tab visit, not on every
            // return from a page, so this overrides the open page only when a
            // sign-out is pending: the repair form is exactly what to show then.
            if spoolManService.signedOutNotice != nil { page = .backendSettings }
        }
        .onDisappear { isRootOnScreen = false }
    }

    /// Today's layout: one stack, the list at its root, every screen pushed.
    private var stackLayout: some View {
        let caps = store.capabilities
        return NavigationStack {
            Group {
                if isBackendAvailable {
                    spoolList(inSplit: false)
                        // The tab's actions, in thumb reach and off the list. On the
                        // root only — a pushed screen has its own controls — and not
                        // while selecting, when the list floats its selection
                        // actions here instead.
                        .floatingBottomBar(alignedToTabBar: false) {
                            if !listEditMode.isEditing {
                                libraryActions
                            }
                        }
                } else {
                    // Only a server backend can land here — on-device storage is
                    // always available — so `displayName` always names a server.
                    // Shared with the Home dashboard: it is one screen, and the
                    // recovery copy F37 added has to be on both (the picker that
                    // strands a user is reachable from either).
                    BackendNotConnectedView(
                        capabilities: caps,
                        symbol: caps.tabSymbol,
                        onOpenBackendSettings: { page = .backendSettings }
                    )
                    .safeAreaInset(edge: .top, spacing: 0) { ServerDownBanner() }
                    // The list takes its title from ManageSpoolsView.
                    .navigationTitle("Library")
                }
            }
            .toolbar {
                // Settings sits in the list's own trailing group, after Select and
                // Sort & Filter (`onShowSettings`), where the other tabs keep it.
                // Off the list, the tab supplies it itself.
                if !isBackendAvailable {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button(action: { page = .settings }) {
                            Image(systemName: "gearshape")
                        }
                        .accessibilityLabel("Settings")
                    }
                }
                diagnosticsToolbarItem
            }
            .navigationDestination(item: $page) { LibraryPageView(page: $0, nfcManager: nfcManager) }
        }
    }

    /// Regular width: the list left, the open page right. Both columns stay
    /// visible, in portrait too.
    private var splitLayout: some View {
        NavigationSplitView(columnVisibility: .constant(.all)) {
            spoolList(inSplit: true)
                .environment(\.isNarrowListColumn, true)
                // Switching pages rebuilds the right column, which would drop an
                // open form's unsaved edits, so the list waits for Save or Cancel.
                .disabled(detail.isHeld)
                .toolbar { diagnosticsToolbarItem }
                // The Duo ignores this (the system keeps about a third); kept for iPad.
                .navigationSplitViewColumnWidth(min: 360, ideal: 390, max: 440)
                .toolbar(removing: .sidebarToggle)
        } detail: {
            // Every push in this column goes through `detailPath`, so a new page
            // starts with nothing pushed on it.
            // The destination sits inside the stack, where a `NavigationLink(value:)` finds it.
            NavigationStack(path: $detailPath) {
                detailRoot
                    .navigationDestination(for: LibraryPush.self) {
                        LibraryPageView(page: $0.page, isNested: $0.isNested, nfcManager: nfcManager)
                    }
            }
            .id(page)
        }
        .navigationSplitViewStyle(.balanced)
        .environment(\.libraryDetail, detail)
    }

    @ViewBuilder
    private var detailRoot: some View {
        Group {
            if let page {
                LibraryPageView(page: page, nfcManager: nfcManager)
            } else {
                ContentUnavailableView(
                    "Select a Spool",
                    systemImage: "sidebar.left",
                    description: Text("Choose a spool, filament, manufacturer or location from the list.", comment: "Library split view: description of the right column when nothing is selected.")
                )
            }
        }
        // `isRootOnScreen` has one writer in the split, the list: this root's own
        // appear/disappear flickers whenever `.id(page)` rebuilds the stack.
        // The bar sits under the right column; a screen pushed from the page
        // covers it, as on iPhone.
        .floatingBottomBar(alignedToTabBar: false) {
            if LibraryPage.showsLibraryBar(on: page) && !listEditMode.isEditing && !detail.isHeld {
                libraryActions
            }
        }
    }

    /// The bug is the way IN to the experiments, the cog the way in to
    /// SpoolKid's settings. Absent entirely unless the user has opted
    /// in — an ordinary user has nothing to do behind it.
    @ToolbarContentBuilder
    private var diagnosticsToolbarItem: some ToolbarContent {
        if diagnosticsEnabled {
            ToolbarItem(placement: .topBarLeading) {
                Button(action: { page = .diagnostics }) {
                    Image(systemName: "ladybug")
                }
                .accessibilityLabel("Help Improve SpoolKid")
            }
        }
    }

    /// What sits above the spool groups. Sections, so they scroll with the list
    /// and empty when a search narrows it to spools.
    @ViewBuilder
    private var libraryRows: some View {
        let caps = store.capabilities
        let copyCount = nativeCopyCount
        let filamanCount = filamanCopyCount

        LeadingSection {
            BackendConnectionRow(probeToken: reachabilityProbeToken)
        } footer: {
            let atCapacity = caps.spoolCapacity.map { store.activeSpools.count >= $0 } == true
            Text(Self.countsLine(count: store.activeSpools.count, capacity: caps.spoolCapacity, tagged: taggedCount))
                .foregroundStyle(atCapacity ? .orange : .secondary)
                .accessibilityIdentifier("library.counts")
                // The grouping tip points here: the line is there whenever the
                // list is, while group headers are not (Group By None).
                .tipPopover(
                    showsFirstRunTips && Self.showsGroupingTip(
                        grouping: SpoolGrouping(rawValue: groupingRaw) ?? .filament,
                        activeSpoolCount: store.activeSpools.count
                    ) ? tips.currentTip as? SpoolmanManageTip : nil,
                    arrowEdge: .top
                )
            if caps.isOnDeviceStorage {
                Text(LocalModeCopy.storageExplanation)
                Text(LocalModeCopy.spoolmanBenefit)
            }
        }

        if offersLocalLibraryMigration {
            LeadingSection {
                Button {
                    showMigrationSheet = true
                } label: {
                    HStack {
                        Label("Migrate local library to \(caps.displayName)", systemImage: "arrow.up.square")
                            .foregroundStyle(.primary)
                        Spacer()
                        Image(systemName: "chevron.right")
                            .foregroundStyle(.secondary)
                            .font(.system(size: 13, weight: .semibold))
                    }
                }
                .needsServer()
            }
        }

        if copyCount > 0 {
            LeadingSection {
                Button {
                    showNativeCopySheet = true
                } label: {
                    HStack {
                        Label(TagStoreText.copyRowLabel(count: copyCount), systemImage: "tag")
                            .foregroundStyle(.primary)
                        Spacer()
                        Image(systemName: "chevron.right")
                            .foregroundStyle(.secondary)
                            .font(.system(size: 13, weight: .semibold))
                    }
                }
                .needsServer()
            }
        }

        if filamanCount > 0 {
            LeadingSection {
                Button {
                    showFilamanCopySheet = true
                } label: {
                    HStack {
                        Label(TagStoreText.copyRowLabel(count: filamanCount, target: .filamanTags), systemImage: "tag")
                            .foregroundStyle(.primary)
                        Spacer()
                        Image(systemName: "chevron.right")
                            .foregroundStyle(.secondary)
                            .font(.system(size: 13, weight: .semibold))
                    }
                }
                .needsServer()
            }
        }
    }

    /// Left to right: Locations, Empty Spools, Weigh Spools, then Add Spool as
    /// the screen's one prominent action (owner, 2026-10-29), large and
    /// centred (owner, 2026-11-04).
    private var libraryActions: some View {
        HStack(spacing: FloatingBottomBarMetrics.largeButtonSpacing) {
            BottomBarButton(title: String(localized: "Locations", comment: "Library tab bottom bar icon button: open the locations list."), systemImage: "mappin.and.ellipse", large: true) {
                LocationsTip().invalidate(reason: .actionPerformed)
                page = .locations
            }
            .accessibilityIdentifier("spoolman.manageLocations")
            .tipPopover(showsFirstRunTips ? tips.currentTip as? LocationsTip : nil, arrowEdge: .bottom)
            BottomBarButton(title: String(localized: "Empty Spools", comment: "Library tab bottom bar icon button: open the empty spool library."), systemImage: "circle.circle", large: true) {
                EmptySpoolsTip().invalidate(reason: .actionPerformed)
                page = .emptySpools
            }
            .accessibilityIdentifier("spoolman.manageEmptySpools")
            .tipPopover(showsFirstRunTips ? tips.currentTip as? EmptySpoolsTip : nil, arrowEdge: .bottom)
            BottomBarButton(title: String(localized: "Weigh Spools", comment: "Library tab bottom bar icon button: start weighing spools."), systemImage: "scalemass", large: true) {
                WeighSpoolsTip().invalidate(reason: .actionPerformed)
                page = .weigh(spoolID: nil)
            }
            .needsServer()
            .tipPopover(showsFirstRunTips ? tips.currentTip as? WeighSpoolsTip : nil, arrowEdge: .bottom)
            BottomBarButton(title: String(localized: "Add Spool", comment: "Library tab bottom bar icon button: add a spool."), systemImage: "plus", prominent: true, large: true) {
                AddSpoolTip().invalidate(reason: .actionPerformed)
                showingAddSpoolFlow = true
            }
            .needsServer()
            .accessibilityIdentifier("library.addSpool")
            // On a transparent stand-in: anchored on the prominent glass
            // button itself, the popover opened beside it, not above. Hit
            // testing goes off outside tipPopover: inside it, the tip's
            // anchor still caught every tap meant for the button.
            .overlay {
                Color.clear
                    .tipPopover(showsFirstRunTips ? tips.currentTip as? AddSpoolTip : nil, arrowEdge: .bottom)
                    .allowsHitTesting(false)
            }
        }
    }

    /// Spools that hold a tag, counted only while Tag Links is in effect —
    /// the same number as Home's Tag coverage card.
    private var taggedCount: Int? {
        guard store.tagIdentity.effectiveMode == .tagLinks else { return nil }
        return DashboardStatsService.tagCoverage(
            in: store.spools, ledger: TagAssociationStore.shared.snapshot()
        ).tagged
    }

    /// The grouping tip talks about group headers, so it waits while the
    /// list shows none: Group By None, or no spools at all.
    nonisolated static func showsGroupingTip(grouping: SpoolGrouping, activeSpoolCount: Int) -> Bool {
        SpoolListGrouping.layout(grouping: grouping, isFilamentDrillDown: false).showsHeaders
            && activeSpoolCount > 0
    }

    /// "48 / 100 spools · 31 tagged". `tagged` is nil unless Tag Links is in
    /// effect, and then the tagged part is left off.
    nonisolated static func countsLine(count: Int, capacity: Int?, tagged: Int?) -> String {
        let spools: String
        if capacity == nil {
            spools = SpoolUsage.spoolCountText(count)
        } else {
            let usage = usageLabel(count: count, capacity: capacity)
            spools = String(localized: "\(usage) spools", comment: "Library count line when the backend has a spool limit. %@ is the usage against the limit, such as \"48 / 100\".")
        }
        guard let tagged else { return spools }
        return String(localized: "\(spools) · \(tagged) tagged", comment: "Library count line with the tagged count. First %@ is the spool count such as \"48 spools\", %lld is how many spools have an NFC tag.")
    }

    /// Whether to offer uploading the on-device Library. Reads the active
    /// backend's capability, not the Spoolman URL plus Spoolman's connection
    /// flag — that pairing is what made this row dead on FilaMan.
    private var offersLocalLibraryMigration: Bool {
        MigrationService.shouldOfferMigration(
            capabilities: store.capabilities,
            localRows: unsyncedLocalRows
        )
    }

    /// Links SpoolKid resolves that Spoolman Tags does not hold yet — zero
    /// unless the identity mode links tags and Spoolman Tags is one of its stores.
    private var nativeCopyCount: Int {
        guard store.tagIdentity.linkTargets.contains(.spoolmanTags) else { return 0 }
        return TagStoreAudit.missingLinks(
            into: .spoolmanTags, spools: store.spools, filaments: store.filaments
        ).copyable.count
    }

    /// Spools FilaMan Tags could take a tag for — zero unless it is a link target.
    private var filamanCopyCount: Int {
        guard store.tagIdentity.linkTargets.contains(.filamanTags) else { return 0 }
        return TagStoreAudit.missingLinks(
            into: .filamanTags, spools: store.spools, filaments: store.filaments
        ).copyable.count
    }

    /// Capacity `nil` means unlimited — show the bare count. Capping is a
    /// capability of the backend, not a property of "being local".
    nonisolated static func usageLabel(count: Int, capacity: Int?) -> String {
        guard let capacity else { return "\(count)" }
        return "\(count.formatted()) / \(capacity.formatted())"
    }
}

/// How a `BackendReachability` reads on the status menu item.
///
/// Presentation lives here rather than on the enum itself, which is declared in
/// the service layer alongside `SpoolDataRepository` and has no business
/// knowing about `Color`.
///
/// This is display-only state, kept separate from the sticky
/// `<backend>_connection_valid` flag (which gates SpoolLink provisioning,
/// migration offers, and backend selection). It is driven by a lightweight live
/// probe so the indicator reflects actual reachability rather than "validated at
/// least once." `nil` is a probe still in flight — the repository never returns
/// that, because it never has that answer to give.
extension BackendReachability {
    static func statusColor(for reachability: BackendReachability?) -> Color {
        switch reachability {
        case .none, .alwaysAvailable, .notConfigured:
            return .secondary
        case .reachable:
            return .statusSuccess
        case .unreachable:
            return .statusError
        }
    }

    static func statusText(for reachability: BackendReachability?) -> String {
        switch reachability {
        case .none:
            return String(localized: "Checking…", comment: "Backend status in the Library backend row while the connection is being checked.")
        case .alwaysAvailable:
            return String(localized: "Local", comment: "Backend status in the Library backend row when the on-device Library is used.")
        case .notConfigured:
            return String(localized: "Not configured", comment: "Backend status in the Library backend row when the server is not set up yet.")
        case .reachable:
            return String(localized: "Connected", comment: "Backend status in the Library backend row when the server answers.")
        case .unreachable:
            return String(localized: "Unreachable", comment: "Backend status in the Library backend row when the server does not answer.")
        }
    }
}
