//
//  FeedControlsTests.swift
//  SpoolKidTests
//
//  Purpose: Which Load, Unload, Set Filament, Eject and Stop controls a feed
//  channel and an ACE bay offer, and when a print or a running feed hides
//  them. The channel states come from the 2026-11-30 capture on a live U1
//  (.planning/2026-11-30-ace-2-pro/live-capture-2026-11-30.log).
//

import Testing
@testable import SpoolKid

struct FeedControlsTests {
    /// A feed channel as the capture reports it: `channel_state` and
    /// `channel_action_state` are given separately because they differ at the
    /// end of an unload (action `unload_finish`, state `preload_finish`).
    private func channel(_ state: String, action: String = "idle", detected: Bool = true) -> FeedChannel {
        FeedChannel(action: action, error: "ok", filamentDetected: detected, state: state)
    }

    private func bay(
        hasFilament: Bool = true, motion: AceBayMotion = .idle, materialSet: Bool? = true
    ) -> AceBay {
        AceBay(
            lane: 1, hasFilament: hasFilament, motion: motion, isBlocked: false, error: nil,
            tagUID: nil, tagMaterial: nil, tagBrand: nil, tagColorHex: nil,
            materialSet: materialSet, toolhead: 0
        )
    }

    private func actions(
        _ channel: FeedChannel?, sensor: Bool = false, _ bay: AceBay?,
        activity: PrinterActivity = .idle, running: Bool = false
    ) -> [FeedControlsAction] {
        FeedControlsPlan.actions(channel: channel, sensorLoaded: sensor, bay: bay, activity: activity, running: running)
    }

    // MARK: - The capture's sequences

    @Test func theInitialStateLoadedHeadsOfferUnloadAndTheEmptyBayNothing() {
        // 20:51 extruder0/1/3 load_finish, extruder2 wait_insert.
        #expect(actions(channel("load_finish"), sensor: true, bay()) == [.unload])
        #expect(actions(channel("wait_insert", detected: false), sensor: false, bay(hasFilament: false)) == [])
    }

    @Test func afterAnUnloadTheFilamentWaitsAtTheFeederAndOffersLoad() {
        // 20:56:44 unload_finish with channel_state preload_finish, filament_exist still true.
        let afterUnload = channel("preload_finish", action: "unload_finish")
        #expect(actions(afterUnload, sensor: true, bay(materialSet: true)) == [.load, .eject])
        #expect(actions(afterUnload, sensor: true, bay(materialSet: false)) == [.setFilament, .eject])
    }

    @Test func afterTheBayEjectsNothingIsOffered() {
        // 20:57:09 wait_insert, filament_detected false, filament_exist false.
        #expect(actions(channel("wait_insert", detected: false), sensor: false, bay(hasFilament: false)) == [])
    }

    @Test func pushingFilamentInOffersLoadOnlyOncePreloaded() {
        // 21:47:16 detected true while the state is still wait_insert; 21:47:18 preload_feeding;
        // 21:47:43 preload_finish. filament_exist is already true from 21:47:16.
        #expect(actions(channel("wait_insert"), sensor: true, bay()) == [.eject])
        #expect(actions(channel("preload_feeding"), sensor: true, bay()) == [.eject])
        #expect(actions(channel("preload_finish"), sensor: true, bay()) == [.load, .eject])
    }

    @Test func theFeederSensorNeverMakesAnEmptyHeadLoaded() {
        // 21:47:16 to 21:52:01: T4 empty, filament_exist[3] true. Never "Unload".
        for state in ["preload_finish", "load_fail", "wait_insert", "preload_feeding"] {
            #expect(!actions(channel(state), sensor: true, bay()).contains(.unload), "\(state)")
        }
    }

    @Test func aFailedLoadWithFilamentAtTheFeederOffersLoadAgain() {
        // 21:05:05 load_fail, filament_detected true.
        #expect(actions(channel("load_fail", action: "load_fail"), sensor: true, bay(materialSet: true)) == [.load, .eject])
        #expect(actions(channel("load_fail", action: "load_fail"), sensor: true, bay(materialSet: false)) == [.setFilament, .eject])
    }

    @Test func aLoadedHeadOffersUnloadWhateverTheSensorSays() {
        // 21:52:01 load_finish.
        #expect(actions(channel("load_finish", action: "load_finish"), sensor: false, bay()) == [.unload])
        #expect(actions(channel("load_finish", action: "load_finish"), sensor: true, nil) == [.unload])
    }

    @Test func aStaleLoadFinishActionOnAnEmptyHeadOffersLoadNotUnload() {
        #expect(actions(channel("preload_finish", action: "load_finish"), sensor: false, nil) == [.load])
    }

    // MARK: - Eject and a loaded toolhead (live pass 2026-12-01)

    @Test func aLoadedToolheadHidesEjectForItsBay() {
        #expect(!actions(channel("load_finish"), sensor: true, bay(motion: .following)).contains(.eject))
        #expect(!actions(nil, sensor: true, bay()).contains(.eject))
    }

    @Test func anUnloadedToolheadOffersEjectForItsBay() {
        #expect(actions(channel("preload_finish"), sensor: true, bay(motion: .following)).contains(.eject))
    }

