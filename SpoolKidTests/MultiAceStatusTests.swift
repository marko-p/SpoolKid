//
//  MultiAceStatusTests.swift
//  SpoolKidTests
//
//  Purpose: multiACE status (the Moonraker `ace` object) parsed into the ACE
//  model, with the values read from a live U1 on 2026-12-16.
//

import Foundation
import Testing
@testable import SpoolKid

/// One dryer block as the `ace` object reports it.
private func dryer(status: String = "drying", target: Int = 40, duration: Int = 5, remain: Int = 180,
                   state: String = "heating", fault: String = "") -> [String: Any] {
    ["status": status, "target_temp": target, "duration": duration, "remain_time": remain,
     "state": state, "fault": fault]
}

private let idleDryer = dryer(status: "stop", target: 0, duration: 0, remain: 0, state: "idle")

/// The four slots of the captured unit: three tagged spools and one untagged.
private var capturedSlots: [[String: Any]] {
    [
        ["index": 0, "status": "ready", "sku": "SM30", "material": "PETG", "subtype": "", "rfid": 2,
         "brand": "AzureFilm", "color": [255, 255, 255], "uid": "048C1356C92A81", "tag_format": "anycubic",
         "ident_src": ""],
        ["index": 1, "status": "ready", "sku": "SM45", "material": "PETG", "subtype": "", "rfid": 2,
         "brand": "AzureFilm", "color": [40, 45, 44], "uid": "04A31556C92A81", "tag_format": "anycubic",
         "ident_src": ""],
        ["index": 2, "status": "ready", "sku": "SM31", "material": "PETG", "subtype": "", "rfid": 2,
         "brand": "AzureFilm", "color": [255, 255, 255], "uid": "04CC1556C92A81", "tag_format": "anycubic",
         "ident_src": ""],
        ["index": 3, "status": "ready", "sku": "", "material": "", "subtype": "", "rfid": 0,
         "brand": "", "color": [0, 0, 0], "uid": "", "tag_format": "", "ident_src": ""],
    ]
}

/// One `aces[]` entry. Place 0 is unused and must be skipped.
private func unit(idx: Int, present: Bool = true, connected: Bool = true, name: String = "",
                  hasHumidity: Bool = true, dryerStatus: [String: Any] = idleDryer,
                  slots: [[String: Any]] = capturedSlots) -> [String: Any] {
    [
        "idx": idx,
        "connected": connected,
        "unit_present": present,
        "unit_name": name,
        "model": "ACE 2 Pro (ace2k)",
        "temp": 23.2,
        "humidity": 19.3,
        "caps": ["has_humidity": hasHumidity, "has_dryer": true],
        "auto_dry": ["enabled": false, "rh_start": 45.0, "rh_end": 35.0, "temp": 50, "master": -1, "add_time": 60],
        "auto_dry_running": false,
        "dryer_status": dryerStatus,
        "slots": slots,
    ]
}

private let unusedPlace = unit(idx: 0, present: false, connected: false, slots: [])

/// The capture's head wiring: head n is fed by slot n of unit 1.
private func headSource(_ heads: [Int]) -> [String: Any] {
    var sources: [String: Any] = [:]
    for head in heads {
        sources["\(head)"] = ["ace_index": 1, "slot": head, "type": "PETG", "color": "FFFFFF",
                              "brand": "AzureFilm", "subtype": "Basic"]
    }
    return sources
}

/// A multiACE `ace` object with the captured layout: unit 1 connected, place 0 unused.
private func multiStatus(mode: String = "multi", apiVersion: Int = 1, aces: [[String: Any]]? = nil,
                         heads: [Int] = [0, 1, 2, 3], extra: [String: Any] = [:]) -> [String: Any] {
    var status: [String: Any] = [
        "api_version": apiVersion,
        "mode": mode,
        "spool_mode": "spoolman",
        "spoolman_url": "http://192.168.1.20:7912",
        "spools": ["3": ["spoolman_id": "30", "material": "PETG", "vendor": "AzureFilm", "color": "FFFFFF"],
                   "4": ["spoolman_id": " 45 ", "material": "PETG", "vendor": "AzureFilm", "color": "282D2C"]],
        "spool_binding": ["1_0": "3", "1_1": "4", "1_2": "5"],
        "head_source": headSource(heads),
        "head_loading": ["0": false, "1": false, "2": false, "3": false],
        "swap_in_progress": false,
        "unload_all_active": false,
        "aces": aces ?? [unusedPlace, unit(idx: 1, name: "")],
    ]
    for (key, value) in extra { status[key] = value }
    return status
}

