//
//  PrinterLiveStatusTests.swift
//  SpoolKidTests
//
//  Purpose: Live extruder, active-toolhead and print-job data, read from the
//  owner's U1 on 2026-11-26.
//

import Testing
@testable import SpoolKid

private let probe: [String: [String: Any]] = [
    "extruder": ["temperature": 32.0, "target": 0.0, "state": "PARKED", "nozzle_diameter": 0.4],
    "extruder3": ["temperature": 214.6, "target": 215.0, "state": "ACTIVE", "nozzle_diameter": 0.4],
    "toolhead": ["extruder": "extruder3"],
    "filament_motion_sensor e0_filament": ["filament_detected": false, "enabled": true],
    "filament_motion_sensor e3_filament": ["filament_detected": true, "enabled": false],
    "print_stats": ["state": "printing", "filename": "Zusammenbau_PLA_1d1h55m.gcode", "print_duration": 35457.3,
                    "info": ["total_layer": 26, "current_layer": 10]],
]

@Suite struct PrinterLiveStatusTests {
    @Test func theU1sObjectsParse() {
        let live = PrinterLiveStatus.parse(status: probe, toolheadCount: 4, chamberSensor: nil)
        #expect(live.extruders[0] == ExtruderState(temperature: 32, target: 0, isParked: true, nozzleDiameter: 0.4, filamentDetected: false))
        #expect(live.extruders[3] == ExtruderState(temperature: 215, target: 215, isParked: false, nozzleDiameter: 0.4, filamentDetected: nil))
        #expect(live.extruders[1] == nil)
        #expect(live.activeToolhead == 3)
        #expect(live.job == PrintJob(filename: "Zusammenbau_PLA_1d1h55m.gcode", currentLayer: 10, totalLayer: 26, printSeconds: 35457))
    }

    @Test func theJobCarriesWhereTheFileIsRead() {
        var status = probe
        status["virtual_sdcard"] = ["progress": 0.0312347, "file_position": 264413]
        let live = PrinterLiveStatus.parse(status: status, toolheadCount: 4, chamberSensor: nil)
        #expect(live.job?.fileProgress == 0.0312347)
        #expect(live.job?.filePosition == 264413)
    }

    @Test func aPrinterWithoutTheNewObjectsHasNoLiveData() {
        let live = PrinterLiveStatus.parse(status: ["print_stats": ["state": "standby"]], toolheadCount: 4, chamberSensor: nil)
        #expect(live == PrinterLiveStatus())
    }

    @Test func anUnknownActiveExtruderIsIgnored() {
        for name in ["extruder7", "", "nozzle"] {
            #expect(PrinterLiveStatus.parse(status: ["toolhead": ["extruder": name]], toolheadCount: 4, chamberSensor: nil).activeToolhead == nil)
        }
    }

    @Test func noJobWhileIdle() {
        var status = probe
        status["print_stats"] = ["state": "complete", "filename": "x.gcode"]
        #expect(PrinterLiveStatus.parse(status: status, toolheadCount: 4, chamberSensor: nil).job == nil)
    }

    @Test func onlyObjectsThePrinterHasAreSubscribed() {
        let sub = PrinterLiveStatus.liveSubscription(toolheadCount: 4, chamberSensor: nil, available: ["extruder", "extruder1", "toolhead", "print_stats"])
        #expect(Set(sub.keys) == ["extruder", "extruder1", "toolhead"])
        #expect(sub["extruder"] == ["temperature", "target", "state", "nozzle_diameter"])
        #expect(sub["toolhead"] == ["extruder"])
    }

    @Test func parsesBedAndChamber() {
        var status = probe
        status["heater_bed"] = ["temperature": 60.0, "target": 60.0]
        status["temperature_sensor cavity"] = ["temperature": 34.2]
        let live = PrinterLiveStatus.parse(status: status, toolheadCount: 4, chamberSensor: "temperature_sensor cavity")
        #expect(live.bed == HeaterReading(temperature: 60, target: 60))
        #expect(live.chamber == 34)
    }

    @Test func noBedOrChamberWhenNotReported() {
        let live = PrinterLiveStatus.parse(status: probe, toolheadCount: 4, chamberSensor: "temperature_sensor cavity")
        #expect(live.bed == nil)
        #expect(live.chamber == nil)
    }

    @Test func completeSetsLastOutcome() {
        let status: [String: [String: Any]] = ["print_stats": [
            "state": "complete", "filename": "x.gcode", "total_duration": 5280.3,
        ]]
        let live = PrinterLiveStatus.parse(status: status, toolheadCount: 4, chamberSensor: nil)
        #expect(live.lastOutcome == FinishedPrint(outcome: .complete, filename: "x.gcode", minutes: 88))
    }

