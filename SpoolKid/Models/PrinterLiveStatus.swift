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

nonisolated struct PrintJob: Equatable, Sendable {
    var filename: String?
    var printMinutes: Int?
    var currentLayer: Int?
    var totalLayer: Int?

    /// "Layer 10 of 26 · 9h 50m · file", leaving out what is not known.
    func summary() -> String {
        var parts: [String] = []
        if let currentLayer, let totalLayer {
            parts.append(String(localized: "Layer \(currentLayer) of \(totalLayer)", comment: "Printer tab print summary: the layer being printed. First %lld is the current layer, second is the total, such as 10 of 26."))
        }
        if let printMinutes {
            parts.append(Duration.seconds(printMinutes * 60).formatted(.units(allowed: [.hours, .minutes], width: .abbreviated)))
        }
        if let filename {
            let name = filename.lowercased().hasSuffix(".gcode") ? String(filename.dropLast(".gcode".count)) : filename
            if !name.isEmpty { parts.append(name) }
        }
        return parts.joined(separator: " · ")
    }
}

nonisolated struct PrinterLiveStatus: Equatable, Sendable {
    var extruders: [Int: ExtruderState] = [:]
    var activeToolhead: Int? = nil
    var job: PrintJob? = nil

    static func extruderObject(_ index: Int) -> String {
        index == 0 ? "extruder" : "extruder\(index)"
    }

    static func sensorObject(_ index: Int) -> String {
        "filament_motion_sensor e\(index)_filament"
    }

    /// The objects to subscribe to with their fields, only those the printer has.
    static func liveSubscription(toolheadCount: Int, available: [String]) -> [String: [String]] {
        var wanted: [String: [String]] = [:]
        for index in 0..<toolheadCount {
            wanted[extruderObject(index)] = ["temperature", "target", "state", "nozzle_diameter"]
            wanted[sensorObject(index)] = ["filament_detected", "enabled"]
        }
        wanted["toolhead"] = ["extruder"]
        return wanted.filter { available.contains($0.key) }
    }

    static func parse(status: [String: [String: Any]], toolheadCount: Int) -> PrinterLiveStatus {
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
                filename: stats["filename"] as? String,
                printMinutes: number(stats["print_duration"]).map { Int($0 / 60) },
                currentLayer: layer(info?["current_layer"]),
                totalLayer: layer(info?["total_layer"])
            )
        }
        return live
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
