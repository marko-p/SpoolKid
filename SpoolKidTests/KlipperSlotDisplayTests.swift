//
//  KlipperSlotDisplayTests.swift
//  SpoolKidTests
//
//  What a Klipper printer's heads and gates show, and the Assign popup's line.
//

import Foundation
import Testing
@testable import SpoolKid

@MainActor
@Suite struct KlipperSlotDisplayTests {
    private func spool(_ id: Int, _ name: String = "Matte Black", color: String = "101010") -> Spool {
        Spool(id: id, filament: Filament(id: id + 60, name: name, material: "PLA", vendor: Vendor(id: 1, name: "Acme"), colorHex: color),
              statusId: nil, externalId: nil, purchaseDate: nil)
    }

    @Test func toolsCountFromZero() {
        let head = ToolheadDisplay.make(
            klipper: KlipperSlot(id: .tool(0), spoolID: 4), spool: spool(4),
            extruder: ExtruderState(temperature: 214, target: 215), isInUse: true, isMultiHead: true, printing: true)
        #expect(head.number == 0)
        #expect(head.filamentLabel == "PLA")
        #expect(head.brand == "Acme")
        #expect(head.activity == .printing)
        #expect(head.temperatureText == "214 / 215 °C")
        #expect(head.glow == .full)
        #expect(head.accessibilityLabel.hasPrefix("T0"))
    }

    @Test func aSpoolTheLibraryDoesNotListKeepsItsNumber() {
        let head = ToolheadDisplay.make(
            klipper: KlipperSlot(id: .active, spoolID: 12), spool: nil, extruder: nil, isInUse: true, isMultiHead: false, printing: false)
        #expect(head.filamentLabel == "#12")
        #expect(head.emptyText == nil)
        #expect(head.notes.count == 1)
    }

    @Test func anEmptyHeadSaysSo() {
        let head = ToolheadDisplay.make(
            klipper: KlipperSlot(id: .tool(1)), spool: nil, extruder: nil, isInUse: false, isMultiHead: true, printing: false)
        #expect(head.filamentLabel == nil)
        #expect(head.emptyText != nil)
        #expect(head.activity == nil)
    }

    @Test func gateCaptions() {
        #expect(KlipperSlotText.caption(KlipperSlot(id: .gate(0), material: "PETG", fill: .ready), spool: nil) == "PETG")
        #expect(KlipperSlotText.caption(KlipperSlot(id: .gate(0), spoolID: 4, material: "PETG", fill: .ready), spool: spool(4)) == "PLA")
        #expect(KlipperSlotText.caption(KlipperSlot(id: .gate(0), spoolID: 4, fill: .ready), spool: nil) == "#4")
        // Loaded and Empty say more than the material.
        #expect(KlipperSlotText.caption(KlipperSlot(id: .gate(0), material: "PLA", fill: .loaded), spool: nil) == "Loaded")
        #expect(KlipperSlotText.caption(KlipperSlot(id: .gate(0), material: "PLA", fill: .empty), spool: nil) == "Empty")
        #expect(KlipperSlotText.caption(KlipperSlot(id: .gate(0), fill: .unknown), spool: nil) == "Unknown")
        #expect(KlipperSlotText.caption(KlipperSlot(id: .gate(0), fill: .ready), spool: nil) == "Ready")
    }

    @Test func theLibraryColorComesFirst() {
        let slot = KlipperSlot(id: .gate(0), spoolID: 4, colorHex: "FF0000")
        #expect(KlipperSlotText.colors(slot, spool: spool(4)).primaryHex == "101010")
        #expect(KlipperSlotText.colors(slot, spool: nil).primaryHex == "FF0000")
    }

    private func line(_ spool: Spool, _ slot: KlipperSlot, _ targets: [KlipperSlot], sendsID: Bool = true, spools: [Spool] = []) -> String {
        KlipperSlotText.assignLine(spool: spool, slot: slot, targets: targets, spools: spools, sendsSpoolID: sendsID)
    }

    @Test func thePopupLine() {
        let empty = KlipperSlot(id: .gate(1))
        let held = KlipperSlot(id: .gate(0), spoolID: 4)
        #expect(line(spool(4), empty, [empty]) == "Acme Matte Black")
        #expect(line(spool(4), empty, [held, empty]) == "Now in Gate 0; it moves here.")
        #expect(line(spool(5), held, [held, empty], spools: [spool(4, "Red")]) == "Replaces Acme Red.")
        #expect(line(spool(5), held, [held, empty]) == "Replaces spool #4.")
    }

    @Test func thePopupSaysWhenOnlyTheFilamentIsSent() {
        let empty = KlipperSlot(id: .gate(1))
        let text = line(spool(4), empty, [empty], sendsID: false)
        #expect(text.hasPrefix("Acme Matte Black\n"))
        #expect(text.contains("material and color"))
    }

    /// Another Spoolman's number can be the same as one of this Library's.
    @Test func anotherSpoolmansNumbersNameNoLibrarySpool() {
        let held = KlipperSlot(id: .gate(0), spoolID: 4)
        let other = KlipperSlot(id: .gate(1), spoolID: 5)
        let text = line(spool(5), held, [held, other], sendsID: false, spools: [spool(4, "Red")])
        #expect(text.hasPrefix("Replaces spool #4.\n"))
    }

    @Test func aSingleHeadIsNotCalledActive() {
        let head = ToolheadDisplay.make(
            klipper: KlipperSlot(id: .active, spoolID: 4), spool: spool(4), extruder: nil, isInUse: true, isMultiHead: false, printing: false)
        #expect(head.activity == nil)
        #expect(!head.isActive)
    }
}
