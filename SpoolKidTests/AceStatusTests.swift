//
//  AceStatusTests.swift
//  SpoolKidTests
//
//  Purpose: Anycubic ACE 2 Pro units (ace2k firmware) parsed from Moonraker
//  status, with the field shapes read from a live U1 on 2026-11-30.
//

import Foundation
import Testing
@testable import SpoolKid

/// One lane as the ace2k object reports it.
private func lane(insert: Bool, mode: String = "idle", uid: String? = nil, tagState: String = "unknown",
                  record: [String: Any]? = nil, lastEvent: String? = nil, error: String? = nil) -> [String: Any] {
    var tag: [String: Any] = ["state": tagState, "uid": uid.map { $0 as Any } ?? NSNull()]
    if let record { tag["record"] = record }
    var lane: [String: Any] = ["insert": insert, "mode": mode, "tag": tag,
                               "error": error.map { $0 as Any } ?? NSNull()]
    if let lastEvent { lane["last_event"] = ["kind": lastEvent] }
    return lane
}

private func idleDryer(mode: String = "print") -> [String: Any] {
    ["state": "idle", "target": NSNull(), "remaining": NSNull(), "duration": NSNull(), "fault": NSNull(),
     "mode": mode, "humidity_allowed": false, "profile": ["temp": 45, "minutes": 360]]
}

private func unitStatus(lanes: [[String: Any]], dryer: [String: Any] = idleDryer()) -> [String: Any] {
    ["chamber": 25.843, "humidity": 16.8, "env_valid": ["ntc_left", "ntc_right", "chamber", "vdda"],
     "link_proven": true, "dryer": dryer, "lanes": lanes]
}

/// Four lanes: the first holds a tagged spool, the others are empty.
private var idleLanes: [[String: Any]] {
    [lane(insert: true, mode: "following", uid: "04891556C92A81", tagState: "read"),
     lane(insert: false), lane(insert: false), lane(insert: false)]
}

private let adapter: [String: Any] = [
    "heads": [[["unit": "a", "lane": 1]], [["unit": "a", "lane": 2]], [["unit": "a", "lane": 3]], [["unit": "a", "lane": 4]]],
    "lanes": [
        "a:1": ["material_set": true, "push_end": NSNull()],
        "a:2": ["material_set": false, "push_end": NSNull()],
        "a:3": ["material_set": false, "push_end": NSNull()],
        "a:4": ["material_set": false, "push_end": NSNull()],
    ] as [String: Any],
]

@Suite struct AceStatusTests {
    @Test func subscriptionTakesEveryUnitAndTheAdapter() {
        let objects = ["ace2k_units", "ace2k a", "ace2k b", "ace2k_u1", "ace2k_u1_history",
                       "mcu ace2k_a", "temperature_sensor ace_a_chamber", "extruder"]
        #expect(AceStatus.subscription(objects: objects) == ["ace2k_units", "ace2k a", "ace2k b", "ace2k_u1"])
        #expect(AceStatus.subscription(objects: ["extruder"]) == [])
    }

    @Test func anIdleUnitParses() {
        let status: [String: [String: Any]] = [
            "ace2k_units": ["units": ["ace2k a"]],
            "ace2k a": unitStatus(lanes: idleLanes),
            "ace2k_u1": adapter,
        ]
        let parsed = AceStatus.parse(status: status)
        #expect(parsed.units.count == 1)
        let unit = parsed.units[0]
        #expect(unit.object == "ace2k a")
        #expect(unit.name == "a")
        #expect(unit.isLinked)
        #expect(unit.chamberC == 25.843)
        #expect(unit.humidity == 16.8)
        #expect(unit.dryer.state == .idle)
        #expect(unit.dryer.mode == .print)
        #expect(unit.dryer.lastTempC == 45)
        #expect(unit.dryer.lastMinutes == 360)
        #expect(unit.bays.count == 4)
        #expect(unit.bays[0].tagUID == "04891556C92A81")
        #expect(unit.bays[0].toolhead == 0)
        #expect(unit.bays[3].toolhead == 3)
        #expect(unit.bays[0].materialSet == true)
    }

    @Test func aHeatingDryerParses() {
        let dryer: [String: Any] = ["state": "heating", "target": 45, "remaining": 9, "duration": 10,
                                    "fault": NSNull(), "mode": "manual", "humidity_allowed": true,
                                    "profile": ["temp": 45, "minutes": 360]]
        let parsed = AceStatus.parse(status: ["ace2k a": unitStatus(lanes: idleLanes, dryer: dryer)])
        #expect(parsed.units[0].dryer.state == .heating)
        #expect(parsed.units[0].dryer.targetC == 45)
        #expect(parsed.units[0].dryer.remainingMinutes == 9)
        #expect(parsed.units[0].dryer.durationMinutes == 10)
        #expect(parsed.units[0].dryer.mode == .manual)
        #expect(parsed.units[0].dryer.humidityAllowed)
    }

