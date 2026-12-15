//
//  SpoolPageView.swift
//  SpoolKid
//
//  Purpose: One spool, read first and led by what you do to it on the bench:
//  Link Tag, Write Tag, Location and Weigh, then its weight card, tags,
//  details, and Archive (Delete once archived). Edit shows the spool form in
//  place. Views render and route; the rules live in SpoolPage, TagLinkService
//  and SpoolTagWrite (conventions A2/A3).
//

//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

import SwiftUI

/// A pushed destination. It is never wrapped in its own NavigationStack.
struct SpoolPageView: View {
    @ObservedObject var store: SpoolDataStore
    let spoolID: Int
    /// Pushed from another page: cross-links render as plain text, so pages
    /// nest one level only (owner, 2026-11-03).
    var isNested = false
    /// Opens straight in Edit, scrolled to the weight section (the hub weight
    /// card's empty-spool-weight set-up).
    var startsEditingAtWeight = false

    private let leave = PageExit()
    @EnvironmentObject private var supportPrompts: SupportPromptService
    @EnvironmentObject private var printer: PrinterService
    @EnvironmentObject private var registry: PrinterRegistry
    @Environment(\.libraryDetail) private var detail
    @AppStorage(AppConfig.confirmBeforeDeleteKey) private var confirmBeforeDelete: Bool = true
    @AppStorage(AppConfig.locationSortFieldKey) private var locationSortField: String = LocationSortOption.manual.rawValue
    @AppStorage(AppConfig.locationSortAscendingKey) private var locationSortAscending: Bool = true

    @StateObject private var nfcManager = NFCManager()
    @StateObject private var recentTagManager = RecentTagManager()

    @State private var isEditing = false
    @State private var editsAtWeight = false
    @State private var pendingNFC: SpoolPageNFC?
    /// Which reader Link Tag and Write Tag use. Never stored.
    @State private var tagReader: TagReader = .iPhone
    @Environment(\.readerAvailability) private var readers
    /// The reader the operation in flight, or the last write, ran on.
    @State private var run = TagReaderRun()
    @State private var didApplyStart = false
    @State private var showingWeigh = false
    @State private var showingLocations = false
    @State private var filamentIDToOpen: Int?
    @State private var tagToUnlink: String?
    @State private var note: String?
    @State private var pendingMount: PendingMount?
    /// Whether the page is showing: a Mount that ends after the user left it reports through the store's notice instead.
    @State private var isOnScreen = false
    @State private var actionFailure: (title: String, message: String)?
    /// False until the page has looked for its spool once, fetching it when
    /// the store does not hold it, so "Not Found" means a real miss.
    @State private var hasLookedUp = false
    @State private var wasFound = false

    private var spool: Spool? { store.spools.first { $0.id == spoolID } }

    /// A Mount into a Bambu slot is running: it takes up to 15 s and the page must stay to show its end.
    private var isMounting: Bool { registry.bambuddy?.isMounting == true }

    /// A link or write that would replace FilaMan's one tag, awaiting the
    /// person's answer. Shown on the page's list, which is what started it.
    @State private var replaceRequest: TagReplaceRequest?
    /// The person chose Replace Tag before a write; the link after it replaces.
    @State private var replacesOnWriteLink = false

