//
//  SlotTagResolutionTests.swift
//  SpoolKidTests
//
//  Purpose: A slot tag is matched to a saved printer by serial number alone.
//

import Foundation
import Testing
@testable import SpoolKid

struct SlotTagResolutionTests {
    private func printer(_ name: String, serial: String?) -> SavedPrinter {
        SavedPrinter(
            id: UUID(), name: name, address: "https://\(name).test", model: .bambuLab,
            aceFirstSide: .left, aceFillOrder: .acrossFirst,
            bambuddy: serial.map { BambuddyLink(printerID: 1, serial: $0, modelName: nil) }
        )
    }

    private func payload(_ serial: String) -> SlotTagPayload {
        SlotTagPayload(serial: serial, slot: BambuSlot(ams: 0, tray: 1), name: "AMS 1 · Slot 2")
    }

    @Test func selectedPrinterOwnsTheSlot() {
        let a = printer("A", serial: "01P00A")
        let b = printer("B", serial: "01P00B")
        #expect(SlotTagResolution.resolve(payload: payload("01P00A"), printers: [a, b], selectedID: a.id) == .selected(a))
    }

    @Test func anotherSavedPrinterIsOther() {
        let a = printer("A", serial: "01P00A")
        let b = printer("B", serial: "01P00B")
        #expect(SlotTagResolution.resolve(payload: payload("01P00B"), printers: [a, b], selectedID: a.id) == .other(b))
    }

    @Test func unknownSerialIsUnknown() {
        let a = printer("A", serial: "01P00A")
        #expect(SlotTagResolution.resolve(payload: payload("ZZZ"), printers: [a], selectedID: a.id) == .unknown)
    }

    @Test func serialCompareIgnoresCaseAndSurroundingSpace() {
        let a = printer("A", serial: "01p00a")
        #expect(SlotTagResolution.resolve(payload: payload(" 01P00A\n"), printers: [a], selectedID: a.id) == .selected(a))
    }

    @Test func aPrinterWithoutASerialNeverMatches() {
        let u1 = printer("U1", serial: nil)
        let blank = printer("Blank", serial: "")
        #expect(SlotTagResolution.resolve(payload: payload(""), printers: [u1, blank], selectedID: blank.id) == .unknown)
        #expect(SlotTagResolution.resolve(payload: payload("01P00A"), printers: [u1], selectedID: u1.id) == .unknown)
    }

    @Test func messagesForTheCasesThatCannotMount() {
        let b = printer("Shed", serial: "X")
        #expect(SlotTagResolution.other(b).message?.contains("Shed") == true)
        #expect(SlotTagResolution.unknown.message != nil)
        #expect(SlotTagResolution.selected(b).message == nil)
    }

    // MARK: - What a scanned slot tag does in a session

    @Test func anAvailableSelectedSlotMounts() {
        let a = printer("A", serial: "01P00A")
        let tag = payload("01P00A")
        #expect(SlotScanDecision.decide(payload: tag, printers: [a], selectedID: a.id, availability: .available) == .mount(tag))
    }

    @Test func anotherPrintersSlotIsRefusedWithItsMessage() {
        let a = printer("A", serial: "01P00A")
        let b = printer("B", serial: "01P00B")
        let decision = SlotScanDecision.decide(payload: payload("01P00B"), printers: [a, b], selectedID: a.id, availability: .available)
        #expect(decision == .refuse(SlotTagResolution.other(b).message ?? ""))
    }

    @Test func anUnknownPrinterIsRefused() {
        let a = printer("A", serial: "01P00A")
        let decision = SlotScanDecision.decide(payload: payload("ZZZ"), printers: [a], selectedID: a.id, availability: .available)
        #expect(decision == .refuse(SlotTagResolution.unknown.message ?? ""))
    }

    @Test func unavailableMountSaysWhy() {
        let a = printer("A", serial: "01P00A")
        let decision = SlotScanDecision.decide(payload: payload("01P00A"), printers: [a], selectedID: a.id, availability: .unavailable("BamBuddy isn't in Spoolman mode."))
        #expect(decision == .refuse("BamBuddy isn't in Spoolman mode."))
    }

    @Test func stillCheckingOrNoServiceAsksForAMoment() {
        let a = printer("A", serial: "01P00A")
        let checking = SlotScanDecision.decide(payload: payload("01P00A"), printers: [a], selectedID: a.id, availability: .checking)
        let none = SlotScanDecision.decide(payload: payload("01P00A"), printers: [a], selectedID: a.id, availability: nil)
        #expect(checking == .refuse(MountAvailability.checkingNote))
        #expect(none == checking)
    }
}