    @Test func errorCarriesMessage() {
        let status: [String: [String: Any]] = ["print_stats": ["state": "error", "message": "Heater fault"]]
        #expect(PrinterLiveStatus.parse(status: status, toolheadCount: 4, chamberSensor: nil).lastOutcome
            == FinishedPrint(outcome: .error("Heater fault"), filename: nil, minutes: nil))
        let blank: [String: [String: Any]] = ["print_stats": ["state": "error", "message": ""]]
        #expect(PrinterLiveStatus.parse(status: blank, toolheadCount: 4, chamberSensor: nil).lastOutcome?.outcome == .error(nil))
    }

    @Test func outcomeSurvivesStandby() {
        let finished = PrinterLiveStatus.parse(
            status: ["print_stats": ["state": "complete", "filename": "x.gcode", "total_duration": 5280.3]],
            toolheadCount: 4, chamberSensor: nil)
        let standby = PrinterLiveStatus.parse(status: ["print_stats": ["state": "standby"]], toolheadCount: 4, chamberSensor: nil)
            .carryingOutcome(from: finished)
        #expect(standby.lastOutcome == FinishedPrint(outcome: .complete, filename: "x.gcode", minutes: 88))
        let later = PrinterLiveStatus.parse(status: probe, toolheadCount: 4, chamberSensor: nil).carryingOutcome(from: PrinterLiveStatus())
        #expect(later.lastOutcome == nil)
    }

    @Test func printingClearsOutcome() {
        let finished = PrinterLiveStatus(lastOutcome: FinishedPrint(outcome: .cancelled, filename: nil, minutes: nil))
        let printing = PrinterLiveStatus.parse(status: probe, toolheadCount: 4, chamberSensor: nil).carryingOutcome(from: finished)
        #expect(printing.job != nil)
        #expect(printing.lastOutcome == nil)
    }

    @Test func pausedClearsOutcome() {
        let finished = PrinterLiveStatus(lastOutcome: FinishedPrint(outcome: .complete, filename: nil, minutes: nil))
        let paused = PrinterLiveStatus.parse(
            status: ["print_stats": ["state": "paused", "filename": "x.gcode"]], toolheadCount: 4, chamberSensor: nil
        ).carryingOutcome(from: finished)
        #expect(paused.job != nil)
        #expect(paused.lastOutcome == nil)
    }

    @Test func anEmptyFilenameIsNoFilename() {
        let status: [String: [String: Any]] = ["print_stats": ["state": "complete", "filename": ""]]
        #expect(PrinterLiveStatus.parse(status: status, toolheadCount: 4, chamberSensor: nil).lastOutcome?.filename == nil)
        let paused: [String: [String: Any]] = ["print_stats": ["state": "paused", "filename": ""]]
        #expect(PrinterLiveStatus.parse(status: paused, toolheadCount: 4, chamberSensor: nil).job?.filename == nil)
    }

    @Test func klippyShutdownCarriesMessage() {
        var status = probe
        status["webhooks"] = ["state": "shutdown", "state_message": "Lost communication with MCU"]
        #expect(PrinterLiveStatus.parse(status: status, toolheadCount: 4, chamberSensor: nil).klippy
            == .shutdown("Lost communication with MCU"))
        status["webhooks"] = ["state": "ready", "state_message": "Printer is ready"]
        #expect(PrinterLiveStatus.parse(status: status, toolheadCount: 4, chamberSensor: nil).klippy == .ready)
        status["webhooks"] = ["state": "startup", "state_message": "Printer is not ready"]
        #expect(PrinterLiveStatus.parse(status: status, toolheadCount: 4, chamberSensor: nil).klippy == .starting("Printer is not ready"))
    }

    @Test func subscriptionSkipsUnlistedObjects() {
        let sub = PrinterLiveStatus.liveSubscription(
            toolheadCount: 4, chamberSensor: "temperature_sensor cavity",
            available: ["extruder", "toolhead", "print_stats", "webhooks", "temperature_sensor cavity"]
        )
        #expect(sub["heater_bed"] == nil)
        #expect(sub["temperature_sensor cavity"] == ["temperature"])
        #expect(sub["webhooks"] == ["state", "state_message"])
        let bare = PrinterLiveStatus.liveSubscription(toolheadCount: 4, chamberSensor: nil, available: ["heater_bed"])
        #expect(bare["heater_bed"] == ["temperature", "target"])
        #expect(bare["temperature_sensor cavity"] == nil)
    }
}
