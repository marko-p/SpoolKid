//
//  BambuAmsCardDisplayTests.swift
//  SpoolKidTests
//
//  Purpose: The AMS cards' display model and the Load wording.
//

import Foundation
import Testing
@testable import SpoolKid

struct BambuAmsCardDisplayTests {
    private func tray(_ id: Int, material: String? = nil, hex: String? = nil, sub: String? = nil, remain: Int? = nil) -> BamBuddyTray {
        BamBuddyTray(id: id, material: material, colorHex: hex, subBrand: sub, isLoaded: material != nil, remainPercent: remain)
    }

    private func status(units: [BamBuddyAmsUnit], external: BamBuddyTray? = nil, trayNow: Int? = nil, supportsDrying: Bool = true,
                        state: String? = nil, supportsDryingWhilePrinting: Bool = false) -> BamBuddyStatus {
        BamBuddyStatus(
            connected: true, state: state, progress: nil, remainingMinutes: nil, layer: nil, totalLayers: nil,
            jobName: nil, nozzle: nil, nozzleTarget: nil, bed: nil, bedTarget: nil, chamber: nil,
            firmwareVersion: nil, units: units, external: external,
            trayNow: trayNow, supportsDrying: supportsDrying, supportsDryingWhilePrinting: supportsDryingWhilePrinting)
    }

    private func ams(_ id: Int, ht: Bool = false, humidity: Int? = nil, type: Int? = 1, trays: [BamBuddyTray]? = nil) -> BamBuddyAmsUnit {
        BamBuddyAmsUnit(id: id, isHT: ht, humidity: humidity, temperature: nil, amsType: type, dryer: nil,
                        trays: trays ?? (0...3).map { tray($0) })
    }

    private func spool(_ id: Int, remaining: Double?) -> Spool {
        Spool(id: id, filament: Filament(id: 1, name: "Red", material: "PLA", vendor: nil, colorHex: "E53935"),
              remainingWeight: remaining, statusId: nil, externalId: nil, purchaseDate: nil)
    }

    @Test func cardsOrderAmsThenHTThenExternal() {
        let s = status(units: [ams(0), ams(128, ht: true, type: 4, trays: [tray(0)]), ams(1)])
        let cards = BambuAmsCardDisplay.cards(status: s, serial: "S", assignments: [], spools: [])
        #expect(cards.map(\.id) == ["S ams 0", "S ams 1", "S ams 128", "S external"])
        #expect(cards.map(\.title) == ["AMS 1", "AMS 2", "AMS HT 1", "External"])
    }

    @Test func loadedSlotIsMarked() {
        let s = status(units: [ams(0, trays: [tray(0, material: "PLA"), tray(1, material: "PETG"), tray(2), tray(3)])], trayNow: 1)
        let slots = BambuAmsCardDisplay.cards(status: s, serial: "S", assignments: [], spools: [])[0].slots
        #expect(slots.map(\.isLoaded) == [false, true, false, false])
    }

    @Test func remainingPrefersLibraryWeightThenPercent() {
        let s = status(units: [ams(0, trays: [tray(0, material: "PLA", remain: 40), tray(1, material: "PLA", remain: 40), tray(2, material: "PLA"), tray(3)])])
        let a = [BamBuddySlotAssignment(printerId: 1, amsId: 0, trayId: 0, spoolmanSpoolId: 5)]
        let slots = BambuAmsCardDisplay.cards(status: s, serial: "S", assignments: a, spools: [spool(5, remaining: 640)])[0].slots
        #expect(slots[0].remaining == "640 g")
        #expect(slots[0].assignedSpoolID == 5)
        #expect(slots[1].remaining == "40 %")
        #expect(slots[2].remaining == nil)
    }

    @Test func emptySlotReadsEmpty() {
        let s = status(units: [ams(0)])
        let slot = BambuAmsCardDisplay.cards(status: s, serial: "S", assignments: [], spools: [])[0].slots[0]
        #expect(slot.isEmpty)
        #expect(slot.material == nil)
        #expect(slot.remaining == nil)
    }

