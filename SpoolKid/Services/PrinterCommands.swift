//
//  PrinterCommands.swift
//  SpoolKid
//
//  Purpose: The G-code SpoolKid sends a toolhead, and the check that the
//  printer took it. `SET_PRINT_FILAMENT_CONFIG` is used on every stack, never
//  `SET_SPOOL_ID`: on the extended firmware that one marks the toolhead
//  official, and loading an untagged spool then wipes it (spec, owner decision 4).
//

//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

import Foundation

/// What a toolhead is told to hold.
nonisolated struct ToolheadAssignment: Codable, Equatable, Sendable {
    var vendor: String
    var material: String
    var subtype: String
    var colorHexes: [String]
    var alpha: Int
    /// Sent only where the printer's Spoolman is the app's. 0 drops the
    /// toolhead's spool id; nil leaves the parameter out, which stock needs.
    var spoolID: Int?

    /// Use Tag Data: the tag's filament, keeping the spool the toolhead tracks.
    init(tag: ToolheadTagData, keepingSpoolID spoolID: Int?) {
        vendor = tag.vendor ?? "Generic"
        material = tag.material
        subtype = tag.subtype ?? ""
        colorHexes = tag.colorHexes
        alpha = tag.alpha
        self.spoolID = spoolID
    }

    private init(vendor: String, material: String, subtype: String, colorHexes: [String], alpha: Int, spoolID: Int?) {
        self.vendor = vendor
        self.material = material
        self.subtype = subtype
        self.colorHexes = colorHexes
        self.alpha = alpha
        self.spoolID = spoolID
    }

    /// Set by Hand. Nil until there is a material and a valid color. A hand
    /// entry is no longer that spool, so a spool id on the toolhead is dropped.
    static func byHand(
        material: String, vendor: String, subtype: String, colorHexes: [String],
        opacityPercent: Double, replacing toolhead: ToolheadState
    ) -> ToolheadAssignment? {
        let material = PrinterCommands.sanitized(material)
        let colors = Array(colorHexes.compactMap(FilamentColors.normalizedHex).map { String($0.prefix(6)) }
            .prefix(PrinterCommands.maxColors))
        guard !material.isEmpty, !colors.isEmpty else { return nil }
        let vendor = PrinterCommands.sanitized(vendor)
        return ToolheadAssignment(
            vendor: vendor.isEmpty ? "Generic" : vendor, material: material, subtype: subtype,
            colorHexes: colors, alpha: alpha(opacityPercent: opacityPercent),
            spoolID: toolhead.spoolID == nil ? nil : 0
        )
    }

    static func alpha(opacityPercent: Double) -> Int {
        Int((min(max(opacityPercent, 1), 100) / 100 * Double(FilamentOpacity.opaque)).rounded())
    }

    static func opacityPercent(alpha: Int) -> Double {
        (Double(alpha) / Double(FilamentOpacity.opaque) * 100).rounded()
    }

    @MainActor init(spool: Spool, sendsSpoolID: Bool) {
        let data = FilamentTagData.from(spool: spool)
        vendor = data.brand
        material = data.material
        subtype = data.subtype ?? ""
        colorHexes = data.trimmedColors(max: PrinterCommands.maxColors)
        alpha = FilamentOpacity.alpha(forTD: data.transmissionDistance)
        spoolID = sendsSpoolID ? spool.id : nil
    }
}

