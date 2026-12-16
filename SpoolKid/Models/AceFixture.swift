//
//  AceFixture.swift
//  SpoolKid
//
//  Purpose: Debug-only ACE 2 Pro units for checking the wide layout on a simulator whose printer has fewer units. Launch with -ace_fixture N (1 to 4). Nothing here reaches the printer.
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
        min(4, max(0, UserDefaults.standard.integer(forKey: "ace_fixture")))
    }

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
