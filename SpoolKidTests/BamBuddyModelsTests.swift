//
//  BamBuddyModelsTests.swift
//  SpoolKidTests
//
//  Decoding BamBuddy's answers (shapes from BamBuddy 1.3.2's schemas), slot
//  enumeration and naming, and the minimum-version gate.
//

import Foundation
import Testing
@testable import SpoolKid

struct BamBuddyModelsTests {
    /// A trimmed `GET /api/v1/printers/{id}/status`: two AMS units, an AMS HT
    /// and one external holder, with fields SpoolKid ignores left in.
    static let statusJSON = """
    {
      "connected": true, "state": "IDLE", "progress": 0, "ams_exists": true,
      "ams": [
        {"id": 1, "humidity": 3, "is_ams_ht": false, "tray": [
          {"id": 0, "tray_type": "", "state": 9, "remain": 0},
          {"id": 1, "tray_type": "PETG", "tray_color": "000000FF", "state": 11, "remain": 80}
        ]},
        {"id": 0, "is_ams_ht": false, "tray": [
          {"id": 1, "tray_type": "PLA", "tray_sub_brands": "PLA Basic", "tray_color": "ff6a13ff", "state": 11},
          {"id": 0, "tray_type": "PLA", "tray_color": "FFFFFFFF", "tag_uid": "0000000000000000", "state": 10, "exists": true}
        ]},
        {"id": 128, "is_ams_ht": true, "tray": [{"id": 0, "tray_type": "PA-CF", "tray_color": "333333FF"}]}
      ],
      "vt_tray": [{"id": 254, "tray_type": "TPU", "tray_color": "00FF00FF", "remain": 0}]
    }
    """

    private func status() throws -> BamBuddyPrinterStatus {
        try JSONDecoder().decode(BamBuddyPrinterStatus.self, from: Data(Self.statusJSON.utf8))
    }

    @Test func decodesTheStatusShape() throws {
        let status = try status()
        #expect(status.connected)
        #expect(status.ams.count == 3)
        #expect(status.ams.first { $0.id == 128 }?.isAmsHt == true)
        #expect(status.vtTray.map(\.id) == [254])
    }

    @Test func missingListsDecodeAsEmpty() throws {
        let status = try JSONDecoder().decode(BamBuddyPrinterStatus.self, from: Data(#"{"connected": false}"#.utf8))
        #expect(!status.connected)
        #expect(status.ams.isEmpty && status.vtTray.isEmpty)
    }

    @Test func slotsComeInUnitThenTrayOrderWithExternalLast() throws {
        let slots = try status().slots(printerId: 7)
        #expect(slots.map { "\($0.amsId)/\($0.trayId)" } == ["0/0", "0/1", "1/0", "1/1", "128/0", "255/0"])
        #expect(slots.allSatisfy { $0.printerId == 7 })
    }

    @Test func trayAtSlotFindsAMSAndExternalTrays() throws {
        let status = try status()
        #expect(status.tray(at: BambuSlot(printerId: 1, amsId: 0, trayId: 1))?.materialLabel == "PLA Basic")
        #expect(status.tray(at: BambuSlot(printerId: 1, amsId: 255, trayId: 0))?.material == "TPU")
        #expect(status.tray(at: BambuSlot(printerId: 1, amsId: 255, trayId: 1)) == nil)
        #expect(status.tray(at: BambuSlot(printerId: 1, amsId: 5, trayId: 0)) == nil)
    }

    @Test func emptyTrayHasNoMaterialAndColourIsNormalised() throws {
        let status = try status()
        let empty = status.tray(at: BambuSlot(printerId: 1, amsId: 1, trayId: 0))
        #expect(empty?.material == nil)
        #expect(empty?.materialLabel == nil)
        #expect(status.tray(at: BambuSlot(printerId: 1, amsId: 0, trayId: 1))?.colorHex == "FF6A13")
    }

    @Test func slotNames() {
        #expect(BambuSlot(printerId: 1, amsId: 0, trayId: 1).displayName() == "AMS 1 · Slot 2")
        #expect(BambuSlot(printerId: 1, amsId: 3, trayId: 3).displayName() == "AMS 4 · Slot 4")
        #expect(BambuSlot(printerId: 1, amsId: 129, trayId: 0).displayName() == "AMS HT 2")
        #expect(BambuSlot(printerId: 1, amsId: 32, trayId: 4).displayName() == "AMS 3H · Slot 5")
        #expect(BambuSlot(printerId: 1, amsId: 255, trayId: 0).displayName() == "External")
        #expect(BambuSlot(printerId: 1, amsId: 255, trayId: 0).displayName(numberExternal: true) == "External 1")
        #expect(BambuSlot(printerId: 1, amsId: 255, trayId: 1).displayName() == "External 2")
    }

    @Test func externalIndexMapsVirtualTrayIds() {
        #expect(BambuSlot.externalIndex(vtTrayId: 254) == 0)
        #expect(BambuSlot.externalIndex(vtTrayId: 255) == 1)
        #expect(BambuSlot.externalIndex(vtTrayId: 0) == nil)
    }

    @Test func slotRoundTripsThroughJSON() throws {
        let slot = BambuSlot(printerId: 2, amsId: 255, trayId: 1)
        let decoded = try JSONDecoder().decode(BambuSlot.self, from: JSONEncoder().encode(slot))
        #expect(decoded == slot)
    }

    @Test func printerDecodesWithDefaults() throws {
        let json = #"[{"id": 1, "name": "P1S", "serial_number": "01P00A", "model": "P1S", "is_active": true}, {"id": 2, "name": "A1"}]"#
        let printers = try JSONDecoder().decode([BamBuddyPrinter].self, from: Data(json.utf8))
        #expect(printers.map(\.name) == ["P1S", "A1"])
        #expect(printers[1].isActive && printers[1].model == nil)
    }

    @Test(arguments: [
        ("1.3.0", true), ("1.3.2", true), ("v1.4", true), ("2.0.0", true), ("1.3", true),
        ("1.2.5.7", false), ("0.2.4b3", false), ("", false), ("garbage", false)
    ])
    func minimumVersion(version: String, passes: Bool) {
        #expect(BamBuddyVersion.isAtLeast(version) == passes)
    }

    @Test func printerKindDefaultsToU1() {
        let defaults = UserDefaults(suiteName: UUID().uuidString)!
        #expect(PrinterKind.stored(in: defaults) == .snapmakerU1)
        defaults.set("bambuddy", forKey: AppConfig.printerKindKey)
        #expect(PrinterKind.stored(in: defaults) == .bambuddy)
        defaults.set("nonsense", forKey: AppConfig.printerKindKey)
        #expect(PrinterKind.stored(in: defaults) == .snapmakerU1)
    }
}
