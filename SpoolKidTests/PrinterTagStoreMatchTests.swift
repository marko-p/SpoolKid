//
//  PrinterTagStoreMatchTests.swift
//  SpoolKidTests
//
//  Purpose: Which tag store a U1 on the extended firmware reads, and when
//  SpoolKid switches that store on to match it (issue #24).
//

//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

import Foundation
import Testing
@testable import SpoolKid

struct PrinterTagStoreMatchTests {
    private static let server = "http://192.168.20.33:7912"
    private let printerID = UUID()

    /// Issue #24's setup: firmware -24 (no `tag_store`), Spoolman 0.27.1,
    /// SpoolKid's defaults (Spoolman Tags on, SpoolLink off).
    private var issue24: PrinterTagStoreMatch.Inputs {
        PrinterTagStoreMatch.Inputs(
            printerID: printerID,
            printerStore: .cardUIDs,
            printerSpoolmanServer: Self.server,
            connectionTarget: "spoolman|" + ServerAddress.identity(of: Self.server),
            tagStoresKnown: true,
            availableTagStores: [.spoolmanTags, .cardUIDs],
            mode: .tagLinks,
            welcomeDone: true,
            nativeTagsOn: true,
            spoolLinkOn: false,
            matched: []
        )
    }

    // MARK: - The printer's store

    @Test func extendedFirmwareWithoutTagStoreReadsCardUIDs() {
        #expect(PrinterTagStoreMatch.printerStore(stack: .extendedFirmware, spoollink: nil) == .cardUIDs)
        #expect(PrinterTagStoreMatch.printerStore(stack: .extendedFirmware, spoollink: [:]) == .cardUIDs)
        #expect(PrinterTagStoreMatch.printerStore(stack: .extendedFirmware, spoollink: ["tag_store": ""]) == .cardUIDs)
    }

    @Test func tagStoreValuesMap() {
        #expect(PrinterTagStoreMatch.printerStore(stack: .extendedFirmware, spoollink: ["tag_store": "card_uids"]) == .cardUIDs)
        #expect(PrinterTagStoreMatch.printerStore(stack: .extendedFirmware, spoollink: ["tag_store": " Native "]) == .spoolmanTags)
        #expect(PrinterTagStoreMatch.printerStore(stack: .extendedFirmware, spoollink: ["tag_store": "something"]) == nil)
    }

    @Test func otherStacksReadNoStore() {
        #expect(PrinterTagStoreMatch.printerStore(stack: .stock, spoollink: nil) == nil)
        #expect(PrinterTagStoreMatch.printerStore(stack: .bespok3d, spoollink: ["tag_store": "native"]) == nil)
    }

    // MARK: - When to switch a store on

    @Test func theIssue24SetupSwitchesSpoolLinkOn() {
        #expect(PrinterTagStoreMatch.storeToSwitchOn(issue24) == .cardUIDs)
    }

    @Test func aNativeU1SwitchesSpoolmanTagsOn() {
        var inputs = issue24
        inputs.printerStore = .spoolmanTags
        inputs.nativeTagsOn = false
        inputs.spoolLinkOn = true
        #expect(PrinterTagStoreMatch.storeToSwitchOn(inputs) == .spoolmanTags)
    }

    @Test func aStoreAlreadyOnIsLeftAlone() {
        var inputs = issue24
        inputs.spoolLinkOn = true
        #expect(PrinterTagStoreMatch.storeToSwitchOn(inputs) == nil)
    }

    @Test func aMatchedPrinterIsNotMatchedAgain() {
        var inputs = issue24
        inputs.matched = [PrinterTagStoreMatch.matchedKey(printerID: printerID, store: .cardUIDs)]
        #expect(PrinterTagStoreMatch.storeToSwitchOn(inputs) == nil)
    }

    @Test func anotherSpoolmanIsLeftAlone() {
        var inputs = issue24
        inputs.printerSpoolmanServer = "http://spoolman.local:7912"
        #expect(PrinterTagStoreMatch.storeToSwitchOn(inputs) == nil)
        inputs.printerSpoolmanServer = nil
        #expect(PrinterTagStoreMatch.storeToSwitchOn(inputs) == nil)
    }

