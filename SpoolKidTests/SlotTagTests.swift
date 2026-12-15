//
//  SlotTagTests.swift
//  SpoolKidTests
//
//  Purpose: A slot tag is its own record type: it is never read as a location,
//  nor a location as a slot, and Write Slot Tag refuses every UID that has an owner.
//

//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

import Foundation
import SwiftData
import Testing
@testable import SpoolKid

@MainActor
struct SlotTagTests {
    private func makeStore() throws -> SpoolDataStore {
        let container = try ModelContainer(
            for: LocalVendor.self, LocalFilament.self, LocalSpool.self,
                 LocalIdSequence.self, LocationRegistryEntry.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        let context = ModelContext(container)
        let defaults = UserDefaults(suiteName: UUID().uuidString)!
        defaults.set(TagIdentityMode.tagLinks.rawValue, forKey: AppConfig.tagIdentityModeKey)
        return SpoolDataStore(
            repository: LocalRepository(context: context),
            registry: LocationRegistry(context: context, backendKind: .local),
            defaults: defaults
        )
    }

    @Test func ownedTagUIDsCoversAllOwners() async throws {
        let store = try makeStore()
        let filament = try #require(await store.addFilament(draft: FilamentDraft(name: "PLA Basic")))
        let spool = try #require(await store.addSpool(draft: SpoolDraft(filamentId: filament.id)))
        let spoolUID = "04A1B2C3D4E5F6"
        let filamentUID = "04A1B2C3D4E5F7"
        let locationUID = "04A1B2C3D4E5F8"
        let freeUID = "04A1B2C3D4E5F9"

        #expect(await store.setCardUIDs(spoolId: spool.id, uids: [spoolUID]))
        #expect(await store.linkFilamentTag(filamentId: filament.id, uid: filamentUID) == .linked)
        let outcome = await store.addLocation(name: "Shelf A")
        _ = outcome
        let record = try #require(store.locationRegistry?.record(named: "Shelf A"))
        store.recordWrittenLocationTag(uid: locationUID, to: record.uuid, locationName: "Shelf A")

        let owned = store.ownedTagUIDs
        for uid in [spoolUID, filamentUID, locationUID, freeUID, "", "04ffffffffffff"] {
            let normalized = SpoolMappingService.normalizeUID(uid)
            #expect(owned.contains(normalized) == (store.owner(ofTagUID: uid) != .none), "\(uid)")
        }
        #expect(owned.contains(spoolUID))
        #expect(owned.contains(filamentUID))
        #expect(owned.contains(locationUID))
        #expect(!owned.contains(freeUID))
    }

    private var slot: SlotTagPayload {
        SlotTagPayload(serial: "01P00A000000001", slot: BambuSlot(ams: 0, tray: 2), name: "AMS 1 · Slot 3")
    }

    @Test func aSlotRecordIsNotALocationAndViceVersa() throws {
        let slotData = try #require(slot.encoded())
        #expect(LocationTagPayload.decode(payload: slotData, mimeType: SlotTagPayload.mimeType) == nil)
        #expect(LocationTagPayload.decode(payload: slotData, mimeType: LocationTagPayload.mimeType) == nil)

        let location = LocationTagPayload(uuid: UUID(), name: "Shelf A")
        let locationData = try #require(location.encoded())
        #expect(SlotTagPayload.decode(payload: locationData, mimeType: LocationTagPayload.mimeType) == nil)
        #expect(SlotTagPayload.decode(payload: locationData, mimeType: SlotTagPayload.mimeType) == nil)
    }

    @Test func theTagExplorerNamesASlotTag() throws {
        let data = try #require(slot.encoded())
        #expect(TagDumpDecode.name(forMIMEType: SlotTagPayload.mimeType, payload: data) == TagDumpDecode.slotTag)
        let locationData = try #require(LocationTagPayload(uuid: UUID(), name: "Shelf A").encoded())
        #expect(TagDumpDecode.name(forMIMEType: LocationTagPayload.mimeType, payload: locationData) == TagDumpDecode.locationTag)
    }

    @Test func aScanResultCarriesTheSlotAlone() {
        let result = ScanResult(cardUID: "04AA", tagData: nil, format: nil, slotTag: slot)
        #expect(result.slotTag == slot)
        #expect(result.locationTag == nil)
        #expect(ScanResult(cardUID: "04AA", tagData: nil, format: nil).slotTag == nil)
    }
}