nonisolated enum PrinterCommands {
    static let maxColors = 5

    /// Klipper ends a command's arguments at `;`, `#` or `*`, even inside
    /// quotes, and a `"` or a line break would end the value early. Filament
    /// names are other people's text, so none of these may reach the printer.
    static func sanitized(_ text: String) -> String {
        let dropped = CharacterSet(charactersIn: "\";#*\\").union(.newlines).union(.controlCharacters)
        return String(text.unicodeScalars.filter { !dropped.contains($0) })
            .trimmingCharacters(in: .whitespaces)
    }

    static func assign(_ assignment: ToolheadAssignment, toolhead: Int, force: Bool) -> String {
        var parts = [
            "SET_PRINT_FILAMENT_CONFIG",
            "CONFIG_EXTRUDER=\(toolhead)",
            "VENDOR=\"\(sanitized(assignment.vendor))\"",
            "FILAMENT_TYPE=\"\(sanitized(assignment.material))\"",
            "FILAMENT_SUBTYPE=\"\(sanitized(assignment.subtype))\"",
            "COLOR_NUMS=\(assignment.colorHexes.count)",
            "COLORS=\(assignment.colorHexes.joined(separator: ","))",
            "MULTI_MODE=0",
            "ALPHA=\(assignment.alpha)"
        ]
        if let id = assignment.spoolID { parts.append("FILAMENT_SPOOL_ID=\(id)") }
        if force { parts.append("FORCE=1") }
        return parts.joined(separator: " ")
    }

    /// Links a tool to a Spoolman spool where Bespok3d keeps it; nil removes the link.
    static func linkSpool(_ id: Int?, toolhead: Int) -> String {
        "SET_GCODE_VARIABLE MACRO=T\(toolhead) VARIABLE=spool_id VALUE=\(id.map(String.init) ?? "None")"
    }

    /// The firmware refuses to change an official toolhead, or one with a
    /// spool id when the command names none, unless it is forced.
    static func needsForce(_ toolhead: ToolheadState) -> Bool {
        toolhead.isOfficial || toolhead.spoolID != nil
    }

    /// Klipper's name for a toolhead: channel 0 is `extruder`, N is `extruderN`.
    static func extruderName(toolhead: Int) -> String {
        toolhead == 0 ? "extruder" : "extruder\(toolhead)"
    }

    /// FilaMan's Moonraker component assigns a spool per toolhead here
    /// (from its README; GPLv3, clean-room).
    static func filamanSpoolPath(toolhead: Int, spoolID: Int) -> String {
        "/server/filaman/spool_id?extruder=\(extruderName(toolhead: toolhead))&spool_id=\(spoolID)"
    }

    /// The dryer's temperature and time limits, enforced by clamping.
    static let dryTempRange = 15...65
    static let dryMinutesRange = 1...1440

    /// ACE 2 Pro dryer and feed commands. A unit is an `ace2k` object's name.
    /// Nil leaves `UNIT=` out (the printer then acts on every unit). Any
    /// other unit always sends `UNIT=`, even when sanitising leaves it empty,
    /// so the printer refuses the command instead of widening it.
    static func dry(unit: String?, tempC: Int, minutes: Int) -> String {
        let temp = min(max(tempC, dryTempRange.lowerBound), dryTempRange.upperBound)
        let duration = min(max(minutes, dryMinutesRange.lowerBound), dryMinutesRange.upperBound)
        return aceCommand("ACEK_DRY", unit: unit, "TEMP=\(temp)", "DURATION=\(duration)m")
    }

    static func dryStop(unit: String?) -> String {
        aceCommand("ACEK_DRY_STOP", unit: unit)
    }

    static func dryClear(unit: String?) -> String {
        aceCommand("ACEK_DRY_CLEAR", unit: unit)
    }

    static func dryMode(unit: String?, mode: AceDryerMode) -> String {
        aceCommand("ACEK_DRY_MODE", unit: unit, "MODE=\(mode.rawValue)")
    }

    static func load(toolhead: Int) -> String {
        "AUTO_FEEDING EXTRUDER=\(toolhead) LOAD=1"
    }

    static func unload(toolhead: Int) -> String {
        "AUTO_FEEDING EXTRUDER=\(toolhead) UNLOAD=1"
    }

    // The batch Load and Unload the U1 screen runs (Loading Mode, Unloading
    // Mode), as captured from it on 2026-12-02. Undocumented: the screen sends
    // each step itself, so the app does too (`PrinterService.runBatch`).
    // NEXT_EXTRUDER is the next chosen toolhead; the last step has none.

    static let batchStart = "AUTO_FEEDING_BATCH ACTION=START"
    static let batchStop = "AUTO_FEEDING_BATCH ACTION=STOP"

    static func batchLoad(toolhead: Int, next: Int?) -> String {
        "AUTO_FEEDING_BATCH ACTION=DOING EXTRUDER=\(toolhead)\(nextExtruder(next)) LOAD=1"
    }

    static func batchUnloadPrepare(toolhead: Int, next: Int?) -> String {
        "AUTO_FEEDING_BATCH ACTION=DOING STAGE=prepare EXTRUDER=\(toolhead)\(nextExtruder(next)) UNLOAD=1"
    }

    static func batchUnloadDoing(toolhead: Int) -> String {
        "AUTO_FEEDING_BATCH ACTION=DOING STAGE=doing EXTRUDER=\(toolhead) UNLOAD=1"
    }

    private static func nextExtruder(_ next: Int?) -> String {
        next.map { " NEXT_EXTRUDER=\($0)" } ?? ""
    }

    static func eject(unit: String?, lane: Int) -> String {
        aceCommand("ACEK_EJECT", unit: unit, "LANE=\(lane)", "WAIT=0")
    }

    static func stopLane(unit: String?, lane: Int) -> String {
        aceCommand("ACEK_STOP", unit: unit, "LANE=\(lane)")
    }

    private static func aceCommand(_ name: String, unit: String?, _ arguments: String...) -> String {
        var parts = [name]
        if let unit {
            // Whitespace inside a token would split the G-code parameters.
            let token = String(sanitized(unit).unicodeScalars.filter { !$0.properties.isWhitespace })
            parts.append("UNIT=\(token)")
        }
        parts += arguments
        return parts.joined(separator: " ")
    }

    // MARK: multiACE

    /// Limits multiACE enforces on the auto-dry (global constraints).
    static let autoDryRHRange = 10...90
    static let autoDryMinGap = 5
    static let autoDryTempRange = 15...70

    /// `ACE=` and `SLOT=` are the 0-based place and slot the status reports.
    static func multiAceLoad(head: Int, ace: Int, slot: Int) -> String {
        "ACE_LOAD_HEAD HEAD=\(head) ACE=\(ace) SLOT=\(slot)"
    }

    static func multiAceUnload(head: Int) -> String {
        "ACE_UNLOAD_HEAD HEAD=\(head)"
    }

    static func multiAceEject(ace: Int, slot: Int) -> String {
        "ACE_EJECT ACE=\(ace) SLOT=\(slot)"
    }

    /// Temperature is clamped to the unit's own range; duration to `dryMinutesRange`.
    static func multiAceDry(ace: Int, tempC: Int, minutes: Int, tempRange: ClosedRange<Int>) -> String {
        let temp = min(max(tempC, tempRange.lowerBound), tempRange.upperBound)
        let duration = min(max(minutes, dryMinutesRange.lowerBound), dryMinutesRange.upperBound)
        return "ACE_DRY ACE=\(ace) TEMP=\(temp) DURATION=\(duration)"
    }

    static func multiAceDryStop(ace: Int) -> String {
        "ACE_STOP_DRYING ACE=\(ace)"
    }

    /// Each value is clamped on its own. The start-above-stop gap
    /// (`autoDryMinGap`) is enforced by the auto-dry form, not here.
    /// `MASTER` and `ADD_TIME` are never sent.
    static func multiAceAutoDry(ace: Int, enabled: Bool, rhStart: Int, rhEnd: Int, tempC: Int) -> String {
        guard enabled else { return "ACE_SET_AUTO_DRY ACE=\(ace) ENABLE=0" }
        let start = min(max(rhStart, autoDryRHRange.lowerBound), autoDryRHRange.upperBound)
        let stop = min(max(rhEnd, autoDryRHRange.lowerBound), autoDryRHRange.upperBound)
        let temp = min(max(tempC, autoDryTempRange.lowerBound), autoDryTempRange.upperBound)
        return "ACE_SET_AUTO_DRY ACE=\(ace) ENABLE=1 RH_START=\(start) RH_END=\(stop) TEMP=\(temp)"
    }

    /// A nil `id` clears the bay's spool.
    static func multiAceSpoolAssign(ace: Int, slot: Int, id: String?) -> String {
        "ACE_SPOOL_ASSIGN ACE=\(ace) SLOT=\(slot)" + idArgument(id)
    }

    /// For a feeder or manual head.
    static func multiAceSpoolAssign(head: Int, id: String?) -> String {
        "ACE_SPOOL_ASSIGN HEAD=\(head)" + idArgument(id)
    }

    /// Binds a new multiACE spool. With a bay it binds at once; without one the
    /// caller binds the head with `ACE_SPOOL_ASSIGN HEAD=`.
    static func multiAceSpoolAdd(_ assignment: ToolheadAssignment, label: String, spoolmanID: Int,
                                 bay: (ace: Int, slot: Int)?) -> String {
        var parts = ["ACE_SPOOL_ADD", "MATERIAL=\"\(sanitized(assignment.material))\""]
        if let color = assignment.colorHexes.first { parts.append("COLOR=\(color)") }
        parts += [
            "VENDOR=\"\(sanitized(assignment.vendor))\"",
            "SUBTYPE=\"\(sanitized(assignment.subtype))\"",
            "LABEL=\"\(sanitized(label))\"",
            "SPOOLMAN_ID=\(spoolmanID)"
        ]
        if let bay { parts += ["ACE=\(bay.ace)", "SLOT=\(bay.slot)"] }
        return parts.joined(separator: " ")
    }

    private static func idArgument(_ id: String?) -> String {
        id.map { " ID=\(sanitized($0))" } ?? ""
    }

    static func reRead(toolhead: Int) -> String { "FILAMENT_DT_UPDATE CHANNEL=\(toolhead)" }

    static func clear(toolhead: Int) -> String { "FILAMENT_DT_CLEAR CHANNEL=\(toolhead)" }

    /// Whether the toolhead read back shows what was sent. A write is not done
    /// until this says so.
    static func confirms(_ assignment: ToolheadAssignment, state: ToolheadState) -> Bool {
        func same(_ a: String?, _ b: String) -> Bool {
            (a ?? "").caseInsensitiveCompare(sanitized(b)) == .orderedSame
        }
        return same(state.material, assignment.material)
            && same(state.vendor, assignment.vendor)
            && state.colorHexes.map { $0.uppercased() } == assignment.colorHexes.map { $0.uppercased() }
            && spoolIDMatches(assignment.spoolID, state.spoolID)
    }

    private static func spoolIDMatches(_ sent: Int?, _ shown: Int?) -> Bool {
        guard let sent else { return true }
        return sent == 0 ? shown == nil : sent == shown
    }
}