    @Test func aSingleStoreServerIsLeftAlone() {
        var inputs = issue24
        inputs.availableTagStores = [.cardUIDs]
        #expect(PrinterTagStoreMatch.storeToSwitchOn(inputs) == nil)
    }

    @Test func aFilaManBackendIsLeftAlone() {
        var inputs = issue24
        inputs.availableTagStores = [.filamanTags, .cardUIDs]
        inputs.connectionTarget = "filaman|" + ServerAddress.identity(of: Self.server)
        #expect(PrinterTagStoreMatch.storeToSwitchOn(inputs) == nil)
    }

    @Test func unknownStoresAreLeftAlone() {
        var inputs = issue24
        inputs.tagStoresKnown = false
        #expect(PrinterTagStoreMatch.storeToSwitchOn(inputs) == nil)
    }

    @Test func onlyTagLinksModeIsMatched() {
        var inputs = issue24
        inputs.mode = .spoolID
        #expect(PrinterTagStoreMatch.storeToSwitchOn(inputs) == nil)
        inputs.mode = .neither
        #expect(PrinterTagStoreMatch.storeToSwitchOn(inputs) == nil)
    }

    @Test func notBeforeTheWelcomeGuide() {
        var inputs = issue24
        inputs.welcomeDone = false
        #expect(PrinterTagStoreMatch.storeToSwitchOn(inputs) == nil)
    }

    @Test func noPrinterStoreNoMatch() {
        var inputs = issue24
        inputs.printerStore = nil
        #expect(PrinterTagStoreMatch.storeToSwitchOn(inputs) == nil)
    }

    @Test func switchKeysNameTheSpoolmanSwitches() {
        #expect(PrinterTagStoreMatch.switchKey(for: .cardUIDs) == AppConfig.spoolmanPersistCardUIDKey)
        #expect(PrinterTagStoreMatch.switchKey(for: .spoolmanTags) == AppConfig.spoolmanNativeTagsEnabledKey)
        #expect(PrinterTagStoreMatch.switchKey(for: .filamanTags) == nil)
    }
}

@MainActor
struct PrinterTagStoreMatchRunTests {
    private static let server = "http://192.168.20.33:7912"
    private let printerID = UUID()
    private let defaults = UserDefaults(suiteName: UUID().uuidString)!
    private let writer: MockMigrationWriter
    private let store: SpoolDataStore

    /// Spoolman 0.27 (both stores), connected, Tag Links, one spool whose
    /// tag is in Spoolman Tags only — issue #24.
    init() {
        let spool = Spool(
            id: 1, filament: Filament(id: 1, name: "PLA Red", material: "PLA", vendor: nil, diameter: 1.75, weight: 1000),
            archived: nil, extra: nil, statusId: nil, externalId: nil, purchaseDate: nil, nativeTagUIDs: ["AABBCCDD"]
        )
        writer = MockMigrationWriter(serverSpools: [spool], capabilities: .spoolman)
        writer.availableTagStores = [.spoolmanTags, .cardUIDs]
        writer.connectionTarget = "spoolman|" + ServerAddress.identity(of: Self.server)
        defaults.set("tagLinks", forKey: AppConfig.tagIdentityModeKey)
        defaults.set(true, forKey: AppConfig.spoolmanConnectionValidKey)
        defaults.set(true, forKey: AppConfig.hasCompletedWelcomeKey)
        store = SpoolDataStore(repository: writer, defaults: defaults)
    }

    private var inputs: PrinterTagStoreMatch.Inputs {
        PrinterTagStoreMatch.Inputs(
            printerID: printerID, printerStore: .cardUIDs, printerSpoolmanServer: Self.server,
            connectionTarget: writer.connectionTarget, tagStoresKnown: true,
            availableTagStores: [.spoolmanTags, .cardUIDs], mode: .tagLinks, welcomeDone: true,
            nativeTagsOn: true, spoolLinkOn: false, matched: []
        )
    }

