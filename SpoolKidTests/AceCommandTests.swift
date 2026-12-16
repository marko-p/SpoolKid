//
//  AceCommandTests.swift
//  SpoolKidTests
//
//  The G-code strings that drive an ACE 2 Pro dryer and its feed lanes.
//

import Testing
@testable import SpoolKid

struct AceCommandTests {
    @Test func dryingCommands() {
        #expect(PrinterCommands.dry(unit: "a", tempC: 45, minutes: 10) == "ACEK_DRY UNIT=a TEMP=45 DURATION=10m")
        #expect(PrinterCommands.dryStop(unit: "a") == "ACEK_DRY_STOP UNIT=a")
        #expect(PrinterCommands.dryClear(unit: "b") == "ACEK_DRY_CLEAR UNIT=b")
        #expect(PrinterCommands.dryMode(unit: "a", mode: .print) == "ACEK_DRY_MODE UNIT=a MODE=print")
    }

    @Test func dryValuesAreClamped() {
        #expect(PrinterCommands.dry(unit: "a", tempC: 80, minutes: 3000) == "ACEK_DRY UNIT=a TEMP=65 DURATION=1440m")
        #expect(PrinterCommands.dry(unit: "a", tempC: 5, minutes: 0) == "ACEK_DRY UNIT=a TEMP=15 DURATION=1m")
    }

    @Test func feedCommands() {
        #expect(PrinterCommands.load(toolhead: 3) == "AUTO_FEEDING EXTRUDER=3 LOAD=1")
        #expect(PrinterCommands.unload(toolhead: 0) == "AUTO_FEEDING EXTRUDER=0 UNLOAD=1")
        #expect(PrinterCommands.eject(unit: "a", lane: 4) == "ACEK_EJECT UNIT=a LANE=4 WAIT=0")
        #expect(PrinterCommands.stopLane(unit: "a", lane: 2) == "ACEK_STOP UNIT=a LANE=2")
    }

    @Test func batchFeedCommands() {
        #expect(PrinterCommands.batchStart == "AUTO_FEEDING_BATCH ACTION=START")
        #expect(PrinterCommands.batchStop == "AUTO_FEEDING_BATCH ACTION=STOP")
        #expect(PrinterCommands.batchLoad(toolhead: 0, next: 1) == "AUTO_FEEDING_BATCH ACTION=DOING EXTRUDER=0 NEXT_EXTRUDER=1 LOAD=1")
        #expect(PrinterCommands.batchLoad(toolhead: 3, next: nil) == "AUTO_FEEDING_BATCH ACTION=DOING EXTRUDER=3 LOAD=1")
        #expect(PrinterCommands.batchUnloadPrepare(toolhead: 0, next: 2) == "AUTO_FEEDING_BATCH ACTION=DOING STAGE=prepare EXTRUDER=0 NEXT_EXTRUDER=2 UNLOAD=1")
        #expect(PrinterCommands.batchUnloadPrepare(toolhead: 3, next: nil) == "AUTO_FEEDING_BATCH ACTION=DOING STAGE=prepare EXTRUDER=3 UNLOAD=1")
        #expect(PrinterCommands.batchUnloadDoing(toolhead: 3) == "AUTO_FEEDING_BATCH ACTION=DOING STAGE=doing EXTRUDER=3 UNLOAD=1")
    }

    @Test func anUnnamedUnitSendsNoUnit() {
        #expect(PrinterCommands.dryStop(unit: nil) == "ACEK_DRY_STOP")
        #expect(PrinterCommands.eject(unit: nil, lane: 1) == "ACEK_EJECT LANE=1 WAIT=0")
    }

    @Test func aUnitNameIsSanitised() {
        #expect(PrinterCommands.dryStop(unit: "a;b") == "ACEK_DRY_STOP UNIT=ab")
    }

    @Test func aUnitThatSanitisesToEmptyKeepsItsUnitParameter() {
        #expect(PrinterCommands.eject(unit: ";", lane: 1) == "ACEK_EJECT UNIT= LANE=1 WAIT=0")
    }

    @Test func whitespaceInsideAUnitNameIsRemoved() {
        #expect(PrinterCommands.dryStop(unit: "a b") == "ACEK_DRY_STOP UNIT=ab")
    }
}