    @Test func cooldownAndUnknownStatesParse() {
        for (raw, expected) in [("cooldown", AceDryerState.cooldown), ("warming_up", .other("warming_up"))] {
            let dryer: [String: Any] = ["state": raw]
            let parsed = AceStatus.parse(status: ["ace2k a": unitStatus(lanes: idleLanes, dryer: dryer)])
            #expect(parsed.units[0].dryer.state == expected)
        }
    }

    @Test func aBlockedBayIsBlocked() {
        var lanes = idleLanes
        lanes[3] = lane(insert: false, lastEvent: "blocked")
        var blockedByAdapter = adapter
        blockedByAdapter["lanes"] = [
            "a:4": ["material_set": false, "push_end": "blocked"],
        ] as [String: Any]
        #expect(AceStatus.parse(status: ["ace2k a": unitStatus(lanes: lanes)]).units[0].bays[3].isBlocked)
        #expect(AceStatus.parse(status: ["ace2k a": unitStatus(lanes: idleLanes), "ace2k_u1": blockedByAdapter])
            .units[0].bays[3].isBlocked)

        var unloaded = idleLanes
        unloaded[3] = lane(insert: false, lastEvent: "unloaded")
        #expect(!AceStatus.parse(status: ["ace2k a": unitStatus(lanes: unloaded), "ace2k_u1": adapter])
            .units[0].bays[3].isBlocked)
    }

    @Test func anEmptyBayHasNoTag() {
        let parsed = AceStatus.parse(status: ["ace2k a": unitStatus(lanes: idleLanes)])
        #expect(parsed.units[0].bays[1].hasFilament == false)
        #expect(parsed.units[0].bays[1].tagUID == nil)
    }

    @Test func aDecodedTagCarriesItsRecord() {
        var lanes = idleLanes
        lanes[0] = lane(insert: true, uid: "04891556c92a81", tagState: "read",
                        record: ["material": "PLA", "brand": "Anycubic", "color_rgba": "FF8800FF"])
        let bay = AceStatus.parse(status: ["ace2k a": unitStatus(lanes: lanes)]).units[0].bays[0]
        #expect(bay.tagUID == "04891556C92A81")
        #expect(bay.tagMaterial == "PLA")
        #expect(bay.tagBrand == "Anycubic")
        #expect(bay.tagColorHex == "FF8800")
    }

    @Test func aLaneErrorIsReported() {
        var lanes = idleLanes
        lanes[1] = lane(insert: false, error: "feed stopped")
        let bays = AceStatus.parse(status: ["ace2k a": unitStatus(lanes: lanes)]).units[0].bays
        #expect(bays[1].error == "feed stopped")
        #expect(bays[0].error == nil)
    }

    @Test func withoutTheAdapterBaysFeedNoToolhead() {
        let bays = AceStatus.parse(status: ["ace2k a": unitStatus(lanes: idleLanes)]).units[0].bays
        #expect(bays.allSatisfy { $0.toolhead == nil && $0.materialSet == nil })
    }

    @Test func twoUnitsKeepTheirOrder() {
        let status: [String: [String: Any]] = [
            "ace2k_units": ["units": ["ace2k b", "ace2k a"]],
            "ace2k a": unitStatus(lanes: idleLanes),
            "ace2k b": unitStatus(lanes: idleLanes),
            "ace2k_u1": ["heads": [[["unit": "b", "lane": 2]]]] as [String: Any],
        ]
        let parsed = AceStatus.parse(status: status)
        #expect(parsed.units.map(\.name) == ["b", "a"])
        #expect(parsed.units[0].bays[1].toolhead == 0)
        #expect(parsed.units[1].bays[1].toolhead == nil)
    }

    @Test func aUnitWithoutTheUnitsListIsSortedByName() {
        let status: [String: [String: Any]] = [
            "ace2k b": unitStatus(lanes: idleLanes),
            "ace2k a": unitStatus(lanes: idleLanes),
        ]
        #expect(AceStatus.parse(status: status).units.map(\.name) == ["a", "b"])
    }

    @Test func anUnnamedUnitHasNoName() {
        let status: [String: [String: Any]] = [
            "ace2k_units": ["units": ["ace2k"]],
            "ace2k": unitStatus(lanes: idleLanes),
        ]
        let unit = AceStatus.parse(status: status).units[0]
        #expect(unit.object == "ace2k")
        #expect(unit.name == nil)
    }

    @Test func aUnitWithoutALinkShowsNoReadings() {
        var unlinked = unitStatus(lanes: idleLanes)
        unlinked["link_proven"] = false
        let unit = AceStatus.parse(status: ["ace2k a": unlinked]).units[0]
        #expect(unit.isLinked == false)
        #expect(unit.chamberC == nil)
        #expect(unit.humidity == nil)

        var noEnvironment = unitStatus(lanes: idleLanes)
        noEnvironment["env_valid"] = false
        let withoutEnvironment = AceStatus.parse(status: ["ace2k a": noEnvironment]).units[0]
        #expect(withoutEnvironment.chamberC == nil)
        #expect(withoutEnvironment.humidity == nil)
    }

    @Test func theChamberSensorGivesTheReadings() {
        // The live shape: env_valid lists the sensors now valid.
        var live = unitStatus(lanes: idleLanes)
        live["chamber"] = 24.25
        live["humidity"] = 21.5
        live["env_valid"] = ["ntc_left", "ntc_right", "chamber", "vdda"]
        let unit = AceStatus.parse(status: ["ace2k a": live]).units[0]
        #expect(unit.chamberC == 24.25)
        #expect(unit.humidity == 21.5)

        var withoutChamber = live
        withoutChamber["env_valid"] = ["ntc_left", "vdda"]
        let missing = AceStatus.parse(status: ["ace2k a": withoutChamber]).units[0]
        #expect(missing.chamberC == nil)
        #expect(missing.humidity == nil)

        var noList = live
        noList.removeValue(forKey: "env_valid")
        #expect(AceStatus.parse(status: ["ace2k a": noList]).units[0].chamberC == nil)

        for wrong in ["chamber", 1, NSNull()] as [Any] {
            var fields = live
            fields["env_valid"] = wrong
            #expect(AceStatus.parse(status: ["ace2k a": fields]).units[0].humidity == nil)
        }
    }

    @Test func aWrongTypedNumberIsIgnored() {
        for wrong in ["25.8", true, [25.8]] as [Any] {
            var fields = unitStatus(lanes: idleLanes)
            fields["chamber"] = wrong
            fields["humidity"] = wrong
            let unit = AceStatus.parse(status: ["ace2k a": fields]).units[0]
            #expect(unit.chamberC == nil)
            #expect(unit.humidity == nil)
        }
        for wrong in ["9", true, [9]] as [Any] {
            var dryer = idleDryer()
            dryer["remaining"] = wrong
            let parsed = AceStatus.parse(status: ["ace2k a": unitStatus(lanes: idleLanes, dryer: dryer)])
            #expect(parsed.units[0].dryer.remainingMinutes == nil)
        }
    }

    @Test func aWrongTypedFlagIsFalse() {
        var fields = unitStatus(lanes: idleLanes)
        fields["link_proven"] = "true"
        let unit = AceStatus.parse(status: ["ace2k a": fields]).units[0]
        #expect(unit.isLinked == false)
        #expect(unit.chamberC == nil)

        var lanes = idleLanes
        lanes[0]["insert"] = "yes"
        let bay = AceStatus.parse(status: ["ace2k a": unitStatus(lanes: lanes)]).units[0].bays[0]
        #expect(bay.hasFilament == false)
    }

    @Test func aWrongTypedLanesHaveNoBays() {
        for wrong in ["idle", true, [true]] as [Any] {
            var fields = unitStatus(lanes: idleLanes)
            fields["lanes"] = wrong
            #expect(AceStatus.parse(status: ["ace2k a": fields]).units[0].bays.isEmpty)
        }
    }

    @Test func aHugeWholeNumberIsIgnored() {
        var dryer = idleDryer()
        dryer["remaining"] = 1e300
        dryer["target"] = 1e300
        let parsed = AceStatus.parse(status: ["ace2k a": unitStatus(lanes: idleLanes, dryer: dryer)])
        #expect(parsed.units[0].dryer.remainingMinutes == nil)
        #expect(parsed.units[0].dryer.targetC == nil)
    }

    @Test func missingFieldsDoNotCrash() {
        let parsed = AceStatus.parse(status: ["ace2k a": [:]])
        #expect(parsed.units.count == 1)
        #expect(parsed.units[0].dryer.state == .other(""))
        #expect(parsed.units[0].bays.isEmpty)
    }

    @Test func anUnknownOrMissingDryerModeIsNil() {
        let unknown = AceStatus.parse(status: ["ace2k a": unitStatus(lanes: idleLanes, dryer: idleDryer(mode: "turbo"))])
        #expect(unknown.units[0].dryer.mode == nil)
        var dryer = idleDryer()
        dryer.removeValue(forKey: "mode")
        let missing = AceStatus.parse(status: ["ace2k a": unitStatus(lanes: idleLanes, dryer: dryer)])
        #expect(missing.units[0].dryer.mode == nil)
        #expect(AceStatus.parse(status: ["ace2k a": [:]]).units[0].dryer.mode == nil)
    }

    @Test func aTagColorIsNormalizedOrDropped() {
        func color(_ raw: String) -> String? {
            var lanes = idleLanes
            lanes[0] = lane(insert: true, uid: "04AA", tagState: "read", record: ["color_rgba": raw])
            return AceStatus.parse(status: ["ace2k a": unitStatus(lanes: lanes)]).units[0].bays[0].tagColorHex
        }
        #expect(color("ff8800ff") == "FF8800")
        #expect(color("FF8800") == "FF8800")
        #expect(color("zzzzzz") == nil)
        #expect(color("") == nil)
    }

    // MARK: - The bay that feeds a toolhead

    private func bay(lane: Int, toolhead: Int?, motion: AceBayMotion = .idle, filament: Bool = false) -> AceBay {
        AceBay(
            lane: lane, hasFilament: filament, motion: motion, isBlocked: false, error: nil,
            tagUID: nil, tagMaterial: nil, tagBrand: nil, tagColorHex: nil, materialSet: nil, toolhead: toolhead
        )
    }

    private func status(_ bays: [AceBay]) -> AceStatus {
        AceStatus(units: [AceUnit(
            object: "ace2k a", name: "a", isLinked: true, chamberC: nil, humidity: nil,
            dryer: AceDryer(state: .idle, targetC: nil, remainingMinutes: nil, durationMinutes: nil, fault: nil, mode: nil, humidityAllowed: false, lastTempC: nil, lastMinutes: nil),
            bays: bays
        )])
    }

    @Test func aSingleBayFeedingAHeadIsThatHeadsBay() {
        let ace = status([bay(lane: 1, toolhead: 0), bay(lane: 2, toolhead: 1)])
        #expect(ace.bay(feeding: 1)?.lane == 2)
        #expect(ace.bay(feeding: 3) == nil)
    }

    @Test func ofSeveralBaysTheFollowingOneFeedsTheHead() {
        let ace = status([bay(lane: 1, toolhead: 0, filament: true),
                          bay(lane: 2, toolhead: 0, motion: .following, filament: true)])
        #expect(ace.bay(feeding: 0)?.lane == 2)
    }

    @Test func ofSeveralIdleBaysTheOneHoldingFilamentFeedsTheHead() {
        let ace = status([bay(lane: 1, toolhead: 0), bay(lane: 2, toolhead: 0, filament: true)])
        #expect(ace.bay(feeding: 0)?.lane == 2)
    }

    @Test func anAmbiguousHeadHasNoBay() {
        let both = status([bay(lane: 1, toolhead: 0, filament: true), bay(lane: 2, toolhead: 0, filament: true)])
        #expect(both.bay(feeding: 0) == nil)
        let none = status([bay(lane: 1, toolhead: 0), bay(lane: 2, toolhead: 0)])
        #expect(none.bay(feeding: 0) == nil)
        let twoMoving = status([bay(lane: 1, toolhead: 0, motion: .following), bay(lane: 2, toolhead: 0, motion: .loading)])
        #expect(twoMoving.bay(feeding: 0) == nil)
    }

    @Test func baysOnOneHeadShareIt() {
        let ace = status([bay(lane: 1, toolhead: 0), bay(lane: 2, toolhead: 0), bay(lane: 3, toolhead: 1), bay(lane: 4, toolhead: nil)])
        #expect(ace.sharesHead(ace.units[0].bays[0]))
        #expect(!ace.sharesHead(ace.units[0].bays[2]))
        #expect(!ace.sharesHead(ace.units[0].bays[3]))
    }

    @Test func feederIsIdentifiedByUnitAndLane() {
        func unit(_ object: String, motion: AceBayMotion) -> AceUnit {
            AceUnit(
                object: object, name: nil, isLinked: true, chamberC: nil, humidity: nil,
                dryer: AceDryer(state: .idle, targetC: nil, remainingMinutes: nil, durationMinutes: nil, fault: nil, mode: nil, humidityAllowed: false, lastTempC: nil, lastMinutes: nil),
                bays: [AceBay(lane: 1, hasFilament: true, motion: motion, isBlocked: false, error: nil,
                              tagUID: nil, tagMaterial: nil, tagBrand: nil, tagColorHex: nil, materialSet: nil, toolhead: 0)]
            )
        }
        let ace = AceStatus(units: [unit("ace2k a", motion: .idle), unit("ace2k b", motion: .feeding)])
        #expect(ace.feeder(of: 0) == AceBayKey(unit: "ace2k b", lane: 1))
        #expect(ace.bay(feeding: 0)?.motion == .feeding)
        #expect(ace.feeder(of: 1) == nil)
    }

    @Test func bayFeedingStillMatchesFeeder() {
        let ace = status([bay(lane: 1, toolhead: 0), bay(lane: 2, toolhead: 1)])
        #expect(ace.feeder(of: 1) == AceBayKey(unit: "ace2k a", lane: 2))
        #expect(ace.bay(feeding: 1)?.lane == 2)
    }
}
