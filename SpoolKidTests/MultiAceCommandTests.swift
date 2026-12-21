//
//  MultiAceCommandTests.swift
//  SpoolKidTests
//
//  Purpose: The multiACE G-code builders (`PrinterCommands` multiACE section):
//  exact command text, the dryer and auto-dry clamps, and that commands name
//  the 0-based place (`ACE=`) and slot the printer reports.
//

import Foundation
import Testing
@testable import SpoolKid

/// A minimal `ace` object: one connected unit at place 1 with four slots.
private func aceStatus() -> [String: Any] {
    let idle: [String: Any] = ["status": "stop", "target_temp": 0, "duration": 0, "remain_time": 0,
                               "state": "idle", "fault": ""]
    let slots: [[String: Any]] = (0..<4).map { index in
        ["index": index, "status": "ready", "sku": "SM30", "material": "PETG", "subtype": "", "rfid": 2,
         "brand": "AzureFilm", "color": [255, 255, 255], "uid": "048C1356C92A81", "tag_format": "anycubic",
         "ident_src": ""]
    }
    let unit: [String: Any] = [
        "idx": 1, "connected": true, "unit_present": true, "unit_name": "", "model": "ACE 2 Pro (ace2k)",
        "temp": 23.2, "humidity": 19.3, "caps": ["has_humidity": true, "has_dryer": true],
        "auto_dry": ["enabled": false, "rh_start": 45.0, "rh_end": 35.0, "temp": 50, "master": -1, "add_time": 60],
        "auto_dry_running": false, "dryer_status": idle, "slots": slots,
    ]
    let unused: [String: Any] = ["idx": 0, "connected": false, "unit_present": false, "unit_name": "",
                                 "model": "", "slots": [] as [[String: Any]]]
    return [
        "api_version": 1, "mode": "multi", "spool_mode": "spoolman", "spoolman_url": "http://192.168.1.20:7912",
        "spools": [String: Any](), "spool_binding": [String: Any](), "head_source": [String: Any](),
        "head_loading": [String: Any](), "swap_in_progress": false, "unload_all_active": false,
        "aces": [unused, unit],
    ]
}

@Suite struct MultiAceCommandTests {
    @Test func loadUnloadEject() {
        #expect(PrinterCommands.multiAceLoad(head: 2, ace: 1, slot: 2) == "ACE_LOAD_HEAD HEAD=2 ACE=1 SLOT=2")
        #expect(PrinterCommands.multiAceUnload(head: 0) == "ACE_UNLOAD_HEAD HEAD=0")
        #expect(PrinterCommands.multiAceEject(ace: 1, slot: 3) == "ACE_EJECT ACE=1 SLOT=3")
    }

    @Test func dryer() {
        #expect(PrinterCommands.multiAceDry(ace: 1, tempC: 40, minutes: 5, tempRange: 15...70)
                == "ACE_DRY ACE=1 TEMP=40 DURATION=5")
        #expect(PrinterCommands.multiAceDry(ace: 1, tempC: 90, minutes: 5000, tempRange: 15...70)
                == "ACE_DRY ACE=1 TEMP=70 DURATION=1440")
        #expect(PrinterCommands.multiAceDry(ace: 1, tempC: 0, minutes: 0, tempRange: 15...70)
                == "ACE_DRY ACE=1 TEMP=15 DURATION=1")
        #expect(PrinterCommands.multiAceDryStop(ace: 1) == "ACE_STOP_DRYING ACE=1")
    }

    @Test func autoDry() {
        #expect(PrinterCommands.multiAceAutoDry(ace: 1, enabled: true, rhStart: 45, rhEnd: 35, tempC: 50)
                == "ACE_SET_AUTO_DRY ACE=1 ENABLE=1 RH_START=45 RH_END=35 TEMP=50")
        #expect(PrinterCommands.multiAceAutoDry(ace: 1, enabled: false, rhStart: 45, rhEnd: 35, tempC: 50)
                == "ACE_SET_AUTO_DRY ACE=1 ENABLE=0")
    }

    @Test func autoDryClampsEachValueOnItsOwn() {
        // Each value is clamped alone; the start-above-stop gap is the form's job.
        #expect(PrinterCommands.multiAceAutoDry(ace: 1, enabled: true, rhStart: 99, rhEnd: 99, tempC: 90)
                == "ACE_SET_AUTO_DRY ACE=1 ENABLE=1 RH_START=90 RH_END=90 TEMP=70")
        #expect(PrinterCommands.multiAceAutoDry(ace: 1, enabled: true, rhStart: 5, rhEnd: 5, tempC: 5)
                == "ACE_SET_AUTO_DRY ACE=1 ENABLE=1 RH_START=10 RH_END=10 TEMP=15")
    }

    @Test func spoolBind() {
        #expect(PrinterCommands.multiAceSpoolAssign(ace: 1, slot: 0, id: "3") == "ACE_SPOOL_ASSIGN ACE=1 SLOT=0 ID=3")
        #expect(PrinterCommands.multiAceSpoolAssign(ace: 1, slot: 0, id: nil) == "ACE_SPOOL_ASSIGN ACE=1 SLOT=0")
        #expect(PrinterCommands.multiAceSpoolAssign(head: 2, id: "5") == "ACE_SPOOL_ASSIGN HEAD=2 ID=5")
    }

    @Test func spoolAddSanitizes() {
        let tag = ToolheadTagData(vendor: "Azure\"Film;#", material: "PETG", subtype: "", colorHexes: ["FFFFFF"],
                                  alpha: 255)
        let assignment = ToolheadAssignment(tag: tag, keepingSpoolID: nil)
        #expect(PrinterCommands.multiAceSpoolAdd(assignment, label: "White Hyper Speed", spoolmanID: 30,
                                                 bay: (ace: 1, slot: 0))
                == "ACE_SPOOL_ADD MATERIAL=\"PETG\" COLOR=FFFFFF VENDOR=\"AzureFilm\" SUBTYPE=\"\" "
                + "LABEL=\"White Hyper Speed\" SPOOLMAN_ID=30 ACE=1 SLOT=0")
    }

    @Test func spoolAddWithoutBayOmitsACE() {
        let tag = ToolheadTagData(vendor: "AzureFilm", material: "PETG", subtype: "", colorHexes: ["FFFFFF"],
                                  alpha: 255)
        let assignment = ToolheadAssignment(tag: tag, keepingSpoolID: nil)
        #expect(PrinterCommands.multiAceSpoolAdd(assignment, label: "White", spoolmanID: 30, bay: nil)
                == "ACE_SPOOL_ADD MATERIAL=\"PETG\" COLOR=FFFFFF VENDOR=\"AzureFilm\" SUBTYPE=\"\" "
                + "LABEL=\"White\" SPOOLMAN_ID=30")
    }

    @Test func commandsUseIdxNotPosition() throws {
        let parsed = AceStatus.parse(status: ["ace": aceStatus()])
        let unit = try #require(parsed.units.first)
        let bay = try #require(unit.bays.first { $0.slot == 2 })
        let command = PrinterCommands.multiAceEject(ace: try #require(unit.multiAce).index, slot: try #require(bay.slot))
        #expect(command == "ACE_EJECT ACE=1 SLOT=2")
    }
}
