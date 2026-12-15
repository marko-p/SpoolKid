//
//  BamBuddyModelsTests.swift
//  SpoolKidTests
//
//  Purpose: BamBuddy's replies decode from the recorded fixtures. A malformed
//  unit is dropped rather than failing the whole status, and slot names follow
//  the printer's own numbering (HT units and the external holder included).
//

import Foundation
import Testing
@testable import SpoolKid

struct BamBuddyModelsTests {
    private func decode<T: Decodable>(_ type: T.Type, _ json: String) throws -> T {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(T.self, from: Data(json.utf8))
    }

    @Test func decodesIdleStatus() throws {
        let status = try decode(BamBuddyStatus.self, BamBuddyFixtures.statusIdle)

        #expect(status.connected)
        #expect(status.state == "IDLE")
        #expect(status.units.count == 1)

        let trays = try #require(status.units.first).trays
        #expect(trays.count == 4)
        #expect(trays[0].material == "PLA")
        #expect(trays[0].colorHex == "F95959FF")
        #expect(trays[0].subBrand == "PLA Basic")
        #expect(trays[0].isLoaded)
        #expect(trays[1].material == "PETG")
        #expect(trays[1].colorHex == "2850E0FF")
        #expect(trays[1].isLoaded)
        #expect(trays[2].isLoaded == false)
        #expect(trays[3].isLoaded == false)
        #expect(status.external?.material == nil)
        #expect(status.external?.isLoaded == false)
    }

    @Test func decodesPrintingStatus() throws {
        let status = try decode(BamBuddyStatus.self, BamBuddyFixtures.statusPrinting)

        #expect(status.state == "RUNNING")
        #expect(status.progress == 1.0)
        #expect(status.remainingMinutes == 198)
        #expect(status.layer == 2)
        #expect(status.totalLayers == 200)
        #expect(status.jobName == "Fake Benchy")
        #expect(status.nozzle == 220.0)
        #expect(status.nozzleTarget == 220.0)
        #expect(status.bedTarget == 55.0)
    }

    @Test func decodesOddStatus() throws {
        let status = try decode(BamBuddyStatus.self, BamBuddyFixtures.statusOdd)

        #expect(status.units.count == 2)
        #expect(status.units[0].humidity == nil)
        #expect(status.units[0].trays[1].material == nil)
        #expect(status.units[0].trays[1].isLoaded == false)
        #expect(status.units[0].trays[2].material == nil)
        #expect(status.units[0].trays[2].isLoaded == false)
        #expect(status.units[1].isHT)
        #expect(status.units[1].trays.count == 1)
        #expect(status.external == nil)
        #expect(status.nozzle == nil)
        #expect(status.bed == nil)
        #expect(status.chamber == nil)
    }

    @Test func dropsAMalformedUnitWithoutLosingTheStatus() throws {
        let json = """
        {"connected": true, "state": "IDLE", "ams": [
            {"id": "not-a-number", "tray": []},
            {"id": 0, "is_ams_ht": false, "tray": [{"id": 0, "tray_type": "PLA", "exists": true}]}
        ]}
        """

        let status = try decode(BamBuddyStatus.self, json)

        #expect(status.connected)
        #expect(status.units.map(\.id) == [0])
        #expect(status.units.first?.trays.first?.material == "PLA")
    }

    @Test func looksUpTheTrayForASlot() throws {
        let status = try decode(BamBuddyStatus.self, BamBuddyFixtures.statusIdle)

        #expect(status.tray(at: BambuSlot(ams: 0, tray: 1))?.material == "PETG")
        #expect(status.tray(at: BambuSlot(ams: 0, tray: 9)) == nil)
        #expect(status.tray(at: .external) == status.external)
    }

