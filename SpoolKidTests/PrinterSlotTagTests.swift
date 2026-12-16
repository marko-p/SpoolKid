//
//  PrinterSlotTagTests.swift
//  SpoolKidTests
//
//  Printer slot tags (issue #1): a location tag carrying a BamBuddy slot,
//  the guided session mounting into a slot, and the Printer tab's kind gating.
//

import Foundation
import Testing
@testable import SpoolKid

struct PrinterSlotTagTests {
    private let slot = BambuSlot(printerId: 3, amsId: 1, trayId: 2)
    private let mime = LocationTagPayload.mimeType

    @Test func aSlotTagRoundTrips() throws {
        let payload = LocationTagPayload.printerSlot(slot, name: "P1S AMS 2 · Slot 3")
        let data = try #require(payload.encoded())
        let decoded = try #require(LocationTagPayload.decode(payload: data, mimeType: mime))
        #expect(decoded == payload)
        #expect(decoded.slot == slot)
        #expect(payload.textRecordString == "SpoolKid printer slot: P1S AMS 2 · Slot 3")
    }

    @Test func aPlainLocationTagHasNoSlot() throws {
        let payload = LocationTagPayload(uuid: UUID(), name: "Shelf A")
        let data = try #require(payload.encoded())
        #expect(!String(decoding: data, as: UTF8.self).contains("slot"))
        #expect(LocationTagPayload.decode(payload: data, mimeType: mime)?.slot == nil)
    }

    @Test func aSlotTagStaysReadableAsALocationByOlderDecoders() throws {
        // Same protocol and version, so an older SpoolKid still refuses it as
        // a spool tag; it only ignores the extra key.
        let data = try #require(LocationTagPayload.printerSlot(slot, name: "AMS 2 · Slot 3").encoded())
        let object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(object["protocol"] as? String == LocationTagPayload.protocolName)
        #expect(object["version"] as? Int == 1)
        #expect(object["name"] as? String == "AMS 2 · Slot 3")
    }

    @Test(arguments: [
        #"{"protocol":"spoolkid-location","version":1,"id":"534B4242-0003-4001-8002-000000000003","name":"X","slot":"AMS1"}"#,
        #"{"protocol":"spoolkid-location","version":1,"id":"534B4242-0003-4001-8002-000000000003","name":"X","slot":{"ams_id":1,"tray_id":2}}"#,
        #"{"protocol":"spoolkid-location","version":1,"id":"534B4242-0003-4001-8002-000000000003","name":"X","slot":{"printer_id":0,"ams_id":1,"tray_id":2}}"#,
        #"{"protocol":"spoolkid-location","version":1,"id":"534B4242-0003-4001-8002-000000000003","name":"X","slot":{"printer_id":3,"ams_id":-1,"tray_id":2}}"#
    ])
    func aBadSlotIsRefused(json: String) {
        #expect(LocationTagPayload.decode(payload: Data(json.utf8), mimeType: mime) == nil)
    }

