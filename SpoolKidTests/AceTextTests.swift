//
//  AceTextTests.swift
//  SpoolKidTests
//
//  Purpose: The wording the Printer tab shows for an ACE 2 Pro unit, bay and
//  dryer, pinned in English, plus the drying presets. Every formatter takes a
//  locale so these run the same in any simulator language.
//

import Foundation
import Testing
@testable import SpoolKid

struct AceTextTests {

    private let en = Locale(identifier: "en")

    private func dryer(
        state: AceDryerState = .idle,
        target: Int? = nil,
        remaining: Int? = nil,
        fault: String? = nil
    ) -> AceDryer {
        AceDryer(
            state: state,
            targetC: target,
            remainingMinutes: remaining,
            durationMinutes: nil,
            fault: fault,
            mode: .manual,
            humidityAllowed: false,
            lastTempC: nil,
            lastMinutes: nil
        )
    }

    private func unit(
        name: String? = "a",
        linked: Bool = true,
        chamber: Double? = 25.8,
        humidity: Double? = 17,
        dryer: AceDryer = AceDryer(
            state: .heating, targetC: 45, remainingMinutes: 9, durationMinutes: nil, fault: nil,
            mode: .manual, humidityAllowed: false, lastTempC: nil, lastMinutes: nil
        )
    ) -> AceUnit {
        AceUnit(
            object: name.map { "ace2k \($0)" } ?? "ace2k",
            name: name,
            isLinked: linked,
            chamberC: chamber,
            humidity: humidity,
            dryer: dryer,
            bays: []
        )
    }

    private func bay(
        hasFilament: Bool = true,
        motion: AceBayMotion = .idle,
        blocked: Bool = false,
        error: String? = nil
    ) -> AceBay {
        AceBay(
            lane: 1, hasFilament: hasFilament, motion: motion, isBlocked: blocked, error: error,
            tagUID: nil, tagMaterial: nil, tagBrand: nil, tagColorHex: nil,
            materialSet: nil, toolhead: nil
        )
    }

    // MARK: - Badge

    @Test func dryingBadgeShowsWhileTheDryerRuns() {
        for state in [AceDryerState.starting, .heating, .drying] {
            #expect(AceText.badge(unit(dryer: dryer(state: state)), locale: en) == "Drying")
        }
        for state in [AceDryerState.idle, .cooldown, .fault] {
            #expect(AceText.badge(unit(dryer: dryer(state: state)), locale: en) == nil)
        }
    }

    @Test func unlinkedUnitHasNoBadge() {
        #expect(AceText.badge(unit(linked: false, dryer: dryer(state: .drying)), locale: en) == nil)
    }

    // MARK: - Titles

    @Test func singleNamedUnitIsTitledACE2Pro() {
        #expect(AceText.title(unit(name: "a"), unitCount: 1, locale: en) == "ACE 2 Pro")
    }

    @Test func severalUnitsAreTitledWithTheirName() {
        #expect(AceText.title(unit(name: "b"), unitCount: 2, locale: en) == "ACE 2 Pro · b")
    }

    @Test func anUnnamedUnitIsTitledACE2Pro() {
        #expect(AceText.title(unit(name: nil), unitCount: 1, locale: en) == "ACE 2 Pro")
        #expect(AceText.title(unit(name: nil), unitCount: 2, locale: en) == "ACE 2 Pro")
    }

    // MARK: - Dryer lines

    @Test func idleDryerSaysIdle() {
        #expect(AceText.dryerLine(dryer(state: .idle), locale: en) == "Idle")
    }

    @Test func startingDryerSaysStarting() {
        #expect(AceText.dryerLine(dryer(state: .starting), locale: en) == "Starting…")
    }

    @Test func heatingDryerShowsTargetAndTimeLeft() {
        let line = AceText.dryerLine(dryer(state: .heating, target: 45, remaining: 9), locale: en)
        #expect(line == "Heating to 45°C · 9 min left")
    }

    @Test func dryingDryerShowsTargetAndHoursAndMinutesLeft() {
        let line = AceText.dryerLine(dryer(state: .drying, target: 45, remaining: 74), locale: en)
        #expect(line == "Drying at 45°C · 1 hr, 14 min left")
    }

    @Test func cooldownDryerSaysCoolingDown() {
        #expect(AceText.dryerLine(dryer(state: .cooldown), locale: en) == "Cooling down")
    }

    @Test func faultDryerNamesTheFault() {
        let line = AceText.dryerLine(dryer(state: .fault, fault: "overheat"), locale: en)
        #expect(line == "Fault: overheat")
    }

    @Test func unknownDryerStateShowsItsRawNameWithSpaces() {
        #expect(AceText.dryerLine(dryer(state: .other("pre_heat")), locale: en) == "pre heat")
    }

    // MARK: - Summary

    @Test func summaryJoinsReadingsAndDryer() {
        #expect(AceText.summary(unit(), locale: en) == "25.8°C · 17% · Heating to 45°C · 9 min left")
    }

    @Test func unlinkedUnitSaysNotConnected() {
        #expect(AceText.summary(unit(linked: false, chamber: nil, humidity: nil), locale: en) == "Not connected")
    }

    // MARK: - Bay states

    @Test func emptyBaySaysEmpty() {
        #expect(AceText.bayState(bay(hasFilament: false), locale: en) == "Empty")
    }

    @Test func blockedBaySaysBlocked() {
        #expect(AceText.bayState(bay(blocked: true), locale: en) == "Blocked")
    }