    @Test func slotNames() throws {
        let odd = try decode(BamBuddyStatus.self, BamBuddyFixtures.statusOdd)
        #expect(BambuSlot(ams: 0, tray: 2).name(in: odd.units) == "AMS 1 · Slot 3")
        #expect(BambuSlot.external.name(in: odd.units) == "External")
        #expect(BambuSlot(ams: 128, tray: 0).name(in: odd.units) == "AMS HT 1")

        let units = [
            BamBuddyAmsUnit(id: 0, isHT: false, humidity: nil, temperature: nil, amsType: 1, dryer: nil, trays: []),
            BamBuddyAmsUnit(id: 128, isHT: true, humidity: nil, temperature: nil, amsType: 4, dryer: nil, trays: []),
            BamBuddyAmsUnit(id: 1, isHT: false, humidity: nil, temperature: nil, amsType: 1, dryer: nil, trays: [])
        ]
        #expect(BambuSlot(ams: 1, tray: 0).name(in: units) == "AMS 2 · Slot 1")
    }

    @Test func decodesSpoolAndAssignments() throws {
        let spool = try decode(BamBuddySpool.self, BamBuddyFixtures.spool)
        #expect(spool.id == 48)
        #expect(spool.material == "PLA")
        #expect(spool.rgba == "33CC66FF")
        #expect(spool.createdAt == ISO8601DateFormatter().date(from: "2026-12-11T00:30:16Z"))

        let none = try decode([BamBuddySlotAssignment].self, BamBuddyFixtures.assignments)
        #expect(none.isEmpty)

        let one = try #require(try decode([BamBuddySlotAssignment].self, BamBuddyFixtures.assignmentOne).first)
        #expect(one.printerId == 2)
        #expect(one.amsId == 0)
        #expect(one.trayId == 1)
        #expect(one.spoolmanSpoolId == 48)
    }

    @Test func decodesPrintersAndSpoolmanStatus() throws {
        let printers = try decode([BamBuddyPrinterSummary].self, BamBuddyFixtures.printers)
        let printer = try #require(printers.first)
        #expect(printer.id == 2)
        #expect(printer.name == "FakeX1C")
        #expect(printer.serialNumber == "00M00A391800001")
        #expect(printer.model == "X1C")
        #expect(printer.isActive)

        let spoolman = try decode(BamBuddySpoolmanStatus.self, BamBuddyFixtures.spoolmanStatus)
        #expect(spoolman.enabled)
        #expect(spoolman.connected)
    }

    private func unit(id: Int) -> BamBuddyAmsUnit {
        BamBuddyAmsUnit(id: id, isHT: false, humidity: nil, temperature: nil, amsType: 1, dryer: nil, trays: [])
    }

    private func htUnit(id: Int) -> BamBuddyAmsUnit {
        BamBuddyAmsUnit(id: id, isHT: true, humidity: nil, temperature: nil, amsType: 4, dryer: nil, trays: [])
    }

    @Test func trayIDEncoding() {
        let units = [unit(id: 0), unit(id: 1), htUnit(id: 128)]
        #expect(BambuSlot(ams: 1, tray: 2).trayID(in: units) == 6)
        #expect(BambuSlot(ams: 128, tray: 0).trayID(in: units) == 128)
        #expect(BambuSlot.external.trayID(in: units) == 254)
    }

    @Test func loadedSlotFromTrayNow() {
        let units = [unit(id: 0), htUnit(id: 128)]
        #expect(BambuSlot.loaded(trayNow: 3, units: units) == BambuSlot(ams: 0, tray: 3))
        #expect(BambuSlot.loaded(trayNow: 128, units: units) == BambuSlot(ams: 128, tray: 0))
        #expect(BambuSlot.loaded(trayNow: 254, units: units) == .external)
        #expect(BambuSlot.loaded(trayNow: 255, units: units) == nil)
        #expect(BambuSlot.loaded(trayNow: nil, units: units) == nil)
    }

    @Test func rereadSlotsSkipExternalAndEmpty() throws {
        let status = try decode(BamBuddyStatus.self, BamBuddyFixtures.statusAms2ProWithHT)
        #expect(status.rereadSlots() == [BambuSlot(ams: 0, tray: 0), BambuSlot(ams: 0, tray: 1), BambuSlot(ams: 128, tray: 0)])
    }

    @Test func decodesTrayNowAndDryingSupport() throws {
        let status = try decode(BamBuddyStatus.self, BamBuddyFixtures.statusAms2ProWithHT)
        #expect(status.trayNow == 255)
        #expect(status.loadedSlot == nil)
        #expect(status.supportsDrying == false)
        #expect(status.supportsDryingWhilePrinting == false)
    }

