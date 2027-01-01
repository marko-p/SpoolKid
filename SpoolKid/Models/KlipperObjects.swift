//
//  KlipperObjects.swift
//  SpoolKid
//
//  Purpose: What a Moonraker printer's object list says about it: whether it is
//  a U1, how many extruders it has and which sensor reads its chamber. Object
//  names are from Klipper's Config Reference and Status Reference.
//

//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

import Foundation

nonisolated enum KlipperObjects {
    /// Only the U1's firmware has `print_task_config`. Nil unless Klipper is
    /// `ready` (`printer.info`): with a config error it lists only the objects
    /// it got to, and a U1 would pass for another printer.
    static func model(objects: [String], state: String?) -> PrinterModel? {
        guard state == "ready", !objects.isEmpty else { return nil }
        return objects.contains("print_task_config") ? .snapmakerU1 : .klipper
    }

    /// Klipper names them `extruder`, `extruder1`, `extruder2` and so on.
    static func extruderCount(_ objects: [String]) -> Int {
        var count = 0
        while objects.contains(PrinterLiveStatus.extruderObject(count)) { count += 1 }
        return count
    }

    /// Chamber sensors have no fixed name. A heater reports the temperature it controls, so it comes first.
    static func chamberSensor(_ objects: [String]) -> String? {
        for kind in ["heater_generic ", "temperature_sensor "] {
            if let found = objects.first(where: { $0.hasPrefix(kind) && $0.lowercased().contains("chamber") }) { return found }
        }
        return nil
    }

    /// Moonraker's `[spoolman] server` as the app reaches it: `localhost` there is the printer itself.
    static func spoolmanServer(_ server: String?, base: String) -> String? {
        guard let server, case .success(let parsed) = ServerAddress.parse(server),
              var components = URLComponents(string: parsed.text), let host = components.host,
              ["localhost", "127.0.0.1", "::1", "[::1]"].contains(host.lowercased()),
              let printer = URLComponents(string: base)?.host else { return server }
        components.host = printer
        return components.string ?? server
    }
}
