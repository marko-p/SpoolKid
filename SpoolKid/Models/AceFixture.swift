//
//  AceFixture.swift
//  SpoolKid
//
//  Purpose: Debug-only ACE 2 Pro units for checking the wide layout on a simulator whose printer has fewer units. Launch with -ace_fixture N (1 to 4), or -ace_fixture_multiace 1 for a multiACE unit. Nothing here reaches the printer.
//

//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

#if DEBUG
import Foundation

enum AceFixture {
    /// The launch argument's value, 0 when off.
    static var requestedCount: Int {
        min(4, max(0, UserDefaults.standard.integer(forKey: AppConfig.aceFixtureKey)))
    }

    /// True when `-ace_fixture_multiace 1` is passed.
    static var requestsMultiAce: Bool {
        UserDefaults.standard.integer(forKey: AppConfig.aceFixtureMultiAceKey) > 0
    }

    /// Any fixture is on, so nothing the cards offer may reach the printer.
    static var isActive: Bool { requestedCount > 0 || requestsMultiAce }

    /// A multiACE unit as a live U1 reported it on 2026-12-16 (idle; bays white, black, white, untagged),
    /// built by the real parser so the fixture cannot drift from it.
    static func multiAceStatus() -> AceStatus {
        func slot(_ index: Int, sku: String, rgb: [Int], uid: String) -> [String: Any] {
            let tagged = !uid.isEmpty
            return [
                "index": index, "status": "ready", "sku": sku, "material": tagged ? "PETG" : "", "subtype": "",
                "rfid": tagged ? 2 : 0, "brand": tagged ? "AzureFilm" : "", "color": rgb, "uid": uid,
                "tag_format": tagged ? "anycubic" : "", "ident_src": "",
            ]
        }
        func head(_ slot: Int, color: String) -> [String: Any] {
            ["ace_index": 1, "slot": slot, "type": "PETG", "color": color, "brand": "AzureFilm", "subtype": "Basic"]
        }
        let auto: [String: Any] = ["enabled": false, "rh_start": 45.0, "rh_end": 35.0, "temp": 50, "master": -1, "add_time": 60]
        let ace: [String: Any] = [
            "api_version": 1, "mode": "multi", "spoolman_url": "http://192.168.1.20:7912", "spool_mode": "spoolman",
            "head_source": [
                "0": head(0, color: "FFFFFF"), "1": head(1, color: "282D2C"),
                "2": head(2, color: "FFFFBA"), "3": head(3, color: "FFFFFF"),
            ],
            "head_manual": ["0": false, "1": false, "2": false, "3": false],
            "head_feeder": ["0": false, "1": false, "2": false, "3": false],
            "head_loading": ["0": false, "1": false, "2": false, "3": false],
            "spools": [:], "spool_binding": [:],
            "aces": [[
                "idx": 1, "connected": true, "unit_present": true, "unit_name": "", "status": "ready",
                "caps": ["has_humidity": true, "has_dryer": true], "temp": 23.2, "humidity": 19.3,
                "auto_dry": auto, "auto_dry_running": false,
                "dryer_status": ["status": "stop", "target_temp": 0, "duration": 0, "remain_time": 0, "state": "idle", "fault": ""],
                "slots": [
                    slot(0, sku: "SM30", rgb: [255, 255, 255], uid: "048C1356C92A81"),
                    slot(1, sku: "SM45", rgb: [40, 45, 44], uid: "04A31556C92A81"),
                    slot(2, sku: "SM31", rgb: [255, 255, 255], uid: "04CC1556C92A81"),
                    slot(3, sku: "", rgb: [0, 0, 0], uid: ""),
                ],
            ]],
        ]
        return MultiAceStatus.parse(ace)
    }

    static func multiAceUnits() -> [AceUnit] { multiAceStatus().units }

    /// The first `count` of four linked units, mirroring the layout mockup.
    static func units(_ count: Int) -> [AceUnit] {
        Array(all.prefix(max(0, min(4, count))))
    }

    private typealias Bay = (hex: String?, motion: AceBayMotion, toolhead: Int)

    private static func unit(_ name: String, chamber: Double, humidity: Double, dryer: AceDryer, _ bays: [Bay]) -> AceUnit {
        AceUnit(
            object: "ace2k \(name)", name: name, isLinked: true, chamberC: chamber, humidity: humidity, dryer: dryer,
            bays: bays.enumerated().map { index, bay in
                AcePreviewData.bay(index + 1, filament: bay.hex != nil, hex: bay.hex, toolhead: bay.toolhead, motion: bay.motion)
            }
        )
    }

    private static let red = "E53935", blue = "1E88E5", yellow = "FDD835"
    private static let green = "43A047", purple = "8E24AA", orange = "FB8C00"

    private static let all: [AceUnit] = [
        unit("a", chamber: 26.1, humidity: 17, dryer: AcePreviewData.dryer(.idle),
             [(red, .idle, 0), (blue, .feeding, 1), (nil, .idle, 2), (yellow, .idle, 3)]),
        unit("b", chamber: 25.4, humidity: 21, dryer: AcePreviewData.dryer(.drying, target: 45, left: 74),
             [(green, .unloading, 0), (purple, .feeding, 2), (orange, .idle, 1), (nil, .idle, 3)]),
        unit("c", chamber: 24.9, humidity: 30, dryer: AcePreviewData.dryer(.idle),
             [(orange, .idle, 0), (nil, .idle, 1), (green, .idle, 2), (red, .idle, 3)]),
        unit("d", chamber: 25.0, humidity: 19, dryer: AcePreviewData.dryer(.idle),
             [(blue, .idle, 3), (yellow, .idle, 1), (nil, .idle, 0), (purple, .idle, 2)]),
    ]
}
#endif
