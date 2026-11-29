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
        let live = PrinterLiveStatus.parse(status: probe, toolheadCount: 4)
        #expect(live.extruders[0] == ExtruderState(temperature: 32, target: 0, isParked: true, nozzleDiameter: 0.4, filamentDetected: false))
        #expect(live.extruders[3] == ExtruderState(temperature: 215, target: 215, isParked: false, nozzleDiameter: 0.4, filamentDetected: nil))
        #expect(live.extruders[1] == nil)
        #expect(live.activeToolhead == 3)
        #expect(live.job == PrintJob(filename: "Zusammenbau_PLA_1d1h55m.gcode", printMinutes: 590, currentLayer: 10, totalLayer: 26))
    }

    @Test func aPrinterWithoutTheNewObjectsHasNoLiveData() {
        let live = PrinterLiveStatus.parse(status: ["print_stats": ["state": "standby"]], toolheadCount: 4)
        #expect(live == PrinterLiveStatus())
    }

    @Test func anUnknownActiveExtruderIsIgnored() {
        for name in ["extruder7", "", "nozzle"] {
            #expect(PrinterLiveStatus.parse(status: ["toolhead": ["extruder": name]], toolheadCount: 4).activeToolhead == nil)
        }
    }

    @Test func noJobWhileIdle() {
        var status = probe
        status["print_stats"] = ["state": "complete", "filename": "x.gcode"]
        #expect(PrinterLiveStatus.parse(status: status, toolheadCount: 4).job == nil)
    }

    @Test func onlyObjectsThePrinterHasAreSubscribed() {
        let sub = PrinterLiveStatus.liveSubscription(toolheadCount: 4, available: ["extruder", "extruder1", "toolhead", "print_stats"])
        #expect(Set(sub.keys) == ["extruder", "extruder1", "toolhead"])
        #expect(sub["extruder"] == ["temperature", "target", "state", "nozzle_diameter"])
        #expect(sub["toolhead"] == ["extruder"])
    }

    @Test func theJobSummaryReadsLayerTimeAndFile() {
        let job = PrintJob(filename: "Zusammenbau_PLA.gcode", printMinutes: 590, currentLayer: 10, totalLayer: 26)
        #expect(job.summary().hasPrefix("Layer 10 of 26 · "))
        #expect(job.summary().hasSuffix(" · Zusammenbau_PLA"))
    }
}