    @Test func runSwitchesSpoolLinkOnAndCopies() async {
        let outcome = await PrinterTagStoreMatch.run(inputs, store: store, defaults: defaults)
        #expect(outcome?.store == .cardUIDs)
        #expect(outcome?.result.copied == 1)
        #expect(outcome?.result.failures.isEmpty == true)
        #expect(defaults.bool(forKey: AppConfig.spoolmanPersistCardUIDKey))
        #expect(defaults.object(forKey: AppConfig.spoolmanNativeTagsEnabledKey) as? Bool ?? true) // still on
        #expect(defaults.stringArray(forKey: AppConfig.printerTagStoreMatchedKey) == [PrinterTagStoreMatch.matchedKey(printerID: printerID, store: .cardUIDs)])
        #expect(writer.setCardUIDsCalls.map(\.uids) == [["AABBCCDD"]])
    }

    @Test func runningTwiceActsOnce() async {
        _ = await PrinterTagStoreMatch.run(inputs, store: store, defaults: defaults)
        defaults.set(false, forKey: AppConfig.spoolmanPersistCardUIDKey) // the user switched it off
        var again = inputs
        again.matched = Set(defaults.stringArray(forKey: AppConfig.printerTagStoreMatchedKey) ?? [])
        #expect(await PrinterTagStoreMatch.run(again, store: store, defaults: defaults) == nil)
        #expect(defaults.bool(forKey: AppConfig.spoolmanPersistCardUIDKey) == false)
    }

    @Test func aFailedCopyIsReported() async {
        writer.setCardUIDsError = "Server said no"
        let outcome = await PrinterTagStoreMatch.run(inputs, store: store, defaults: defaults)
        #expect(outcome?.result.copied == 0)
        #expect(outcome?.result.failures.map(\.message) == ["Server said no"])
        #expect(defaults.bool(forKey: AppConfig.spoolmanPersistCardUIDKey))
        #expect(defaults.stringArray(forKey: AppConfig.printerTagStoreMatchedKey)?.count == 1)
    }

    /// Final review: the Printer tab's task is cancelled when the view
    /// re-keys or disappears; the copy it started must still finish.
    @Test func aCancelledCallerStillFinishesTheCopy() async {
        writer.setCardUIDsFailsWhenCancelled = true
        let caller = Task { await PrinterTagStoreMatch.run(inputs, store: store, defaults: defaults) }
        caller.cancel()
        let outcome = await caller.value
        #expect(outcome?.result.copied == 1)
        #expect(outcome?.result.failures.isEmpty == true)
    }

    /// Final review: the run flips the switch and records the match, so a
    /// task keyed on them would cancel itself. The trigger leaves them out.
    @Test func runDoesNotChangeItsOwnTrigger() async {
        let before = PrinterTagStoreMatch.Trigger(inputs)
        _ = await PrinterTagStoreMatch.run(inputs, store: store, defaults: defaults)
        var after = inputs
        after.spoolLinkOn = true
        after.matched = Set(defaults.stringArray(forKey: AppConfig.printerTagStoreMatchedKey) ?? [])
        #expect(after != inputs)
        #expect(PrinterTagStoreMatch.Trigger(after) == before)
    }

    @Test func runDoesNothingWhenTheDecisionSaysNo() async {
        var alreadyOn = inputs
        alreadyOn.spoolLinkOn = true
        #expect(await PrinterTagStoreMatch.run(alreadyOn, store: store, defaults: defaults) == nil)
        #expect(writer.setCardUIDsCalls.isEmpty)
        #expect(defaults.stringArray(forKey: AppConfig.printerTagStoreMatchedKey) == nil)
    }

    @Test func theMessageNamesThePrinterStoreAndFailures() {
        let outcome = PrinterTagStoreMatch.Outcome(
            store: .cardUIDs,
            result: TagStoreSync.TagCopyResult(copied: 2, failures: [.init(label: "PLA Red", message: "Server said no")])
        )
        let message = PrinterTagStoreMatch.alertMessage(outcome, printerName: "U1", connectionRowLabel: "Spoolman")
        for part in ["U1", "SpoolLink", "Library → Spoolman → Tag Identity", "2", "PLA Red", "Server said no"] {
            #expect(message.contains(part), "missing \(part)")
        }
        #expect(PrinterTagStoreMatch.alertTitle(.cardUIDs).contains("SpoolLink"))
    }
}
