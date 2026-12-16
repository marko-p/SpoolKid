//
//  PrinterLiveStatus.swift
//  SpoolKid
//
//  Purpose: What the printer reports live about its extruders, the active
//  toolhead and the running print, built from the Moonraker `extruder*`,
//  `filament_motion_sensor`, `toolhead` and `print_stats` objects. Field shapes
//  were read from a U1 on 2026-11-26.
//

//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

import Foundation

nonisolated struct ExtruderState: Equatable, Sendable {
    /// Whole degrees Celsius.
    var temperature: Int?
    var target: Int?
    /// `state == "PARKED"`; nil when the printer states none.
    var isParked: Bool?
    var nozzleDiameter: Double?
    /// Only while the printer's sensor is enabled, else nil.
    var filamentDetected: Bool?
}

/// A heated bed: its temperature and target, whole degrees Celsius.
nonisolated struct HeaterReading: Equatable, Sendable {
    var temperature: Int
    var target: Int?
}

/// Klipper's own state (`webhooks`), which decides whether the printer can print.
nonisolated enum KlippyState: Equatable, Sendable {
    case ready
    case starting(String?)
    case shutdown(String?)
    case error(String?)
}

nonisolated enum PrintOutcome: Equatable, Sendable {
    case complete
    case cancelled
    case error(String?)
}

/// The last print that ended, until the next one starts.
nonisolated struct FinishedPrint: Equatable, Sendable {
    var outcome: PrintOutcome
    var filename: String?
    var minutes: Int?
}

nonisolated struct PrintJob: Equatable, Sendable {
    var filename: String?
    var currentLayer: Int?
    var totalLayer: Int?
    /// `print_duration` as printed, in seconds.
    var printSeconds: Int?
    /// `virtual_sdcard.progress`: the share of the whole file read, 0...1.
    var fileProgress: Double? = nil
    /// `virtual_sdcard.file_position`: the byte the printer has read up to.
    var filePosition: Int? = nil
}

nonisolated struct PrinterLiveStatus: Equatable, Sendable {
    var extruders: [Int: ExtruderState] = [:]
    var activeToolhead: Int? = nil
    var job: PrintJob? = nil
    var bed: HeaterReading?
    var chamber: Int?
    var klippy: KlippyState = .ready
    var lastOutcome: FinishedPrint?

    static func extruderObject(_ index: Int) -> String {
        index == 0 ? "extruder" : "extruder\(index)"
    }

    static func sensorObject(_ index: Int) -> String {
        "filament_motion_sensor e\(index)_filament"
    }

    /// The objects to subscribe to with their fields, only those the printer has.
    static func liveSubscription(toolheadCount: Int, chamberSensor: String?, available: [String]) -> [String: [String]] {
        var wanted: [String: [String]] = [:]
        for index in 0..<toolheadCount {
            wanted[extruderObject(index)] = ["temperature", "target", "state", "nozzle_diameter"]
            wanted[sensorObject(index)] = ["filament_detected", "enabled"]
        }
        wanted["toolhead"] = ["extruder"]
        wanted["heater_bed"] = ["temperature", "target"]
        if let chamberSensor { wanted[chamberSensor] = ["temperature"] }
        wanted["webhooks"] = ["state", "state_message"]
        return wanted.filter { available.contains($0.key) }
    }

    static func parse(status: [String: [String: Any]], toolheadCount: Int, chamberSensor: String?) -> PrinterLiveStatus {
        var live = PrinterLiveStatus()
        for index in 0..<toolheadCount {
            guard let fields = status[extruderObject(index)] else { continue }
            let sensor = status[sensorObject(index)]
            let detected = sensor?["enabled"] as? Bool == true ? sensor?["filament_detected"] as? Bool : nil
            live.extruders[index] = ExtruderState(
                temperature: degrees(fields["temperature"]),
                target: degrees(fields["target"]),
                isParked: (fields["state"] as? String).map { $0 == "PARKED" },
                nozzleDiameter: number(fields["nozzle_diameter"]),
                filamentDetected: detected
            )
        }
        if let name = status["toolhead"]?["extruder"] as? String {
            live.activeToolhead = (0..<toolheadCount).first { extruderObject($0) == name }
        }
        if let stats = status["print_stats"], let state = stats["state"] as? String, state == "printing" || state == "paused" {
            let info = stats["info"] as? [String: Any]
            live.job = PrintJob(
                filename: nonEmpty(stats["filename"]),
                currentLayer: layer(info?["current_layer"]),
                totalLayer: layer(info?["total_layer"]),
                printSeconds: number(stats["print_duration"]).map { Int($0) },
                fileProgress: number(status["virtual_sdcard"]?["progress"]),
                filePosition: number(status["virtual_sdcard"]?["file_position"]).map { Int($0) }
            )
        }
        if let bed = status["heater_bed"], let temperature = degrees(bed["temperature"]) {
            live.bed = HeaterReading(temperature: temperature, target: degrees(bed["target"]))
        }
        if let chamberSensor, let temperature = degrees(status[chamberSensor]?["temperature"]) {
            live.chamber = temperature
        }
        if let webhooks = status["webhooks"], let state = webhooks["state"] as? String {
            let message = nonEmpty(webhooks["state_message"])
            switch state {
            case "ready": live.klippy = .ready
            case "startup": live.klippy = .starting(message)
            case "shutdown": live.klippy = .shutdown(message)
            case "error": live.klippy = .error(message)
            default: break
            }
        }
        if let stats = status["print_stats"], let state = stats["state"] as? String {
            let outcome: PrintOutcome? = switch state {
            case "complete": .complete
            case "cancelled": .cancelled
            case "error": .error(nonEmpty(stats["message"]))
            default: nil
            }
            if let outcome {
                live.lastOutcome = FinishedPrint(
                    outcome: outcome,
                    filename: nonEmpty(stats["filename"]),
                    minutes: number(stats["total_duration"]).map { Int($0 / 60) }
                )
            }
        }
        return live
    }

    /// The outcome of the last print survives until the next one starts: a
    /// printer's end G-code can reset the file to standby right away, which
    /// would otherwise hide the result. A running or paused print clears it.
    func carryingOutcome(from previous: PrinterLiveStatus) -> PrinterLiveStatus {
        var carried = self
        if job == nil {
            carried.lastOutcome = lastOutcome ?? previous.lastOutcome
        }
        return carried
    }

    private static func nonEmpty(_ value: Any?) -> String? {
        guard let text = value as? String, !text.isEmpty else { return nil }
        return text
    }

    /// JSON numbers arrive as either integers or doubles.
    private static func number(_ value: Any?) -> Double? {
        if let double = value as? Double { return double }
        if let int = value as? Int { return Double(int) }
        return nil
    }

    private static func degrees(_ value: Any?) -> Int? {
        number(value).map { Int($0.rounded()) }
    }

    private static func layer(_ value: Any?) -> Int? {
        number(value).flatMap { $0 > 0 ? Int($0) : nil }
    }
}
