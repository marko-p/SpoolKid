//
//  MountConfirmationLineTests.swift
//  SpoolKidTests
//
//  Purpose: The one line of the Mount popup: where the spool is now, or what the
//  slot already holds.
//

import Foundation
import Testing
@testable import SpoolKid

struct MountConfirmationLineTests {
    private func tray(_ id: Int, material: String? = nil) -> BamBuddyTray {
        BamBuddyTray(id: id, material: material, colorHex: nil, subBrand: nil, isLoaded: material != nil, remainPercent: nil)
    }

    private func status(loaded: [Int: String] = [:], external: String? = nil) -> BamBuddyStatus {
        let trays = (0...3).map { tray($0, material: loaded[$0]) }
        return BamBuddyStatus(
            connected: true, state: nil, progress: nil, remainingMinutes: nil, layer: nil, totalLayers: nil,
            jobName: nil, nozzle: nil, nozzleTarget: nil, bed: nil, bedTarget: nil, chamber: nil,
            firmwareVersion: nil,
            units: [BamBuddyAmsUnit(id: 0, isHT: false, humidity: nil, temperature: nil, amsType: 1, dryer: nil, trays: trays)],
            external: external.map { tray(0, material: $0) },
            trayNow: nil, supportsDrying: false, supportsDryingWhilePrinting: false
        )
    }

    private func assignment(printer: Int = 1, ams: Int, tray: Int, spool: Int) -> BamBuddySlotAssignment {
        BamBuddySlotAssignment(printerId: printer, amsId: ams, trayId: tray, spoolmanSpoolId: spool)
    }

    @Test func aSpoolAssignedElsewhereOnThisPrinterMoves() {
        let line = MountConfirmationLine.line(
            spoolID: 7, slot: BambuSlot(ams: 0, tray: 2), status: status(loaded: [2: "PLA"]),
            assignments: [assignment(ams: 0, tray: 0, spool: 7)], printerID: 1)
        #expect(line == "Now in AMS 1 · Slot 1; it moves here.")
    }

    @Test func theExternalHolderIsNamedExternal() {
        let line = MountConfirmationLine.line(
            spoolID: 7, slot: BambuSlot(ams: 0, tray: 2), status: status(),
            assignments: [assignment(ams: 255, tray: 0, spool: 7)], printerID: 1)
        #expect(line == "Now in External; it moves here.")
    }

    @Test func aLoadedSlotIsReplaced() {
        let line = MountConfirmationLine.line(
            spoolID: 7, slot: BambuSlot(ams: 0, tray: 2), status: status(loaded: [2: "PETG"]),
            assignments: [], printerID: 1)
        #expect(line == "Holds PETG now; it will be replaced.")
    }

    @Test func anEmptySlotHasNoLine() {
        let line = MountConfirmationLine.line(
            spoolID: 7, slot: BambuSlot(ams: 0, tray: 2), status: status(), assignments: [], printerID: 1)
        #expect(line == nil)
    }

    @Test func anotherPrintersAssignmentDoesNotCount() {
        let line = MountConfirmationLine.line(
            spoolID: 7, slot: BambuSlot(ams: 0, tray: 2), status: status(), 
            assignments: [assignment(printer: 2, ams: 0, tray: 0, spool: 7)], printerID: 1)
        #expect(line == nil)
    }

    @Test func theSameSlotIsNotMovingAnywhere() {
        let line = MountConfirmationLine.line(
            spoolID: 7, slot: BambuSlot(ams: 0, tray: 2), status: status(),
            assignments: [assignment(ams: 0, tray: 2, spool: 7)], printerID: 1)
        #expect(line == nil)
    }
}
