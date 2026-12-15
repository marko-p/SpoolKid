//
//  LiveCircleTrackerTests.swift
//  SpoolKidTests
//
//  Purpose: Tests for LiveCircleTracker: a set shows only after it was found on
//  several frames in a row (a card one frame misses does not restart the count), a shown
//  set stays put while frames agree, a different set replaces it only once confirmed, and
//  the hold clears it.
//

//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

import CoreGraphics
import Testing
@testable import SpoolKid

struct LiveCircleTrackerTests {

    private static let aspect = 16.0 / 9
    private static let grey = PatchCircle(center: CGPoint(x: 0.5, y: 0.7), radius: 0.05, role: .grey)
    private static let white = PatchCircle(center: CGPoint(x: 0.6, y: 0.7), radius: 0.05, role: .white)

    private static func moved(_ circle: PatchCircle, dx: Double) -> PatchCircle {
        var copy = circle
        copy.center.x += dx
        return copy
    }

    @Test func aSetShowsOnlyAfterItIsConfirmed() {
        var tracker = LiveCircleTracker()
        for k in 0..<(LiveCircleTracker.confirmFrames - 1) {
            #expect(tracker.update(found: [Self.grey], at: Double(k) * 0.2, imageAspect: Self.aspect).isEmpty)
        }
        #expect(tracker.update(found: [Self.grey], at: 1, imageAspect: Self.aspect) == [Self.grey])
    }

    @Test func aOneFrameFlashNeverShows() {
        var tracker = LiveCircleTracker()
        tracker.update(found: [Self.grey], at: 0, imageAspect: Self.aspect)
        tracker.update(found: [], at: 0.2, imageAspect: Self.aspect)
        tracker.update(found: [Self.grey], at: 0.4, imageAspect: Self.aspect)
        #expect(tracker.update(found: [Self.white], at: 0.6, imageAspect: Self.aspect).isEmpty)
    }

    @Test func smallMovesKeepTheShownCircles() {
        var tracker = LiveCircleTracker()
        for k in 0..<LiveCircleTracker.confirmFrames { tracker.update(found: [Self.grey], at: Double(k) * 0.2, imageAspect: Self.aspect) }
        let nudged = Self.moved(Self.grey, dx: 0.02)
        #expect(tracker.update(found: [nudged], at: 1, imageAspect: Self.aspect) == [Self.grey])
    }

    @Test func aDifferentSetReplacesTheShownOneOnlyOnceConfirmed() {
        var tracker = LiveCircleTracker()
        for k in 0..<LiveCircleTracker.confirmFrames { tracker.update(found: [Self.grey], at: Double(k) * 0.2, imageAspect: Self.aspect) }
        let both = [Self.grey, Self.white]
        for k in 0..<(LiveCircleTracker.confirmFrames - 1) {
            #expect(tracker.update(found: both, at: 1 + Double(k) * 0.2, imageAspect: Self.aspect) == [Self.grey])
        }
        #expect(tracker.update(found: both, at: 2, imageAspect: Self.aspect) == both)
    }

    @Test func theHoldClearsCirclesWithoutAgreement() {
        var tracker = LiveCircleTracker()
        for k in 0..<LiveCircleTracker.confirmFrames { tracker.update(found: [Self.grey], at: Double(k) * 0.2, imageAspect: Self.aspect) }
        let confirmedAt = Double(LiveCircleTracker.confirmFrames - 1) * 0.2
        #expect(tracker.update(found: [], at: confirmedAt + 0.5, imageAspect: Self.aspect) == [Self.grey])
        #expect(tracker.tick(at: confirmedAt + 0.9) == [Self.grey])
        #expect(tracker.update(found: [], at: confirmedAt + 1.1, imageAspect: Self.aspect).isEmpty)
    }