    @Test func foldIdsArePerPrinterSerial() {
        let s = status(units: [ams(0)])
        let a = BambuAmsCardDisplay.cards(status: s, serial: "AAA", assignments: [], spools: [])
        let b = BambuAmsCardDisplay.cards(status: s, serial: "BBB", assignments: [], spools: [])
        #expect(a.map(\.id) == ["AAA ams 0", "AAA external"])
        #expect(Set(a.map(\.id)).isDisjoint(with: b.map(\.id)))
    }

    @Test func humidityAbsentWhenNotReported() {
        let s = status(units: [ams(0), ams(1, humidity: 23)])
        let cards = BambuAmsCardDisplay.cards(status: s, serial: "S", assignments: [], spools: [])
        #expect(cards[0].humidity == nil)
        #expect(cards[1].humidity == "23 %")
    }

    @Test func dryingNeedsThePrinterAndTheUnit() {
        let units = [ams(0, type: 1), ams(1, type: 4)]
        let on = BambuAmsCardDisplay.cards(status: status(units: units), serial: "S", assignments: [], spools: [])
        #expect(on.map(\.canDry) == [false, true, false])
        let off = BambuAmsCardDisplay.cards(status: status(units: units, supportsDrying: false), serial: "S", assignments: [], spools: [])
        #expect(off.map(\.canDry) == [false, false, false])
    }

    @Test func cardsCarryTheirUnitIDAndExternalHasNone() {
        let s = status(units: [ams(0), ams(128, ht: true, type: 4, trays: [tray(0)])])
        let cards = BambuAmsCardDisplay.cards(status: s, serial: "S", assignments: [], spools: [])
        #expect(cards.map(\.unitID) == [0, 128, nil])
    }

    @Test func loadTitleNamesFilamentAndSlot() {
        let s = status(units: [ams(0, trays: [tray(0), tray(1), tray(2, material: "PLA", hex: "E53935"), tray(3)])])
        #expect(BambuLoadText.confirmTitle(slot: BambuSlot(ams: 0, tray: 2), status: s) == "Load PLA Red from AMS 1 · Slot 3?")
    }

    @Test func unloadFirstOnlyWhenAnotherSlotIsLoaded() {
        let trays = [tray(0, material: "PLA", hex: "000000"), tray(1, material: "PETG", hex: "E53935"), tray(2), tray(3)]
        let other = status(units: [ams(0, trays: trays)], trayNow: 0)
        #expect(BambuLoadText.unloadFirstLine(status: other, loading: BambuSlot(ams: 0, tray: 1)) == "PLA Black is unloaded first.")
        #expect(BambuLoadText.unloadFirstLine(status: other, loading: BambuSlot(ams: 0, tray: 0)) == nil)
        let none = status(units: [ams(0, trays: trays)], trayNow: 255)
        #expect(BambuLoadText.unloadFirstLine(status: none, loading: BambuSlot(ams: 0, tray: 1)) == nil)
    }

    @Test func removeSpoolNeedsAFilledSlotAndAnAssignment() {
        #expect(BambuSlotActions.offersRemove(isFilled: true, hasAssignment: true))
        #expect(!BambuSlotActions.offersRemove(isFilled: false, hasAssignment: true))
        #expect(!BambuSlotActions.offersRemove(isFilled: true, hasAssignment: false))
    }

    @Test func dryerDefaultsAre45And4() {
        #expect(BambuDryerPlan.defaultTemp == 45)
        #expect(BambuDryerPlan.defaultHours == 4)
    }

    @Test func tempsStepBy5From45To85() {
        #expect(BambuDryerPlan.temps == [45, 50, 55, 60, 65, 70, 75, 80, 85])
    }

    @Test func startBlockedWhilePrintingWithoutSupport() {
        let printing = status(units: [], state: "RUNNING", supportsDryingWhilePrinting: false)
        #expect(BambuDryerPlan.startBlockedReason(status: printing) != nil)
        let idle = status(units: [], state: "IDLE", supportsDryingWhilePrinting: false)
        #expect(BambuDryerPlan.startBlockedReason(status: idle) == nil)
    }

    @Test func startAllowedWhilePrintingWithSupport() {
        let printing = status(units: [], state: "RUNNING", supportsDryingWhilePrinting: true)
        #expect(BambuDryerPlan.startBlockedReason(status: printing) == nil)
    }
}
