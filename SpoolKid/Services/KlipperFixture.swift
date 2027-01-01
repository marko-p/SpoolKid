//
//  KlipperFixture.swift
//  SpoolKid
//
//  Purpose: DEBUG only. `-klipper_fixture one|tools|mmu|afc` swaps in one canned
//  Klipper printer in a throwaway UserDefaults suite: one print head, four
//  tools with `spool_id` macros, or a nine-gate Happy Hare unit. It answers
//  Moonraker's calls from its own state and takes the commands SpoolKid sends,
//  so Assign and Clear work. `-klipper_fixture_spoolman <address>` names the
//  Spoolman it says it uses, to try it with the Library's own. Values are made up after Moonraker's and Happy
//  Hare's documentation; no such printer was at hand (2026-12-31).
//

//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

#if DEBUG
import Foundation

enum KlipperFixture {
    private static let suiteName = "com.markopraprotnik.SpoolKid.klipperFixture"

    /// A registry holding the one fixture printer, or nil when the launch argument is absent.
    @MainActor
    static func registry() -> PrinterRegistry? {
        guard let kind = argument(after: "-klipper_fixture"), let defaults = UserDefaults(suiteName: suiteName) else { return nil }
        let spoolman = argument(after: "-klipper_fixture_spoolman") ?? "http://spoolman-fixture.test:7912"
        defaults.removePersistentDomain(forName: suiteName)
        let printer = SavedPrinter(id: UUID(), name: "Fixture Klipper", address: "http://klipper-fixture.test", model: .klipper,
                                   aceFirstSide: .left, aceFillOrder: .acrossFirst)
        SavedPrinterStore.save([printer], to: defaults)
        SavedPrinterStore.setSelectedID(printer.id, in: defaults)
        let keychain = PrinterKeychain(read: { _ in nil }, save: { _, _ in true }, delete: { _ in true })
        return PrinterRegistry(defaults: defaults, keychain: keychain, makeService: { saved in
            PrinterService(
                printer: saved, defaults: defaults, makeTransport: { _ in KlipperFixtureTransport(kind: kind, spoolman: spoolman) },
                fetchText: { _, _ in nil }, readCredentials: { nil }, writeCredentials: { _ in true }
            )
        })
    }

    private static func argument(after name: String) -> String? {
        let arguments = ProcessInfo.processInfo.arguments
        guard let index = arguments.firstIndex(of: name), arguments.indices.contains(index + 1) else { return nil }
        return arguments[index + 1]
    }
}

/// Answers as Moonraker does, from a small printer state that the sent commands change.
final class KlipperFixtureTransport: PrinterTransport {
    var onNotification: ((String, [Any]) -> Void)?
    var onClosed: (() -> Void)?
    private var status: [String: [String: Any]]
    private var activeSpool: Int? = 1
    private let spoolman: String

    init(kind: String, spoolman: String) {
        self.spoolman = spoolman
        status = [
            "toolhead": ["extruder": "extruder"], "print_stats": ["state": "standby"],
            "extruder": ["temperature": 214.6, "target": 215.0, "nozzle_diameter": 0.4],
            "heater_bed": ["temperature": 60.1, "target": 60.0], "temperature_sensor chamber": ["temperature": 38.2]
        ]
        switch kind {
        case "tools":
            for index in 1..<4 { status["extruder\(index)"] = ["temperature": 24.0 + Double(index), "target": 0.0] }
            for index in 0..<4 { status["gcode_macro T\(index)"] = ["spool_id": index < 2 ? index + 1 : NSNull()] }
        case "mmu":
            status["mmu"] = [
                "num_gates": 9, "gate": 2, "filament": "Loaded", "spoolman_support": "readonly",
                "gate_status": [1, 2, 1, 0, 1, 1, -1, 0, 1],
                "gate_material": ["PLA", "PETG", "PLA", "", "ABS", "TPU", "", "", "PLA"],
                "gate_filament_name": ["Matte Black", "Clear Blue", "Red", "", "", "", "", "", "White"],
                "gate_color": ["202020", "3A7BD5", "red", "", "F2A900", "4CAF50", "", "", "FFFFFF"],
                "gate_color_rgb": [[0.1, 0.1, 0.1], [0.2, 0.5, 0.8], [1.0, 0.0, 0.0], [0, 0, 0], [0.9, 0.7, 0], [0.3, 0.7, 0.3], [0, 0, 0], [0, 0, 0], [1, 1, 1]],
                "gate_spool_id": [1, 2, 901, -1, -1, -1, -1, -1, -1]
            ]
            status["mmu_machine"] = ["num_units": 1, "unit_0": ["name": "ercf", "display_name": "ERCF v2", "first_gate": 0, "num_gates": 9]]
        case "afc":
            status["extruder1"] = ["temperature": 25.0, "target": 0.0]
            status["configfile"] = ["config": [
                "AFC_BoxTurtle Turtle_1": ["extruder": "extruder"], "AFC_HTLF HTLF_1": ["extruder": "extruder1"],
                "AFC_stepper lane1": ["unit": "Turtle_1:1"], "AFC_stepper lane2": ["unit": "Turtle_1:2"],
                "AFC_stepper lane3": ["unit": "Turtle_1:3"], "AFC_stepper lane4": ["unit": "Turtle_1:4"],
                "AFC_lane lane5": ["unit": "HTLF_1:1"], "AFC_lane lane6": ["unit": "HTLF_1:2"]
            ]]
            func lane(_ spoolID: Int?, _ material: String, _ color: String, _ name: String, loaded: Bool = false) -> [String: Any] {
                ["spool_id": spoolID as Any? ?? NSNull(), "material": material, "color": color, "filament_name": name,
                 "prep": !material.isEmpty, "load": !material.isEmpty, "tool_loaded": loaded]
            }
            status["AFC_stepper lane1"] = lane(1, "PLA", "#202020", "Matte Black")
            status["AFC_stepper lane2"] = lane(2, "PETG", "#3A7BD5", "Clear Blue", loaded: true)
            status["AFC_stepper lane3"] = lane(nil, "ABS", "#F2A900", "")
            status["AFC_stepper lane4"] = lane(nil, "", "#000000", "")
            status["AFC_lane lane5"] = lane(901, "ASA", "#4CAF50", "Green", loaded: true)
            status["AFC_lane lane6"] = lane(nil, "", "#000000", "")
        default:
            break
        }
    }

