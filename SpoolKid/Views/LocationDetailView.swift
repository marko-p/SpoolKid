//
//  LocationDetailView.swift
//  SpoolKid
//
//  Purpose: One location — what is in it, how to put spools in or take them
//  out, and how to rename or delete it. Assignment goes through the ordinary
//  spool save, so each backend's own mechanism does the work unchanged.
//

//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

import SwiftUI

struct LocationDetailView: View {
    @ObservedObject var store: SpoolDataStore
    let locationName: String

    private let leave = PageExit()

    @State private var showRename = false
    @State private var showSpoolPicker = false
    @State private var showAssignment = false
    @State private var isAssigning = false

    @StateObject private var nfcManager = NFCManager()
    /// Scanning and writing location tags take the device's own NFC.
    @Environment(\.readerAvailability) private var readers
    @State private var blockedUID: String?
    @State private var renamedTo: String?
    @State private var offerTagPrompt = false
    /// Set by the rename sheet, consumed by its `onDismiss`. Raising the alert
    /// from inside the sheet's own callback presents it while the sheet is
    /// still dismissing, and SwiftUI renders that alert inert — both buttons
    /// greyed out, neither responding. The prompt waits for the sheet to be
    /// gone.
    @State private var pendingRenamePrompt = false
    /// Why "Match to…" or "Remove From This Device" could not be saved; the
    /// screen stays open to show it.
    @State private var reconcileError: String?

    /// The name this screen is currently showing. Starts as the pushed-in
    /// `locationName`, but a rename in this session re-points every lookup
    /// (and the nav title) at the new name instead — `locationName` alone
    /// would go stale the moment the registry entry underneath it is renamed.
    ///
    /// Deliberately never reset back to `nil`: `offerTagPrompt` alone tracks
    /// whether the rewrite alert should still show, so dismissing that alert
    /// can't also yank this screen's notion of "current name" back to a name
    /// the registry no longer has an entry under.
    private var effectiveName: String { renamedTo ?? locationName }

    private var spoolsHere: [Spool] {
        LocationGrouping.spools(in: effectiveName, from: store.activeSpools)
    }

    private var record: LocationRecord? {
        store.locationRegistry?.record(named: effectiveName)
    }

    /// `nil` when there is nothing to offer. The tags keep working either way —
    /// resolution is by uuid and the on-tag name is a cached label — so this is
    /// about a tag not lying, not about it breaking.
    static func tagPromptCopy(tagCount: Int) -> String? {
        guard tagCount > 0 else { return nil }
        return String(localized: "This location is on \(tagCount) tags. Write the new name to them?", comment: "Message of the Update the Tag alert after renaming a location. %lld is how many tags carry the location; the catalog has plural forms (one: write the name to it).")
    }

    var body: some View {
        List {
            let syncState = store.syncState(forLocationNamed: effectiveName)
            if let banner = LocationReconciliation.banner(
                state: syncState,
                locationName: effectiveName,
                storage: store.capabilities.storagePlace
            ) {
                Section {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(banner.title)
                            .font(.headline)
                        Text(banner.message)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)

                        if syncState == .missingFromBackend {
                            let candidates = LocationReconciliation.unclaimedBackendLocations(
                                store.locations, records: store.registeredLocations
                            )
                            if candidates.isEmpty {
                                Group {
                                    switch store.capabilities.storagePlace {
                                    case .onDevice:
                                        Text("There is no unmatched location in your library to match it to.", comment: "Footnote on a location missing from the on-device Library when no other location is left to match it with.")
                                    case .server(let name):
                                        Text("There is no unmatched location in \(name) to match it to.", comment: "Footnote on a location missing from the server when no other server location is left to match it with. %@ is the backend name, such as Spoolman.")
                                    }
                                }
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                            } else {
                                Menu("Match to…") {
                                    ForEach(candidates, id: \.self) { candidate in
                                        Button(candidate) {
                                            if store.matchRegisteredLocation(currentName: effectiveName, to: candidate) {
                                                leave()
                                            } else {
                                                reconcileError = Self.reconcileFailure(
                                                    store.errorMessage,
                                                    base: String(localized: "\(effectiveName) could not be matched to \(candidate).", comment: "Error when matching a device-only location to a backend location failed. First %@ is this location, second %@ the backend location."),
                                                    withReason: { reason in String(localized: "\(effectiveName) could not be matched to \(candidate). \(reason)", comment: "Error when matching a device-only location to a backend location failed, with the reason. First %@ is this location, second %@ the backend location, third %@ the reason (a sentence).") }
                                                )
                                            }
                                        }
                                    }
                                }
                                .accessibilityIdentifier("location.matchTo")
                            }

                            Button("Remove From This Device", role: .destructive) {
                                if store.forgetRegisteredLocation(named: effectiveName) {
                                    leave()
                                } else {
                                    reconcileError = Self.reconcileFailure(
                                        store.errorMessage,
                                        base: String(localized: "\(effectiveName) could not be removed from this device.", comment: "Error when forgetting a device-only location failed. %@ is the location name."),
                                        withReason: { reason in String(localized: "\(effectiveName) could not be removed from this device. \(reason)", comment: "Error when forgetting a device-only location failed, with the reason. First %@ is the location name, second %@ the reason (a sentence).") }
                                    )
                                }
                            }

                            if let reconcileError {
                                Text(reconcileError)
                                    .foregroundStyle(.red)
                            }
                        }
                    }
                    .padding(.vertical, 4)
                }
            }