    @Test func everyTagForOneSlotHasTheSameIdentity() {
        let a = LocationTagPayload.printerSlot(slot, name: "AMS 2 · Slot 3")
        let b = LocationTagPayload.printerSlot(slot, name: "P1S AMS 2 · Slot 3")
        let other = LocationTagPayload.printerSlot(BambuSlot(printerId: 3, amsId: 1, trayId: 3), name: "x")
        #expect(a.uuid == b.uuid)
        #expect(a.uuid != other.uuid)
        #expect(LocationTagPayload.printerSlot(BambuSlot(printerId: 1, amsId: 255, trayId: 1), name: "x").uuid
                != LocationTagPayload.printerSlot(BambuSlot(printerId: 2, amsId: 255, trayId: 1), name: "x").uuid)
    }

    // MARK: - Guided session

    @Test func aSlotCommitCarriesTheSlotAndThenClears() {
        var state = LocationAssignmentState()
        LocationAssignmentState.reduce(&state, .gotLocation(.init(name: "P1S AMS 2 · Slot 3", printerSlot: slot)))
        let effect = LocationAssignmentState.reduce(&state, .gotSpool(.init(id: 7, label: "PLA Orange")))
        #expect(effect == .commit(.init(spoolId: 7, spoolLabel: "PLA Orange", locationName: "P1S AMS 2 · Slot 3", printerSlot: slot)))
        #expect(state.statusLine.contains("Mounting"))

        LocationAssignmentState.reduce(&state, .assignmentSucceeded)
        // A slot holds one spool: unlike a shelf, it is not kept for the next.
        #expect(state.location == nil && state.spool == nil)
        #expect(state.assignments.last?.printerSlot == slot)
        #expect(state.statusLine.contains("Mounted PLA Orange"))
        #expect(LocationAssignmentState.reduce(&state, .gotSpool(.init(id: 8, label: "PETG"))) == .startLocationScan)
    }

    @Test func aFailedMountKeepsBothSlotsForARetry() {
        var state = LocationAssignmentState()
        LocationAssignmentState.reduce(&state, .gotSpool(.init(id: 7, label: "PLA Orange")))
        LocationAssignmentState.reduce(&state, .gotLocation(.init(name: "AMS 1 · Slot 1", printerSlot: slot)))
        LocationAssignmentState.reduce(&state, .assignmentFailed)
        #expect(state.spool?.id == 7 && state.location?.printerSlot == slot)
    }

    @Test func aShelfStaysStickyAsBefore() {
        var state = LocationAssignmentState()
        LocationAssignmentState.reduce(&state, .gotLocation(.init(name: "Shelf A")))
        LocationAssignmentState.reduce(&state, .gotSpool(.init(id: 7, label: "PLA Orange")))
        LocationAssignmentState.reduce(&state, .assignmentSucceeded)
        #expect(state.location?.name == "Shelf A")
        #expect(state.assignments.last?.printerSlot == nil)
    }

    // MARK: - Mount results

    @Test func mountProblemsAreReportedButSuccessIsQuiet() {
        func result(_ outcome: BamBuddyMountOutcome) -> SlotMount.Result {
            SlotMount.Result(outcome: outcome, slotName: "P1S AMS 1 · Slot 2")
        }
        #expect(result(.confirmed).problem == nil)
        #expect(result(.confirmed).didMount)
        #expect(result(.savedPrinterOffline).problem?.contains("offline") == true)
        #expect(result(.savedPrinterOffline).didMount)
        #expect(result(.savedNotConfirmed).problem?.contains("AMS 1 · Slot 2") == true)
        #expect(result(.failed("archived")).problem?.contains("archived") == true)
        #expect(!result(.failed("archived")).didMount)
    }
}

struct PrinterKindGatingTests {
    @Test func theTabFollowsTheChosenKind() {
        #expect(ContentView.printerConfigured(kind: .snapmakerU1, hasSnapmaker: true, bamBuddyAddress: ""))
        #expect(!ContentView.printerConfigured(kind: .snapmakerU1, hasSnapmaker: false, bamBuddyAddress: "http://10.0.0.6:8000"))
        #expect(ContentView.printerConfigured(kind: .bambuddy, hasSnapmaker: false, bamBuddyAddress: "http://10.0.0.6:8000"))
        #expect(!ContentView.printerConfigured(kind: .bambuddy, hasSnapmaker: true, bamBuddyAddress: ""))
    }

    @Test func u1ReadersAreOffWhileBamBuddyIsChosen() {
        let u1 = ContentView.readerAvailability(
            deviceReadsNFC: false, hasPrinter: true, plugin: nil, isOnline: false, kind: .snapmakerU1)
        let bambu = ContentView.readerAvailability(
            deviceReadsNFC: false, hasPrinter: true, plugin: nil, isOnline: false, kind: .bambuddy)
        #expect(u1.printerReadersConfigured)
        #expect(!bambu.printerReadersConfigured)
    }

    @Test func bamBuddyIsActiveOnlyWhenChosenAndSetUp() {
        let defaults = UserDefaults(suiteName: UUID().uuidString)!
        defaults.set("http://10.0.0.6:8000", forKey: AppConfig.bamBuddyURLKey)
        #expect(!BamBuddyService.isActive(defaults: defaults))
        defaults.set(PrinterKind.bambuddy.rawValue, forKey: AppConfig.printerKindKey)
        #expect(BamBuddyService.isActive(defaults: defaults))
        defaults.removeObject(forKey: AppConfig.bamBuddyURLKey)
        #expect(!BamBuddyService.isActive(defaults: defaults))
    }
}

struct WelcomeGuideBamBuddyTests {
    @Test func theGuideReportsBamBuddysConnection() {
        #expect(WelcomeGuideView.bamBuddyStatusText(.notConfigured) == nil)
        #expect(WelcomeGuideView.bamBuddyStatusText(.online)?.contains("Printer tab") == true)
        #expect(WelcomeGuideView.bamBuddyStatusText(.offline("BamBuddy has no printers yet.")) == "BamBuddy has no printers yet.")
    }
}