    var body: some View {
        Group {
            if let spool {
                if isEditing {
                    SpoolFormView(
                        store: store, spoolToEdit: spool,
                        onFinish: { isEditing = false; editsAtWeight = false },
                        opensAtWeight: editsAtWeight
                    )
                    .navigationBarBackButtonHidden(true)
                } else {
                    readList(spool)
                        .tagReplacePrompt($replaceRequest) { request in replace(request) }
                        .pageTitle("Spool")
                        .navigationBarBackButtonHidden(run.holdsScreen(isScanning: nfcManager.isScanning) || isMounting)
                        .interactiveDismissDisabled(run.holdsScreen(isScanning: nfcManager.isScanning) || isMounting)
                }
            } else if !hasLookedUp {
                ProgressView().pageTitle("Spool")
            } else {
                ContentUnavailableView("Spool Not Found", systemImage: "questionmark.circle")
                    .pageTitle("Spool")
            }
        }
        // The wide Library hides its bar while this page edits inline.
        .holdsLibraryDetail(isEditing)
        .environmentObject(store)
        .task {
            if spool == nil { await store.fetchSpools() }
            hasLookedUp = true
            wasFound = spool != nil
            if SpoolPage.appliesOnce(requested: startsEditingAtWeight, applied: didApplyStart), spool != nil {
                didApplyStart = true
                editsAtWeight = true
                isEditing = true
            }
        }
        .onChange(of: spool == nil) { _, isGone in
            if !isGone { wasFound = true }
            if SpoolPage.shouldDismiss(wasFound: wasFound, spool: spool) { leave() }
        }
        .onChange(of: nfcManager.isScanning) { _, isScanning in
            guard !isScanning, let result = nfcManager.scanResult else { return }
            nfcManager.scanResult = nil
            Task { await handleScan(result) }
        }
        .onChange(of: nfcManager.lastWriteSucceeded) { _, succeeded in
            let routed = SpoolPage.writeResult(pending: pendingNFC, succeeded: succeeded)
            pendingNFC = routed.pendingAfter
            if routed.handles { Task { await writeFinished() } }
        }
        .onChange(of: nfcManager.alertMessage) { _, message in
            guard let failure = SpoolPage.nfcFailure(message) else { return }
            nfcManager.alertMessage = ""
            pendingNFC = nil
            actionFailure = (String(localized: "NFC Error", comment: "Alert title on the Spool page when an NFC operation failed."), failure)
        }
        .onAppear { isOnScreen = true }
        .onDisappear { isOnScreen = false }
        .mountSpoolConfirmation($pendingMount, service: registry.bambuddy, onFinished: { mount, outcome in
            finishMount(mount, outcome)
        })
        .navigationDestination(isPresented: $showingWeigh) {
            WeighSessionView(initialSpool: spool)
        }
        .navigationDestination(item: $filamentIDToOpen) { id in
            FilamentPageView(store: store, filamentID: id, isNested: true)
        }
        .sheet(isPresented: $showingLocations) {
            NavigationStack {
                LocationPickerSheet(
                    title: spool.map { String(localized: "Move \($0.listTitle) to…", comment: "Title of the sheet that picks a new location for a spool. %@ is the spool's name.") }
                        ?? String(localized: "Move Spool to…", comment: "Title of the sheet that picks a new location for a spool."),
                    locations: ManageLocationsView.orderedLocationNames(
                        store: store, sortField: locationSortField, ascending: locationSortAscending
                    ),
                    // A location tag is read by the device's own NFC only.
                    onScanTag: readers.deviceReadsNFC ? { startNFC(.location) } : nil
                ) { patch in
                    Task { await setLocation(patch) }
                }
            }
        }
        .alert(
            "Unlink Tag?",
            isPresented: Binding(get: { tagToUnlink != nil }, set: { if !$0 { tagToUnlink = nil } }),
            presenting: tagToUnlink
        ) { uid in
            Button("Unlink", role: .destructive) { Task { await unlink(uid) } }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            if let spool {
                Text("Removes this tag from \(spool.listTitle) in \(store.capabilities.displayName). The tag itself is not erased.", comment: "Alert message on the Spool page when unlinking a tag. First %@ is the spool's name, second %@ is the backend name or Library.")
            } else {
                Text("Removes this tag from this spool in \(store.capabilities.displayName). The tag itself is not erased.", comment: "Alert message on the Spool page when unlinking a tag. %@ is the backend name or Library.")
            }
        }
        .alert(
            actionFailure?.title ?? "",
            isPresented: Binding(get: { actionFailure != nil }, set: { if !$0 { actionFailure = nil } })
        ) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(actionFailure?.message ?? "")
        }
    }

    // MARK: - Read list

    private func readList(_ spool: Spool) -> some View {
        List {
            Section {
                header(spool)
                TagReaderPicker(selection: $tagReader, purpose: .write(format: TagFormatService.shared.currentFormat))
                    .needsServer()
                if nfcManager.isScanning, let progress = run.progressText {
                    Text(progress).font(.subheadline).foregroundStyle(.secondary)
                }
                if nfcManager.lastWriteSucceeded, pendingNFC == nil, run.offersOtherSide, readers.deviceReadsNFC {
                    WriteOtherSideButton { beginWrite(spool, replacing: false, reader: .iPhone) }
                        .buttonStyle(.borderless)
                        .needsServer()
                }
                if isMounting {
                    HStack(spacing: 12) {
                        ProgressView()
                        Text("Mounting the spool…", comment: "Shown on the Spool page while a Mount into a Bambu printer slot waits for the printer to confirm.")
                            .foregroundStyle(.secondary)
                    }
                }
                tiles.needsServer()
                if let note {
                    Text(note).font(.body).foregroundStyle(.red)
                }
            }
            Section {
                HubSpoolWeightCard(spool: spool, onEditSpool: {
                    editsAtWeight = true
                    isEditing = true
                }, onSaved: { _ in })
                .id(spool.id)
                .needsServer()
            }
            tagsSection(spool).needsServer()
            detailsSection(spool)
            Section {
                SpoolArchiveControls(
                    spool: spool, store: store, confirmBeforeDelete: confirmBeforeDelete,
                    run: runSpoolAction
                )
            }
        }
        .readableContentWidth()
        .listStyle(.insetGrouped)
        .staleWhileServerDown()
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Edit") { isEditing = true }
                    .accessibilityIdentifier("spoolPage.edit")
            }
        }
    }

    private func header(_ spool: Spool) -> some View {
        HStack(spacing: 12) {
            FilamentSwatch(colors: spool.filament.colors, size: 44)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(spool.listTitle)
                        .font(.title3.bold())
                    Text("#\(spool.id)")
                        .foregroundStyle(.secondary)
                }
                if isNested {
                    Text(SpoolPage.headerSubtitle(spool))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                } else {
                    Button {
                        if let detail { detail.push(LibraryPush(.filament(spool.filament.id), isNested: true)) } else { filamentIDToOpen = spool.filament.id }
                    } label: {
                        Text(SpoolPage.headerSubtitle(spool))
                            .font(.subheadline)
                    }
                    .buttonStyle(.borderless)
                    .accessibilityIdentifier("spoolPage.filament")
                }
                if spool.archived == true {
                    Text("Archived")
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 2)
                        .foregroundStyle(.orange)
                        .overlay(Capsule().stroke(Color.orange, lineWidth: 1))
                        .accessibilityIdentifier("spoolPage.archived")
                }
            }
        }
    }

    private var tiles: some View {
        let tiles = SpoolPage.tiles(
            writesLinks: store.tagIdentity.writesLinks,
            isLinkScanning: pendingNFC == .link && nfcManager.isScanning,
            canRead: TagReaderOption.canServe(purpose: .read, printer: printer, store: store,
                                              deviceReadsNFC: readers.deviceReadsNFC),
            canWrite: TagReaderOption.canServe(
                purpose: .write(format: TagFormatService.shared.currentFormat), printer: printer,
                store: store, deviceReadsNFC: readers.deviceReadsNFC),
            readReady: TagReaderOption.canStart(selection: tagReader, purpose: .read, printer: printer,
                                                store: store, deviceReadsNFC: readers.deviceReadsNFC),
            writeReady: TagReaderOption.canStart(
                selection: tagReader, purpose: .write(format: TagFormatService.shared.currentFormat),
                printer: printer, store: store, deviceReadsNFC: readers.deviceReadsNFC)
        )
        return LazyVGrid(
            columns: Array(
                repeating: GridItem(.flexible(), spacing: 8),
                count: HubTileGrid.columnCount(forTileCount: tiles.count)
            ),
            spacing: 8
        ) {
            ForEach(tiles, id: \.id) { tile in
                HubTile(action: tile) { perform(tile.id) }
                    .buttonStyle(.borderless)
            }
        }
    }

    @ViewBuilder
    private func tagsSection(_ spool: Spool) -> some View {
        let rows = SpoolPage.tagRows(for: spool)
        Section {
            if rows.isEmpty {
                Text("No tags").foregroundStyle(.secondary)
            }
            ForEach(rows, id: \.uid) { row in
                HStack {
                    Text(row.uid).font(.body.monospaced())
                    Spacer()
                    if row.canUnlink {
                        Button("Unlink", role: .destructive) { tagToUnlink = row.uid }
                            .buttonStyle(.borderless)
                    }
                }
            }
        } header: {
            Text("Tags")
        }
    }

    @ViewBuilder
    private func detailsSection(_ spool: Spool) -> some View {
        let statusName = spool.statusId.flatMap { id in store.spoolStatusOptions.first { $0.id == id }?.label }
        let rows = SpoolPage.detailRows(
            for: spool, visibleFieldIDs: SpoolFormView.visibleFieldIDs(for: store.capabilities), statusName: statusName
        )
        if !rows.isEmpty {
            Section {
                ForEach(rows, id: \.label) { row in
                    LabeledContent(row.label, value: row.value)
                }
            }
        }
    }

    // MARK: - Actions

    private func perform(_ id: HubTileID) {
        note = nil
        switch id {
        case .weigh:
            if let detail { detail.push(LibraryPush(.weigh(spoolID: spoolID))) } else { showingWeigh = true }
        case .writeTag:
            guard let spool else { return }
            // Asked before the write, not after: the new tag's ID is unknown
            // until it has been written, and Cancel must leave the tag blank.
            if store.tagIdentity.writesLinks,
               let request = TagReplaceRequest.writing(
                   spool: spool, knownUID: nil, targets: store.tagIdentity.linkTargets
               ) {
                replaceRequest = request
                return
            }
            beginWrite(spool, replacing: false)
        case .linkTag:
            startNFC(.link)
        case .setLocation:
            showingLocations = true
        default:
            break
        }
    }

    private func beginWrite(_ spool: Spool, replacing: Bool, reader: TagReader? = nil) {
        let write = SpoolTagWrite.spoolWrite(for: spool, store: store)
        // No usable reader (a device without NFC, printer busy): start nothing.
        guard let started = reader.map({ TagReaderRun(reader: $0, isWriting: true) })
            ?? TagReaderRun.starting(tagReader, purpose: .write(format: write.format), printer: printer,
                                     store: store, deviceReadsNFC: readers.deviceReadsNFC)
        else { return }
        replacesOnWriteLink = replacing
        pendingNFC = .write
        run = started
        nfcManager.writeTag(data: write.data, format: write.format, reader: run.reader)
    }

    /// Replace Tag: a scan-link continues with `replacing`; a write starts.
    private func replace(_ request: TagReplaceRequest) {
        guard let target = request.spool else { return }
        if request.uid.isEmpty {
            guard let spool = store.spools.first(where: { $0.id == target.id }) else { return }
            beginWrite(spool, replacing: true)
        } else {
            Task {
                note = await TagLinkService.assign(
                    request.uid, to: target, in: store, replacing: true
                ).followUpNote
            }
        }
    }

    private func startNFC(_ purpose: SpoolPageNFC) {
        // A location tag is never on a spool holder: only Link Tag may use a toolhead.
        let started = purpose == .link
            ? TagReaderRun.starting(tagReader, purpose: .read, printer: printer, store: store,
                                    deviceReadsNFC: readers.deviceReadsNFC)
            : (readers.deviceReadsNFC ? TagReaderRun.iPhone : nil)
        guard let started else { return }
        pendingNFC = purpose
        run = started
        nfcManager.startScanning(reader: run.reader)
    }

    private func handleScan(_ result: ScanResult) async {
        guard let spool else { return }
        defer { pendingNFC = nil }
        switch pendingNFC {
        case .link:
            if !result.isSpoolKidRecord, let uid = result.cardUID,
               let request = TagReplaceRequest.linking(
                   uid: uid, to: spool, targets: store.tagIdentity.linkTargets
               ) {
                replaceRequest = request
                return
            }
            note = await TagLinkService.linkScanned(result, to: spool, in: store)
        case .location:
            if let slotTag = result.slotTag {
                await handleSlotTag(slotTag, spool: spool)
                return
            }
            guard let name = SpoolPage.locationFromScan(result, registry: store.locationRegistry) else {
                note = String(localized: "That isn't a location tag.", comment: "Note on the Spool page after scanning a tag that does not label a storage location.")
                return
            }
            await setLocation(.set(name))
        case .write, nil:
            break
        }
    }

    /// A slot tag scanned for the location: the selected printer's slot offers the Mount popup; anything else says why not.
    private func handleSlotTag(_ payload: SlotTagPayload, spool: Spool) async {
        await registry.bambuddy?.ensureMountReady(spools: store.spools)
        let decision = SlotScanDecision.decide(
            payload: payload, printers: registry.printers, selectedID: registry.selected?.id,
            availability: registry.bambuddy?.mountAvailability
        )
        switch decision {
        case .mount(let tag): pendingMount = PendingMount(spool: spool, slot: tag.slot)
        case .refuse(let message): note = message
        }
    }

    /// The end of a Mount started here. The popup's alert shows a failure while the page is up; a user who
    /// left meanwhile still hears how it ended, and a confirmed mount is always acknowledged.
    private func finishMount(_ mount: PendingMount, _ outcome: MountOutcome) {
        guard outcome == .confirmed || !isOnScreen else { return }
        let slot = mount.slot.name(in: registry.bambuddy?.status?.units ?? [])
        store.postSaveNotice(outcome.notice(spool: mount.spool.listTitle, slot: slot), record: nil)
    }

    /// The spool form's write follow-up: record the tag, count the success,
    /// and in Tag Links link the tag just written to this spool.
    private func writeFinished() async {
        guard var data = nfcManager.tagDataToWrite, let spool else { return }
        if data.name == nil { data.name = spool.filament.name }
        recentTagManager.addTag(data, format: nfcManager.writeFormatToUse)
        supportPrompts.record(.tagWriteSucceeded)
        guard store.tagIdentity.writesLinks, let uid = nfcManager.lastWrittenTagUID else { return }
        let replacing = replacesOnWriteLink
        replacesOnWriteLink = false
        note = await TagLinkService.assign(uid, to: spool, in: store, replacing: replacing).followUpNote
    }

    private func setLocation(_ patch: SpoolmanPatchValue<String>) async {
        let result = await store.assignLocation(spoolIDs: [spoolID], to: patch)
        if !result.isCompleteSuccess {
            note = store.errorMessage ?? String(localized: "The spool could not be moved.", comment: "Note on the Spool page when changing the spool's location failed and the backend gave no reason.")
        }
    }

    private func unlink(_ uid: String) async {
        guard let spool else { return }
        note = await TagLinkService.unlink(uid, from: spool, in: store)
    }

    /// Archive, Unarchive and Delete. A failure shows as an alert; Delete's
    /// success closes the page (`SpoolPage.shouldDismiss`).
    private func runSpoolAction(failureTitle: String, fallback: String, _ write: @escaping () async -> Bool) {
        Task {
            let didWrite = await write()
            let outcome = SaveOutcome.classify(didSave: didWrite, message: store.errorMessage, failureFallback: fallback)
            if let failure = outcome.failure {
                actionFailure = (failureTitle, failure)
            }
        }
    }
}