@Suite struct MultiAceStatusTests {
    @Test func skipsAbsentPlaces() {
        let parsed = AceStatus.parse(status: ["ace": multiStatus()])
        #expect(parsed.units.count == 1)
        #expect(parsed.units[0].object == "ace#1")
        #expect(parsed.units[0].multiAce?.index == 1)
        #expect(parsed.units[0].isLinked)
    }

    @Test func unitReadings() {
        let unnamed = AceStatus.parse(status: ["ace": multiStatus()]).units[0]
        #expect(unnamed.chamberC == 23.2)
        #expect(unnamed.humidity == 19.3)
        #expect(unnamed.name == nil)

        let named = AceStatus.parse(status: ["ace": multiStatus(aces: [unusedPlace, unit(idx: 1, name: "Left")])]).units[0]
        #expect(named.name == "Left")
    }

    @Test func baysFromSlots() {
        let bays = AceStatus.parse(status: ["ace": multiStatus()]).units[0].bays
        #expect(bays.map(\.lane) == [1, 2, 3, 4])
        #expect(bays.map(\.slot) == [0, 1, 2, 3])
        #expect(bays[0].tagUID == "048C1356C92A81")
        #expect(bays[0].tagMaterial == "PETG")
        #expect(bays[0].tagBrand == "AzureFilm")
        #expect(bays[0].tagColorHex == "FFFFFF")
        #expect(bays[0].sku == "SM30")
        #expect(bays[0].tagFormat == "anycubic")
        #expect(bays[1].tagColorHex == "282D2C")
    }

    @Test func untaggedSlotHasNoColor() {
        let bay = AceStatus.parse(status: ["ace": multiStatus()]).units[0].bays[3]
        #expect(bay.hasFilament == true)
        #expect(bay.tagColorHex == nil)
        #expect(bay.tagMaterial == nil)
        #expect(bay.tagUID == nil)
    }

    @Test func emptySlot() {
        var slots = capturedSlots
        slots[3] = ["index": 3, "status": "empty", "sku": "", "material": "", "subtype": "", "rfid": 0,
                    "brand": "", "color": [0, 0, 0], "uid": "", "tag_format": "", "ident_src": ""]
        let bay = AceStatus.parse(status: ["ace": multiStatus(aces: [unusedPlace, unit(idx: 1, slots: slots)])])
            .units[0].bays[3]
        #expect(bay.hasFilament == false)
    }

    @Test func headMappingFromHeadSource() {
        let parsed = AceStatus.parse(status: ["ace": multiStatus()])
        let bays = parsed.units[0].bays
        #expect(bays.map(\.toolhead) == [0, 1, 2, 3])
        #expect(parsed.feeder(of: 2) == AceBayKey(unit: "ace#1", lane: 3))
    }

    @Test func multiModeFallsBackToSlotN() {
        // Head 1 has no head_source entry, so in multi mode slot 1 feeds it.
        let multi = AceStatus.parse(status: ["ace": multiStatus(heads: [0, 2, 3])]).units[0].bays
        #expect(multi[1].toolhead == 1)

        let head = AceStatus.parse(status: ["ace": multiStatus(mode: "head", heads: [0, 2, 3])]).units[0].bays
        #expect(head[1].toolhead == nil)

        let normal = AceStatus.parse(status: ["ace": multiStatus(mode: "normal", heads: [0, 2, 3])]).units[0].bays
        #expect(normal[1].toolhead == nil)
    }

    @Test func dryerWhileDrying() {
        let aces = [unusedPlace, unit(idx: 1, dryerStatus: dryer(remain: 180))]
        let dryerState = AceStatus.parse(status: ["ace": multiStatus(aces: aces)]).units[0].dryer
        #expect(dryerState.state == .heating)
        #expect(dryerState.targetC == 40)
        #expect(dryerState.durationMinutes == 5)
        #expect(dryerState.remainingMinutes == 3)
        #expect(dryerState.mode == nil)
        #expect(dryerState.fault == nil)
    }

    @Test func dryerAfterStop() {
        let aces = [unusedPlace, unit(idx: 1, dryerStatus: dryer(status: "stop", target: 0, duration: 0,
                                                                 remain: 0, state: "cooldown"))]
        let dryerState = AceStatus.parse(status: ["ace": multiStatus(aces: aces)]).units[0].dryer
        #expect(dryerState.state == .cooldown)
    }