            Section {
                if spoolsHere.isEmpty {
                    Text("No spools are in \(effectiveName).", comment: "Shown in a location's page when no spool is in it. %@ is the location name.")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(spoolsHere) { spool in
                        SpoolUsageRow(spool: spool, style: .withFilament)
                            .swipeActions(edge: .trailing) {
                                Button("Remove", role: .destructive) {
                                    assign(spool: spool, to: .setNil)
                                }
                                .needsServer()
                            }
                    }
                }
            } header: {
                Text(SpoolUsage.spoolCountText(spoolsHere.count))
            }
            .environment(\.spoolIDDigits, SpoolUsageRow.idDigits(for: spoolsHere))

            Section {
                Button {
                    showSpoolPicker = true
                } label: {
                    Label {
                        Text("Assign a Spool", comment: "Button on a location's page that picks a spool to put into this location.")
                    } icon: {
                        Image(systemName: "plus.circle")
                    }
                }
                .disabled(isAssigning)
                .accessibilityIdentifier("location.assignSpool")

                if readers.deviceReadsNFC {
                    Button {
                        showAssignment = true
                    } label: {
                        Label {
                            Text("Scan Spools Into \(effectiveName)", comment: "Button on a location's page that scans spool tags to put the spools into this location. %@ is the location name.")
                        } icon: {
                            Image(systemName: "wave.3.right")
                        }
                    }
                    .accessibilityIdentifier("location.scanSpoolsIn")
                }
            }
            .needsServer()