    @Test func newStatusFieldsDecodeLeniently() throws {
        let absent = try decode(BamBuddyStatus.self, #"{"connected": true, "state": "IDLE"}"#)
        #expect(absent.trayNow == nil)
        #expect(absent.supportsDrying == false)
        #expect(absent.supportsDryingWhilePrinting == false)

        let nulls = try decode(BamBuddyStatus.self, #"{"connected": true, "tray_now": null, "supports_drying": null, "supports_drying_while_printing": null}"#)
        #expect(nulls.trayNow == nil)
        #expect(nulls.supportsDrying == false)
        #expect(nulls.supportsDryingWhilePrinting == false)

        let wrongType = try decode(BamBuddyStatus.self, #"{"connected": true, "tray_now": "three", "supports_drying": "yes", "supports_drying_while_printing": 1}"#)
        #expect(wrongType.trayNow == nil)
        #expect(wrongType.supportsDrying == false)
        #expect(wrongType.supportsDryingWhilePrinting == false)
    }

    @Test func isPrintingCoversTheActiveJobStates() throws {
        for state in ["RUNNING", "PAUSE", "PREPARE", "SLICING"] {
            let status = try decode(BamBuddyStatus.self, #"{"connected": true, "state": "\#(state)"}"#)
            #expect(status.isPrinting, "\(state) is an active job")
        }
        for state in ["IDLE", "FINISH", "FAILED"] {
            let status = try decode(BamBuddyStatus.self, #"{"connected": true, "state": "\#(state)"}"#)
            #expect(status.isPrinting == false, "\(state) is not an active job")
        }
        let unknown = try decode(BamBuddyStatus.self, #"{"connected": false}"#)
        #expect(unknown.isPrinting == false)
    }

    @Test func humidityIsAPercent() throws {
        let status = try decode(BamBuddyStatus.self, BamBuddyFixtures.statusAms2ProWithHT)
        #expect(status.units.map(\.humidity) == [23, 33])

        let idle = try decode(BamBuddyStatus.self, BamBuddyFixtures.statusIdle)
        #expect(idle.units[0].humidity == nil)
    }

    @Test func decodesUnitKindAndDryer() throws {
        let status = try decode(BamBuddyStatus.self, BamBuddyFixtures.statusAms2ProWithHT)
        let regular = try #require(status.units.first)
        let ht = try #require(status.units.last)
        #expect(regular.amsType == 1)
        #expect(regular.canDry == false)
        #expect(regular.dryer == BambuDryer(isDrying: false, targetC: 0, minutesLeft: nil))
        #expect(ht.amsType == 4)
        #expect(ht.canDry)
    }

    @Test func dryerReadsDryingStateAndTimeLeft() throws {
        let drying = try decode(BamBuddyAmsUnit.self, #"{"id": 128, "is_ams_ht": true, "ams_type": 4, "dry_status": 2, "dry_time": 95, "dry_target_temp": 45, "tray": []}"#)
        #expect(drying.dryer == BambuDryer(isDrying: true, targetC: 45, minutesLeft: 95))

        let finished = try decode(BamBuddyAmsUnit.self, #"{"id": 0, "ams_type": 1, "dry_status": 0, "dry_time": 0, "tray": []}"#)
        #expect(finished.dryer == BambuDryer(isDrying: false, targetC: nil, minutesLeft: nil))

        let noDryer = try decode(BamBuddyAmsUnit.self, #"{"id": 0, "tray": []}"#)
        #expect(noDryer.dryer == nil)
        #expect(noDryer.canDry == false)
    }

    @Test func trayRemainPercentIsNilWhenNegativeOrAbsent() throws {
        let known = try decode(BamBuddyTray.self, #"{"id": 0, "tray_type": "PLA", "exists": true, "remain": 42}"#)
        #expect(known.remainPercent == 42)

        let unknown = try decode(BamBuddyTray.self, #"{"id": 0, "tray_type": "PLA", "exists": true, "remain": -1}"#)
        #expect(unknown.remainPercent == nil)

        let absent = try decode(BamBuddyTray.self, #"{"id": 0, "tray_type": "PLA", "exists": true}"#)
        #expect(absent.remainPercent == nil)
    }
}