    @Test func aBayFeedingNoToolheadOffersEjectWhateverTheChannelSays() {
        let free = AceBay(
            lane: 1, hasFilament: true, motion: .idle, isBlocked: false, error: nil,
            tagUID: nil, tagMaterial: nil, tagBrand: nil, tagColorHex: nil, materialSet: true, toolhead: nil
        )
        #expect(!FeedControlsPlan.feedsLoadedHead(bay: free, channel: channel("load_finish"), sensorLoaded: true, sharesHead: false))
    }

    @Test func onASharedHeadOnlyTheMovingBayIsInTheLoadedHead() {
        let loaded = channel("load_finish")
        #expect(!FeedControlsPlan.feedsLoadedHead(bay: bay(motion: .idle), channel: loaded, sensorLoaded: true, sharesHead: true))
        #expect(FeedControlsPlan.feedsLoadedHead(bay: bay(motion: .following), channel: loaded, sensorLoaded: true, sharesHead: true))
        #expect(FeedControlsPlan.actions(
            channel: loaded, sensorLoaded: true, bay: bay(motion: .idle), activity: .idle, running: false, sharesHead: true
        ) == [.unload, .eject])
    }

    // MARK: - No channel state

    @Test func withoutAChannelTheSensorDecides() {
        #expect(actions(nil, sensor: true, nil) == [.unload])
        #expect(actions(nil, sensor: false, nil) == [])
        #expect(actions(nil, sensor: false, bay()) == [.load, .eject])
    }

    @Test func aChannelWithoutAStateFallsBackToTheSensorAndTheDetector() {
        #expect(actions(channel(""), sensor: true, bay()) == [.unload])
        #expect(actions(channel(""), sensor: false, nil) == [.load])
        #expect(actions(channel("", detected: false), sensor: false, nil) == [])
    }

    @Test func anEmptyBayOffersNoEjectAndNoLoad() {
        #expect(actions(channel("wait_insert", detected: false), bay(hasFilament: false)) == [])
    }

    // MARK: - Stop, prints, running

    @Test func aMovingBayOffersStopWhenNoFeedRuns() {
        for motion in [AceBayMotion.loading, .feeding, .unloading, .rollingBack] {
            #expect(actions(channel("preload_feeding"), bay(motion: motion)).contains(.stop))
        }
        #expect(!actions(channel("preload_finish"), bay(motion: .following)).contains(.stop))
        #expect(!actions(channel("preload_finish"), bay()).contains(.stop))
    }

    @Test func aPrintOffersOnlyStop() {
        #expect(actions(channel("load_finish"), sensor: true, bay(), activity: .printing(percent: 40)) == [])
        #expect(actions(channel("preload_finish"), bay(), activity: .paused(percent: nil)) == [])
        #expect(actions(channel("preload_feeding"), bay(motion: .feeding), activity: .printing(percent: nil)) == [.stop])
    }

    @Test func aRunningFeedWithAnIdleLaneOffersNothing() {
        #expect(actions(channel("load_finish"), sensor: true, bay(), running: true) == [])
    }

    @Test func aRunningFeedOnTheBaysToolheadOffersNoStopEvenWithAMovingLane() {
        // A Load or Unload holds Klipper's G-code queue; a Stop would wait behind it.
        #expect(actions(channel("load_finish"), sensor: true, bay(motion: .unloading), running: true) == [])
        #expect(actions(channel("load_feeding", action: "load_feeding"), sensor: false, bay(motion: .feeding)) == [])
    }

    @Test func anInFlightEjectKeepsStopButHidesTheFeedActions() {
        for motion in [AceBayMotion.unloading, .rollingBack] {
            #expect(FeedControlsPlan.actions(
                channel: channel("preload_finish"), sensorLoaded: false, bay: bay(motion: motion),
                activity: .idle, running: false, ejecting: true
            ) == [.stop])
        }
        #expect(FeedControlsPlan.actions(
            channel: channel("preload_finish"), sensorLoaded: false, bay: bay(), activity: .idle, running: false, ejecting: true
        ) == [])
    }

    @Test func aMovingPhaseCountsAsRunningAndOffersNoFeedAction() {
        #expect(actions(channel("load_feeding", action: "load_feeding"), bay(motion: .feeding)) == [])
        #expect(actions(channel("unload_doing", action: "unload_doing"), sensor: true, nil) == [])
    }

    @Test func runningIsTrackedOrReportedMoving() {
        let idle = channel("preload_finish")
        #expect(FeedControlsPlan.isRunning(channel: idle, tracked: true))
        #expect(FeedControlsPlan.isRunning(channel: channel("load_feeding", action: "load_feeding"), tracked: false))
        #expect(FeedControlsPlan.isRunning(channel: channel("unload_doing", action: "unload_feeding"), tracked: false))
        #expect(!FeedControlsPlan.isRunning(channel: channel("load_fail", action: "load_fail"), tracked: false))
        #expect(!FeedControlsPlan.isRunning(channel: nil, tracked: false))
    }

    @Test func headLoadedPrefersTheChannel() {
        #expect(FeedControlsPlan.headLoaded(channel: channel("load_finish"), sensorLoaded: false))
        #expect(!FeedControlsPlan.headLoaded(channel: channel("preload_finish"), sensorLoaded: true))
        #expect(FeedControlsPlan.headLoaded(channel: nil, sensorLoaded: true))
        #expect(FeedControlsPlan.headLoaded(channel: channel(""), sensorLoaded: true))
    }
}