    func close() {}

    func call(_ method: String, params: [String: Any]) async throws -> MoonrakerValue {
        switch method {
        case "printer.info": return MoonrakerValue(value: ["state": "ready", "software_version": "v0.13.0"])
        case "printer.objects.list": return MoonrakerValue(value: ["objects": Array(status.keys)])
        case "printer.objects.subscribe", "printer.objects.query": return MoonrakerValue(value: ["status": status])
        case "server.config": return MoonrakerValue(value: ["config": ["spoolman": ["server": spoolman]]])
        case "server.spoolman.get_spool_id": return MoonrakerValue(value: ["spool_id": activeSpool as Any? ?? NSNull()])
        case "server.spoolman.post_spool_id":
            activeSpool = params["spool_id"] as? Int
            return MoonrakerValue(value: ["spool_id": activeSpool as Any? ?? NSNull()])
        case "printer.gcode.script":
            run(params["script"] as? String ?? "")
            return MoonrakerValue(value: "ok")
        default: return MoonrakerValue(value: [String: Any]())
        }
    }

    private func run(_ script: String) {
        func value(_ name: String) -> String? {
            guard let start = script.range(of: name + "=")?.upperBound else { return nil }
            let rest = script[start...]
            return rest.first == "\"" ? String(rest.dropFirst().prefix { $0 != "\"" }) : String(rest.prefix { $0 != " " })
        }
        if script.hasPrefix("SET_GCODE_VARIABLE"), let macro = value("MACRO") {
            status["gcode_macro \(macro)"] = ["spool_id": value("VALUE").flatMap(Int.init) as Any? ?? NSNull()]
        } else if script.hasPrefix("MMU_GATE_MAP"), let gate = value("GATE").flatMap(Int.init) {
            for (name, key) in [("SPOOLID", "gate_spool_id"), ("MATERIAL", "gate_material"), ("NAME", "gate_filament_name"), ("COLOR", "gate_color")] {
                guard let new = value(name), var list = status["mmu"]?[key] as? [Any], list.indices.contains(gate) else { continue }
                list[gate] = key == "gate_spool_id" ? (Int(new) ?? -1) : new
                status["mmu"]?[key] = list
            }
        } else if script.hasPrefix("SET_"), let lane = value("LANE"),
                  let object = ["AFC_stepper \(lane)", "AFC_lane \(lane)"].first(where: { status[$0] != nil }) {
            if let id = value("SPOOL_ID") {
                status[object]?["spool_id"] = Int(id) as Any? ?? NSNull()
                // A real printer reads these from Spoolman; the fixture has none.
                status[object]?["material"] = id.isEmpty ? "" : "PLA"
                status[object]?["color"] = id.isEmpty ? "#000000" : "#C9BC52"
            }
            for (name, key) in [("MATERIAL", "material"), ("COLOR", "color"), ("NAME", "filament_name")] {
                if let new = value(name) { status[object]?[key] = new }
            }
        }
    }
}
#endif
