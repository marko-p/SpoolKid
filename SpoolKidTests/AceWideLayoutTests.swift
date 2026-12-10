//
//  AceWideLayoutTests.swift
//  SpoolKidTests
//
//  Where the ACE 2 Pro units go on the Printer tab: beside the drawing on a
//  wide screen, or stacked in portrait.
//

import Testing
import CoreGraphics
@testable import SpoolKid

struct AceWideLayoutTests {
    // MARK: Slots

    @Test func slotsForEveryCount() {
        #expect(AceWideLayout.slots(unitCount: 1, firstSide: .left, order: .acrossFirst)
            == [AceSlot(side: .left, row: 0)])
        #expect(AceWideLayout.slots(unitCount: 3, firstSide: .left, order: .acrossFirst)
            == [AceSlot(side: .left, row: 0), AceSlot(side: .right, row: 0), AceSlot(side: .left, row: 1)])
        #expect(AceWideLayout.slots(unitCount: 4, firstSide: .left, order: .acrossFirst)
            == [AceSlot(side: .left, row: 0), AceSlot(side: .right, row: 0),
                AceSlot(side: .left, row: 1), AceSlot(side: .right, row: 1)])
    }

    @Test func downFirstFillsOneSideTopToBottom() {
        #expect(AceWideLayout.slots(unitCount: 4, firstSide: .right, order: .downFirst)
            == [AceSlot(side: .right, row: 0), AceSlot(side: .right, row: 1),
                AceSlot(side: .left, row: 0), AceSlot(side: .left, row: 1)])
        #expect(AceWideLayout.slots(unitCount: 2, firstSide: .right, order: .downFirst)
            == [AceSlot(side: .right, row: 0), AceSlot(side: .right, row: 1)])
    }

    @Test func noSlotsForZeroOrFiveUnits() {
        #expect(AceWideLayout.slots(unitCount: 0, firstSide: .left, order: .acrossFirst).isEmpty)
        #expect(AceWideLayout.slots(unitCount: 5, firstSide: .left, order: .acrossFirst).isEmpty)
    }

    // MARK: Decision

    @Test func fiveUnitsArePortrait() {
        #expect(AceWideLayout.decide(viewport: CGSize(width: 1366, height: 1024), isRegularWidth: true,
                                     isAccessibilityText: false, unitCount: 5, order: .acrossFirst)
            == .portrait)
    }

    @Test func compactWidthIsPortrait() {
        #expect(AceWideLayout.decide(viewport: CGSize(width: 1366, height: 1024), isRegularWidth: false,
                                     isAccessibilityText: false, unitCount: 2, order: .acrossFirst)
            == .portrait)
    }

    @Test func accessibilityTextIsPortrait() {
        #expect(AceWideLayout.decide(viewport: CGSize(width: 1366, height: 1024), isRegularWidth: true,
                                     isAccessibilityText: true, unitCount: 2, order: .acrossFirst)
            == .portrait)
    }

    @Test func iPadLandscapeWithTwoUnitsIsSide() {
        let decision = AceWideLayout.decide(viewport: CGSize(width: 1180, height: 820), isRegularWidth: true,
                                            isAccessibilityText: false, unitCount: 2, order: .acrossFirst)
        guard case .side(let metrics) = decision else {
            Issue.record("Expected a side layout, got \(decision)")
            return
        }
        #expect(metrics.centreWidth == 660)
        #expect(metrics.gutter == 24)
        #expect(metrics.stripWidth == 220)
    }

    @Test func iPadMiniPortraitIsPortrait() {
        #expect(AceWideLayout.decide(viewport: CGSize(width: 744, height: 1133), isRegularWidth: true,
                                     isAccessibilityText: false, unitCount: 4, order: .acrossFirst)
            == .portrait)
    }

    @Test func openDuoWithFourUnitsIsSide() {
        let decision = AceWideLayout.decide(viewport: CGSize(width: 867, height: 545.9), isRegularWidth: true,
                                            isAccessibilityText: false, unitCount: 4, order: .acrossFirst)
        guard case .side(let metrics) = decision else {
            Issue.record("Expected a side layout, got \(decision)")
            return
        }
        #expect(metrics.stripWidth >= 120)
        #expect(metrics.centreWidth == 504)
    }

    private func decide(_ width: CGFloat, _ height: CGFloat, units: Int,
                        order: AceFillOrder = .acrossFirst) -> AceLayoutDecision {
        AceWideLayout.decide(viewport: CGSize(width: width, height: height), isRegularWidth: true,
                             isAccessibilityText: false, unitCount: units, order: order)
    }

    @Test func gutterIsFiveSpacedChannelsPlusFour() {
        #expect(AceWideLayout.gutter(twoRows: false) == 24)
        #expect(AceWideLayout.gutter(twoRows: true) == 44)
    }

    @Test func iPad11PortraitIsPortrait() {
        // 820 wide: 788 available, under 792 (two units across) and 832 (four units).
        #expect(decide(820, 1180, units: 2) == .portrait)
        #expect(decide(820, 1180, units: 4) == .portrait)
    }

    @Test func iPadPro11PortraitFitsTwoUnitsOnly() {
        guard case .side(let metrics) = decide(834, 1210, units: 2) else {
            Issue.record("Expected a side layout for two units")
            return
        }
        #expect(metrics.gutter == 24)
        #expect(decide(834, 1210, units: 4) == .portrait)
    }

    @Test func openDuoKeepsFourUnitsBesideThePrinter() {
        // 835 available >= 504 + 2 * (120 + 44) = 832.
        guard case .side(let metrics) = decide(867, 545.9, units: 4) else {
            Issue.record("Expected a side layout")
            return
        }
        #expect(metrics.gutter == 44)
        #expect(metrics.stripWidth >= 120)
    }

    @Test func wideButShortIsPortrait() {
        #expect(AceWideLayout.decide(viewport: CGSize(width: 1180, height: 500), isRegularWidth: true,
                                     isAccessibilityText: false, unitCount: 2, order: .acrossFirst)
            == .portrait)
    }

    @Test func minimumHeightCountsTheInfoCard() {
        #expect(abs(AceWideLayout.minimumHeight() - (2 * 16 + 200 + 40 + 121 * 2.22)) < 0.1)
    }

    @Test func decisionSwitchesAtTheMinimumHeight() {
        // One point below the minimum is portrait, at it is side.
        let threshold = AceWideLayout.minimumHeight()
        #expect(abs(threshold - (2 * 16 + 200 + 40 + 121 * 2.22)) < 0.1)
        let below = AceWideLayout.decide(viewport: CGSize(width: 1180, height: threshold - 1), isRegularWidth: true,
                                         isAccessibilityText: false, unitCount: 2, order: .acrossFirst)
        #expect(below == .portrait)
        let at = AceWideLayout.decide(viewport: CGSize(width: 1180, height: threshold), isRegularWidth: true,
                                      isAccessibilityText: false, unitCount: 2, order: .acrossFirst)
        if case .side = at {} else { Issue.record("Expected a side layout at the threshold, got \(at)") }
    }
}