    @Test func jumpingDetectionsExpireRatherThanFlicker() {
        // Every frame finds the grey card somewhere else: nothing new is confirmed, the shown set
        // stays for the hold, then clears.
        var tracker = LiveCircleTracker()
        for k in 0..<LiveCircleTracker.confirmFrames { tracker.update(found: [Self.grey], at: Double(k) * 0.2, imageAspect: Self.aspect) }
        let confirmedAt = Double(LiveCircleTracker.confirmFrames - 1) * 0.2
        var shown: [PatchCircle] = []
        for k in 1...8 {
            let time = confirmedAt + Double(k) * 0.2
            shown = tracker.update(found: [Self.moved(Self.grey, dx: k.isMultiple(of: 2) ? 0.2 : -0.2)],
                                   at: time, imageAspect: Self.aspect)
            if time - confirmedAt < 0.9 { #expect(shown == [Self.grey]) }
        }
        #expect(shown.isEmpty)
    }

    @Test func aFrameThatMissesOneCardStillCounts() {
        // Owner, 2026-12-13: the three cards took so long to show they seemed never to appear,
        // because a frame that missed one card restarted the count.
        var tracker = LiveCircleTracker()
        tracker.update(found: [Self.grey, Self.white], at: 0, imageAspect: Self.aspect)
        #expect(tracker.update(found: [Self.grey], at: 0.2, imageAspect: Self.aspect) == [Self.grey])
    }

    @Test func aShownSetStaysWhenAFrameMissesOneCard() {
        var tracker = LiveCircleTracker()
        let both = [Self.grey, Self.white]
        for k in 0..<LiveCircleTracker.confirmFrames { tracker.update(found: both, at: Double(k) * 0.2, imageAspect: Self.aspect) }
        #expect(tracker.update(found: [Self.grey], at: 0.6, imageAspect: Self.aspect) == both)
        #expect(tracker.update(found: [Self.grey, Self.white], at: 1.0, imageAspect: Self.aspect) == both)
        #expect(tracker.update(found: [Self.white], at: 1.6, imageAspect: Self.aspect) == both)
    }

    @Test func aCardThatHasGoneDropsAfterTheHold() {
        var tracker = LiveCircleTracker()
        let both = [Self.grey, Self.white]
        for k in 0..<LiveCircleTracker.confirmFrames { tracker.update(found: both, at: Double(k) * 0.2, imageAspect: Self.aspect) }
        #expect(tracker.update(found: [Self.grey], at: 0.8, imageAspect: Self.aspect) == both)
        #expect(tracker.update(found: [Self.grey], at: 1.4, imageAspect: Self.aspect) == [Self.grey])
    }

    @Test func aCardSeenOnAlternateFramesJoinsTheShownSet() {
        var tracker = LiveCircleTracker()
        for k in 0..<LiveCircleTracker.confirmFrames { tracker.update(found: [Self.grey], at: Double(k) * 0.2, imageAspect: Self.aspect) }
        let both = [Self.grey, Self.white]
        tracker.update(found: both, at: 1.0, imageAspect: Self.aspect)
        tracker.update(found: [Self.grey], at: 1.2, imageAspect: Self.aspect)
        #expect(tracker.update(found: both, at: 1.4, imageAspect: Self.aspect) == both)
    }

    @Test func agreementComparesTheSharedRoles() {
        let relabelled = PatchCircle(center: Self.grey.center, radius: 0.05, role: .white)
        #expect(!LiveCircleTracker.agree([Self.grey], [relabelled], imageAspect: Self.aspect))
        #expect(LiveCircleTracker.agree([Self.grey], [Self.grey, Self.white], imageAspect: Self.aspect))
        #expect(!LiveCircleTracker.agree([Self.moved(Self.grey, dx: 0.2), Self.white], [Self.grey, Self.white], imageAspect: Self.aspect))
        #expect(LiveCircleTracker.agree([Self.grey], [Self.moved(Self.grey, dx: 0.04)], imageAspect: Self.aspect))
        #expect(!LiveCircleTracker.agree([Self.grey], [Self.moved(Self.grey, dx: 0.06)], imageAspect: Self.aspect))
    }
}
