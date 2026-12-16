//
//  PrinterTagStoreMatch.swift
//  SpoolKid
//
//  Purpose: Switch on the tag store a connected U1 reads (issue #24).
//  paxx12's extended firmware reads ONE store (PR #867, merged to its develop
//  2026-11-04): `[spoolman] tag_store` in `extended2.cfg`, `card_uids` by
//  default or `native` (Spoolman 0.27's own tags), rendered into Moonraker's
//  `[spoollink]` section. Released firmware (v2.0.0-paxx12-24) has no
//  `tag_store` and reads `card_uids`. SpoolKid's defaults put new links in
//  Spoolman Tags only, so such a printer never saw them.
//

//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

import Foundation

nonisolated enum PrinterTagStoreMatch {
    /// The store the printer's SpoolLink reads. Nil off the extended
    /// firmware, or for a `tag_store` value this app does not know.
    static func printerStore(stack: PrinterStack, spoollink: [String: Any]?) -> TagStore? {
        guard stack == .extendedFirmware else { return nil }
        let value = (spoollink?["tag_store"] as? String ?? "").trimmingCharacters(in: .whitespaces).lowercased()
        switch value {
        case "", "card_uids": return .cardUIDs
        case "native": return .spoolmanTags
        default: return nil
        }
    }

    struct Inputs: Equatable, Sendable {
        var printerID: UUID
        var printerStore: TagStore?
        var printerSpoolmanServer: String?
        var connectionTarget: String
        var tagStoresKnown: Bool
        var availableTagStores: Set<TagStore>
        var mode: TagIdentityMode
        var welcomeDone: Bool
        var nativeTagsOn: Bool
        var spoolLinkOn: Bool
        /// `matchedKey`s already acted on.
        var matched: Set<String>
    }

    /// What the Printer tab keys its match task on: `Inputs` without the two
    /// switches and `matched`, which `run` itself changes — keyed on those,
    /// the task would cancel its own copy (final review, 2026-12-07).
    struct Trigger: Equatable, Sendable {
        let printerID: UUID
        let printerStore: TagStore?
        let printerSpoolmanServer: String?
        let connectionTarget: String
        let tagStoresKnown: Bool
        let availableTagStores: Set<TagStore>
        let mode: TagIdentityMode
        let welcomeDone: Bool

        init(_ inputs: Inputs) {
            printerID = inputs.printerID
            printerStore = inputs.printerStore
            printerSpoolmanServer = inputs.printerSpoolmanServer
            connectionTarget = inputs.connectionTarget
            tagStoresKnown = inputs.tagStoresKnown
            availableTagStores = inputs.availableTagStores
            mode = inputs.mode
            welcomeDone = inputs.welcomeDone
        }
    }

    /// The store to switch on, or nil. Only on a server that keeps both
    /// stores (Spoolman 0.27+): elsewhere the printer's store is the only
    /// one, or not a Spoolman one.
    static func storeToSwitchOn(_ inputs: Inputs) -> TagStore? {
        guard let store = inputs.printerStore,
              PrinterService.sharesSpoolman(printerServer: inputs.printerSpoolmanServer, connectionTarget: inputs.connectionTarget),
              inputs.tagStoresKnown,
              inputs.availableTagStores.isSuperset(of: [.spoolmanTags, .cardUIDs]),
              inputs.mode == .tagLinks,
              inputs.welcomeDone,
              !inputs.matched.contains(matchedKey(printerID: inputs.printerID, store: store))
        else { return nil }
        let isOn = store == .cardUIDs ? inputs.spoolLinkOn : inputs.nativeTagsOn
        return isOn ? nil : store
    }

    static func matchedKey(printerID: UUID, store: TagStore) -> String {
        "\(printerID.uuidString)|\(store.rawValue)"
    }

    struct Outcome: Equatable, Identifiable {
        let store: TagStore
        let result: TagStoreSync.TagCopyResult
        var id: TagStore { store }
    }

    @MainActor
    static func inputs(printerID: UUID, printer: PrinterService, store: SpoolDataStore, defaults: UserDefaults) -> Inputs {
        Inputs(
            printerID: printerID,
            printerStore: printer.spoolLinkTagStore,
            printerSpoolmanServer: printer.spoolmanServer,
            connectionTarget: store.connectionTarget,
            tagStoresKnown: store.tagStoresKnown,
            availableTagStores: store.availableTagStores,
            mode: store.tagIdentity.mode,
            welcomeDone: defaults.bool(forKey: AppConfig.hasCompletedWelcomeKey),
            nativeTagsOn: defaults.object(forKey: AppConfig.spoolmanNativeTagsEnabledKey) as? Bool ?? true,
            spoolLinkOn: defaults.bool(forKey: AppConfig.spoolmanPersistCardUIDKey),
            matched: Set(defaults.stringArray(forKey: AppConfig.printerTagStoreMatchedKey) ?? [])
        )
    }

    /// Switches the printer's store on, records the match, then copies the
    /// other store's links into it. Recorded before the copy: a failed copy
    /// is reported once, not retried on every connection; Migration
    /// Management copies again.
    @MainActor
    static func run(_ inputs: Inputs, store: SpoolDataStore, defaults: UserDefaults) async -> Outcome? {
        guard let target = storeToSwitchOn(inputs), let key = switchKey(for: target) else { return nil }
        defaults.set(true, forKey: key)
        let matched = defaults.stringArray(forKey: AppConfig.printerTagStoreMatchedKey) ?? []
        defaults.set(matched + [matchedKey(printerID: inputs.printerID, store: target)], forKey: AppConfig.printerTagStoreMatchedKey)
        // Unstructured: the caller's task (the Printer tab's) is cancelled
        // when the view re-keys or disappears, and a cancelled request fails
        // mid-copy after the match is already recorded.
        let result = await Task { await TagStoreSync.copy(into: target, in: store) }.value
        WorkflowTraceStore.log(path: "tags", step: "printer-store-match", details: [
            "store": target.rawValue,
            "copied": String(result.copied),
            "failures": String(result.failures.count)
        ])
        return Outcome(store: target, result: result)
    }

    static func alertTitle(_ store: TagStore) -> String {
        String(localized: "\(store.displayName) Turned On", comment: "Alert title on the Printer tab after SpoolKid switched on a tag store to match the printer. %@ is the store's name, SpoolLink or Spoolman Tags, never translated.")
    }

    static func alertMessage(_ outcome: Outcome, printerName: String, connectionRowLabel: String) -> String {
        let store = outcome.store.displayName
        var message = String(localized: "\(printerName) reads tag links from \(store), so SpoolKid turned it on in Library → \(connectionRowLabel) → Tag Identity.", comment: "Alert message on the Printer tab after SpoolKid switched on a tag store to match the printer. First %@ is the printer's name, second %@ the store's name (SpoolLink or Spoolman Tags, never translated), third %@ the backend row in the Library tab, such as Spoolman. Library is the tab name, Tag Identity a settings section.")
        message += "\n\n" + String(localized: "Tag links copied: \(outcome.result.copied)", comment: "Line in the Printer tab alert after SpoolKid switched on a tag store: how many existing tag links it copied into that store.")
        guard !outcome.result.failures.isEmpty else { return message }
        message += "\n\n" + String(localized: "Not copied:", comment: "Heading in the Printer tab alert, above the tag links that could not be copied into the store SpoolKid switched on.")
        for failure in outcome.result.failures {
            message += "\n\(failure.label): \(failure.message)"
        }
        return message
    }

    /// The Spoolman switch that sends new links to `store`.
    static func switchKey(for store: TagStore) -> String? {
        switch store {
        case .cardUIDs: AppConfig.spoolmanPersistCardUIDKey
        case .spoolmanTags: AppConfig.spoolmanNativeTagsEnabledKey
        case .filamanTags: nil
        }
    }
}