            // The count is information and stays; the button needs a reader.
            if readers.deviceReadsNFC || (record?.tagUIDs.count ?? 0) > 0 {
            Section {
                if readers.deviceReadsNFC {
                    Button {
                        startTagWrite()
                    } label: {
                        Label(
                            (record?.tagUIDs.count ?? 0) == 0
                                ? String(localized: "Write Location Tag", comment: "Button on a location's page that writes a tag for the location, when it has none yet.")
                                : String(localized: "Write Another Tag", comment: "Button on a location's page that writes one more tag for the location."),
                            systemImage: "wave.3.right"
                        )
                    }
                    .disabled(nfcManager.isScanning)
                    .accessibilityIdentifier("location.writeTag")
                }

                if let count = record?.tagUIDs.count, count > 0 {
                    Text("\(count) tags carry this location.", comment: "Caption on a location's page. %lld is how many tags carry the location; the catalog has plural forms.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } header: {
                Text("NFC", comment: "Section header on a location's page for its NFC tags.")
            }
            .needsServer()
            }
        }
        .readableContentWidth()
        .staleWhileServerDown()
        .navigationTitle(effectiveName)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Rename") { showRename = true }
            }
        }
        .sheet(isPresented: $showRename, onDismiss: {
            guard pendingRenamePrompt else { return }
            pendingRenamePrompt = false
            offerTagPrompt = readers.deviceReadsNFC
        }) {
            NavigationStack {
                LocationFormView(store: store, currentLocation: effectiveName) { newName in
                    renamedTo = newName
                    pendingRenamePrompt = true
                }
            }
        }
        .sheet(isPresented: $showSpoolPicker) {
            NavigationStack {
                SpoolSelectionView { spool in
                    showSpoolPicker = false
                    assign(spool: spool, to: .set(effectiveName))
                }
            }
        }
        .sheet(isPresented: $showAssignment) {
            NavigationStack {
                LocationAssignmentView(initialLocationName: effectiveName)
            }
        }
        .refreshable { await store.fetchSpools() }
        .onChange(of: nfcManager.lastLocationWrite) { _, result in
            switch result {
            case .written(let uid):
                if let uid, let record {
                    store.recordWrittenLocationTag(uid: uid, to: record.uuid, locationName: record.name)
                }
                // Whatever was just written carries the current name — nothing
                // left to offer, even if this write came from the rename alert
                // itself.
                offerTagPrompt = false
                mirrorTagUID(uid)
            case .blocked(let uid):
                blockedUID = uid
            case .failed(let reason):
                store.postSaveNotice(reason, record: effectiveName)
            case nil:
                break
            }
        }
        .alert(Self.blockedTitle(owner: blockedUID.map(store.owner(ofTagUID:)) ?? .none), isPresented: Binding(
            get: { blockedUID != nil },
            set: { if !$0 { blockedUID = nil } }
        ), presenting: blockedUID) { uid in
            if Self.canUnlinkBlockedTag(owner: store.owner(ofTagUID: uid)) {
                Button("Unlink and Continue", role: .destructive) {
                    Task {
                        let unlinked = await store.unlinkTag(uid: uid)
                        blockedUID = nil
                        guard unlinked else {
                            store.postSaveNotice(String(localized: "The tag could not be unlinked from its spool.", comment: "Notice when unlinking a blocking tag from its spool failed."), record: effectiveName)
                            return
                        }
                        startTagWrite()
                    }
                }
                Button("Cancel", role: .cancel) { blockedUID = nil }
            } else {
                Button("OK", role: .cancel) { blockedUID = nil }
            }
        } message: { uid in
            Text(blockedMessage(for: uid))
        }
        .alert("Update the Tag?", isPresented: Binding(
            get: { offerTagPrompt && Self.tagPromptCopy(tagCount: record?.tagUIDs.count ?? 0) != nil },
            set: { if !$0 { offerTagPrompt = false } }
        )) {
            Button("Write Tag") { offerTagPrompt = false; startTagWrite() }
            Button("Later", role: .cancel) { offerTagPrompt = false }
        } message: {
            Text(Self.tagPromptCopy(tagCount: record?.tagUIDs.count ?? 0) ?? "")
        }
    }

    private func assign(spool: Spool, to location: SpoolmanPatchValue<String>) {
        Task {
            isAssigning = true
            defer { isAssigning = false }

            let ok = await store.updateSpool(id: spool.id, draft: .locationAssignment(location))
            if !ok {
                store.postSaveNotice(
                    store.errorMessage ?? String(localized: "The spool could not be moved.", comment: "Notice when assigning a spool to a location failed and the backend gave no reason."),
                    record: spool.listTitle
                )
            }
        }
    }

    /// Records the tag on the backend's own location row, where the backend has
    /// a field for it — FilaMan's `locations.identifier` today. Silent on every
    /// backend that has none, and on a location the backend has not heard of
    /// yet: the tag works either way, because a location tag resolves by the
    /// uuid it carries against the device registry.
    ///
    /// A failure is reported but never retried and never undoes the write: the
    /// tag is written and registered, and the mirror is what the backend's
    /// other clients read.
    private func mirrorTagUID(_ uid: String?) {
        guard let uid else { return }
        Task {
            let outcome = await store.setLocationTagUID(locationName: effectiveName, uid: uid)
            if let note = outcome.note {
                store.postSaveNotice(note, record: effectiveName)
            }
        }
    }

    private func startTagWrite() {
        // A location must exist in the registry before it can be tagged — the
        // uuid on the tag is the registry entry's.
        Task {
            if record == nil {
                let outcome = await store.addLocation(name: effectiveName)
                // A failed create leaves no registry entry, so there is no uuid
                // to put on a tag — and without this the button would be tapped
                // and nothing at all would happen: no alert, no NFC session.
                if case .failed(let reason) = outcome {
                    store.postSaveNotice(reason, record: effectiveName)
                    return
                }
            }
            guard let record else {
                store.postSaveNotice(
                    String(localized: "\(effectiveName) could not be saved on this device, so there is no tag to write.", comment: "Notice when a location could not be registered on this device, so no tag can be written. %@ is the location name."),
                    record: effectiveName
                )
                return
            }
            nfcManager.writeLocationTag(
                LocationTagPayload(uuid: record.uuid, name: record.name),
                // A filament's tag is refused too: a shelf taking it would
                // make it owned twice.
                blockedUIDs: store.tagMappedUIDs.union(store.filamentTagUIDs)
            )
        }
    }

    /// The failure line, with the backend's reason appended when it gave one.
    /// Both forms are whole catalog sentences — no concatenation.
    static func reconcileFailure(_ reason: String?, base: String, withReason: (String) -> String) -> String {
        reason.map(withReason) ?? base
    }

    nonisolated static func blockedTitle(owner: TagOwner) -> String {
        if case .filament = owner { return String(localized: "Tag Belongs to a Filament", comment: "Alert title when the tag to write a location onto belongs to a filament.") }
        return String(localized: "Tag Is Linked to a Spool", comment: "Alert title when the tag to write a location onto is linked to a spool.")
    }

    /// A spool's claim can be released from here; a filament's is released
    /// from the filament, in its form or from its scan.
    nonisolated static func canUnlinkBlockedTag(owner: TagOwner) -> Bool {
        if case .filament = owner { return false }
        return true
    }

    private func blockedMessage(for uid: String) -> String {
        let owner = store.owner(ofTagUID: uid)
        if case .filament = owner, let refusal = owner.claimRefusal(attemptedBy: .location(name: effectiveName)) {
            return refusal
        }
        return spoolClaimMessage(for: uid)
    }

    private func spoolClaimMessage(for uid: String) -> String {
        if let spool = store.findSpool(byCardUID: uid) {
            return String(localized: "This tag is linked to \(spool.listTitle). Writing a location tag will unlink it.", comment: "Alert message when writing a location tag onto a tag that is linked to a spool. %@ is the spool name.")
        }
        return String(localized: "This tag is linked to a spool. Writing a location tag will unlink it.", comment: "Alert message when writing a location tag onto a tag linked to a spool that cannot be found.")
    }
}