    @Test func motionStatesSayTheirWord() {
        #expect(AceText.bayState(bay(motion: .loading), locale: en) == "Loading")
        #expect(AceText.bayState(bay(motion: .feeding), locale: en) == "Feeding")
        #expect(AceText.bayState(bay(motion: .unloading), locale: en) == "Unloading")
        #expect(AceText.bayState(bay(motion: .rollingBack), locale: en) == "Unloading")
    }

    @Test func loadedBayIsReadyWhileIdleOrFollowing() {
        #expect(AceText.bayState(bay(motion: .idle), locale: en) == "Ready")
        #expect(AceText.bayState(bay(motion: .following), locale: en) == "Ready")
    }

    @Test func aBayShowsItsToolheadLoadingOrUnloading() {
        #expect(AceText.bayState(bay(motion: .following), headPhase: .loading, locale: en) == "Loading")
        #expect(AceText.bayState(bay(motion: .idle), headPhase: .unloading, locale: en) == "Unloading")
        #expect(AceText.bayState(bay(motion: .following), headPhase: .loaded, locale: en) == "Ready")
        #expect(AceText.bayState(bay(hasFilament: false), headPhase: .loading, locale: en) == "Empty")
    }

    @Test func bayErrorIsShownAsItsText() {
        #expect(AceText.bayState(bay(motion: .other("stalled"), error: "Jam at feeder"), locale: en) == "Jam at feeder")
    }

    // MARK: - Time left

    @Test func idleBayWithErrorShowsTheError() {
        #expect(AceText.bayState(bay(motion: .idle, error: "jam"), locale: en) == "jam")
    }

    @Test func loadingBayWithErrorShowsTheError() {
        #expect(AceText.bayState(bay(motion: .loading, error: "jam"), locale: en) == "jam")
    }

    @Test func faultWithoutTextSaysFault() {
        #expect(AceText.dryerLine(dryer(state: .fault), locale: en) == "Fault")
        #expect(AceText.dryerLine(dryer(state: .fault, fault: ""), locale: en) == "Fault")
    }

    @Test func timeLeftUnderAnHourIsMinutes() {
        #expect(AceText.timeLeft(minutes: 9, locale: en) == "9 min")
    }

    @Test func timeLeftOverAnHourIsHoursAndMinutes() {
        #expect(AceText.timeLeft(minutes: 74, locale: en) == "1 hr, 14 min")
    }

    // MARK: - Drying presets

    @Test func presetsAreTheSixInOrder() {
        let presets = AceDryingPreset.all
        #expect(presets.map(\.material) == ["PLA", "PETG", "ABS", "ASA", "TPU", "PA"])
        #expect(presets.map(\.tempC) == [45, 60, 65, 65, 50, 65])
        #expect(presets.map(\.hours) == [6, 6, 6, 6, 6, 8])
    }

    @Test func presetsAreIdentifiedByMaterial() {
        #expect(AceDryingPreset.all.map(\.id) == AceDryingPreset.all.map(\.material))
    }

    // MARK: - Auto-dry label

    private func multiUnit(autoDry: AceAutoDry?) -> AceUnit {
        var unit = unit()
        unit.multiAce = MultiAceUnit(index: 1, autoDry: autoDry, maxDryTempC: 70)
        return unit
    }

    @Test func autoDryLabels() {
        let running = AceAutoDry(enabled: true, running: true, rhStart: 45, rhEnd: 35, tempC: 50)
        let idle = AceAutoDry(enabled: true, running: false, rhStart: 45, rhEnd: 35, tempC: 50)
        let off = AceAutoDry(enabled: false, running: false, rhStart: 45, rhEnd: 35, tempC: 50)
        #expect(AceText.autoDryLabel(multiUnit(autoDry: running), locale: en) == "Auto-drying")
        #expect(AceText.autoDryLabel(multiUnit(autoDry: idle), locale: en) == "Auto-dry on")
        #expect(AceText.autoDryLabel(multiUnit(autoDry: off), locale: en) == nil)
        #expect(AceText.autoDryLabel(unit(), locale: en) == nil)
    }

    @Test func dryerSummaryJoinsTheAutoDryLabel() {
        let running = AceAutoDry(enabled: true, running: true, rhStart: 45, rhEnd: 35, tempC: 50)
        #expect(AceText.dryerSummary(multiUnit(autoDry: running), locale: en) == "Heating to 45°C · 9 min left · Auto-drying")
        #expect(AceText.dryerSummary(unit(), locale: en) == AceText.dryerLine(unit().dryer, locale: en))
    }

    // MARK: - multiACE title and version note

    @Test func multiAceTitleUsesNameOrNumber() {
        var first = unit(name: nil)
        first.multiAce = MultiAceUnit(index: 1, autoDry: nil, maxDryTempC: 70)
        var second = unit(name: "Right")
        second.multiAce = MultiAceUnit(index: 2, autoDry: nil, maxDryTempC: 70)
        #expect(AceText.title(first, unitCount: 2, locale: en) == "ACE 2 Pro · 2")
        #expect(AceText.title(second, unitCount: 2, locale: en) == "ACE 2 Pro · Right")
        #expect(AceText.title(first, unitCount: 1, locale: en) == "ACE 2 Pro")
    }

    @Test func unsupportedVersionNote() {
        #expect(AceText.unsupportedNote(for: 2, locale: en) == "This multiACE version isn't supported yet.")
        #expect(AceText.unsupportedNote(for: nil, locale: en) == nil)
    }
}