    @Test func autoDryOnlyWithHumidity() {
        let withHumidity = AceStatus.parse(status: ["ace": multiStatus()]).units[0]
        #expect(withHumidity.multiAce?.autoDry == AceAutoDry(enabled: false, running: false, rhStart: 45,
                                                             rhEnd: 35, tempC: 50))

        let aces = [unusedPlace, unit(idx: 1, hasHumidity: false)]
        let withoutHumidity = AceStatus.parse(status: ["ace": multiStatus(aces: aces)]).units[0]
        #expect(withoutHumidity.multiAce?.autoDry == nil)
        #expect(withoutHumidity.humidity == nil)
        #expect(withoutHumidity.chamberC == 23.2)
    }

    @Test func idleDryerHasNoTarget() {
        // The capture's "before" dryer: status stop, target_temp 0, state idle.
        let dryerState = AceStatus.parse(status: ["ace": multiStatus()]).units[0].dryer
        #expect(dryerState.state == .idle)
        #expect(dryerState.targetC == nil)
    }

    @Test func missingApiVersionIsUnsupported() {
        var status = multiStatus()
        status["api_version"] = nil
        let parsed = AceStatus.parse(status: ["ace": status])
        #expect(parsed.units.isEmpty)
        #expect(parsed.multiAce?.unsupportedVersion == 0)
    }

    @Test func bindingKeepsStringValues() {
        // One non-string value must not drop the other bindings.
        let binding: [String: Any] = ["1_0": "3", "1_1": 4, "1_2": "5"]
        let multi = AceStatus.parse(status: ["ace": multiStatus(extra: ["spool_binding": binding])]).multiAce
        #expect(multi?.binding == ["1_0": "3", "1_2": "5"])
    }

    @Test func slotWithoutStatusHasNoFilament() {
        var slots = capturedSlots
        slots[3]["status"] = nil
        let bay = AceStatus.parse(status: ["ace": multiStatus(aces: [unusedPlace, unit(idx: 1, slots: slots)])])
            .units[0].bays[3]
        #expect(bay.hasFilament == false)
    }

    @Test func capabilities() {
        let unit = AceStatus.parse(status: ["ace": multiStatus()]).units[0]
        #expect(unit.canStopLane == false)
        #expect(unit.canClearDryerFault == false)
        #expect(unit.dryTempRange == 15...70)
    }

    @Test func ace2kCapabilitiesUnchanged() {
        let unit = AceUnit(object: "ace2k a", name: "a", isLinked: true, chamberC: nil, humidity: nil,
                           dryer: AceDryer(state: .idle, targetC: nil, remainingMinutes: nil, durationMinutes: nil,
                                           fault: nil, mode: nil, humidityAllowed: false, lastTempC: nil,
                                           lastMinutes: nil),
                           bays: [])
        #expect(unit.canStopLane)
        #expect(unit.canClearDryerFault)
        #expect(unit.dryTempRange == 15...65)
    }

    @Test func bindingAndSpools() {
        let multi = AceStatus.parse(status: ["ace": multiStatus()]).multiAce
        #expect(multi?.binding["1_1"] == "4")
        #expect(multi?.spools["4"]?.spoolmanID == 45)
        #expect(multi?.spools["3"]?.spoolmanID == 30)
    }

    @Test func unknownApiVersionShowsNoUnits() {
        let parsed = AceStatus.parse(status: ["ace": multiStatus(apiVersion: 2)])
        #expect(parsed.units.isEmpty)
        #expect(parsed.multiAce?.unsupportedVersion == 2)
    }

    @Test func busyFlags() {
        let status = multiStatus(extra: [
            "head_loading": ["0": false, "2": true],
            "swap_in_progress": true,
            "unload_all_active": true,
        ])
        let multi = AceStatus.parse(status: ["ace": status]).multiAce
        #expect(multi?.headLoading == [2])
        #expect(multi?.swapInProgress == true)
        #expect(multi?.unloadAllActive == true)
    }

    @Test func subscriptionAddsAce() {
        let subscribed = AceStatus.subscription(objects: ["ace", "ace_tipform", "ace2k_units"])
        #expect(subscribed.contains("ace"))
        #expect(!subscribed.contains("ace_tipform"))
    }
}
