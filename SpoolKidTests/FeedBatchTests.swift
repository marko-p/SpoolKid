//
//  FeedBatchTests.swift
//  SpoolKidTests
//
//  Purpose: The batch Load and Unload rules. The command shapes and the
//  channel states come from the U1 screen's own batch runs captured on
//  2026-12-02 (.planning/2026-12-02-batch-feed/u1-batch-protocol.md).
//

import Testing
@testable import SpoolKid

struct FeedBatchTests {
    private func channel(_ state: String, action: String = "idle", detected: Bool = true) -> FeedChannel {
        FeedChannel(action: action, error: "ok", filamentDetected: detected, state: state)
    }

    /// The U1 screen sends an unload's doing stage itself (live pass
    /// 2026-12-03), so a step counts as started by a state of its own kind
    /// that is neither a finish nor a failure.
    @Test func aStepIsStartedOnlyByItsOwnActivity() {
        let steps = FeedBatch.steps(.unload, toolheads: [0])
        let doing = steps[1]
        #expect(doing.isStarted(by: "unload_doing"))
        #expect(!doing.isStarted(by: "unload_heat_finish"))
        #expect(!doing.isStarted(by: "unload_finish"))
        #expect(!doing.isStarted(by: "unload_fail"))
        let load = FeedBatch.steps(.load, toolheads: [0])[0]
        #expect(load.isStarted(by: "load_picking"))
        #expect(!load.isStarted(by: "load_fail"))
        #expect(!load.isStarted(by: "unload_finish"))
        #expect(!steps[0].isStarted(by: "load_finish"))
    }

    private func bay(materialSet: Bool? = true) -> AceBay {
        AceBay(
            lane: 1, hasFilament: true, motion: .idle, isBlocked: false, error: nil,
            tagUID: nil, tagMaterial: nil, tagBrand: nil, tagColorHex: nil,
            materialSet: materialSet, toolhead: 0
        )
    }

    // MARK: - Steps

    @Test func loadStepsNameTheNextChosenToolhead() {
        let steps = FeedBatch.steps(.load, toolheads: [2, 0])
        #expect(steps.map(\.toolhead) == [0, 2])
        #expect(steps.map(\.gcode) == [
            "AUTO_FEEDING_BATCH ACTION=DOING EXTRUDER=0 NEXT_EXTRUDER=2 LOAD=1",
            "AUTO_FEEDING_BATCH ACTION=DOING EXTRUDER=2 LOAD=1",
        ])
        #expect(steps.map(\.finish) == ["load_finish", "load_finish"])
        #expect(steps.allSatisfy { $0.activePrefix == "load_" })
    }

    @Test func unloadStepsArePrepareThenDoing() {
        let steps = FeedBatch.steps(.unload, toolheads: [0, 2])
        #expect(steps.map(\.toolhead) == [0, 0, 2, 2])
        #expect(steps.map(\.gcode) == [
            "AUTO_FEEDING_BATCH ACTION=DOING STAGE=prepare EXTRUDER=0 NEXT_EXTRUDER=2 UNLOAD=1",
            "AUTO_FEEDING_BATCH ACTION=DOING STAGE=doing EXTRUDER=0 UNLOAD=1",
            "AUTO_FEEDING_BATCH ACTION=DOING STAGE=prepare EXTRUDER=2 UNLOAD=1",
            "AUTO_FEEDING_BATCH ACTION=DOING STAGE=doing EXTRUDER=2 UNLOAD=1",
        ])
        #expect(steps.map(\.finish) == ["unload_heat_finish", "unload_finish", "unload_heat_finish", "unload_finish"])
        #expect(steps.map(\.endsToolhead) == [false, true, false, true])
    }

    @Test func noToolheadsMeansNoSteps() {
        #expect(FeedBatch.steps(.load, toolheads: []).isEmpty)
    }

    // MARK: - Eligibility

    @Test func eligibilityFollowsTheSheet() {
        let loaded = channel("load_finish", action: "load_finish")
        let waiting = channel("preload_finish", action: "unload_finish")
        func eligible(_ kind: FeedBatchKind, _ channel: FeedChannel, bay: AceBay? = nil, activity: PrinterActivity = .idle, running: Bool = false) -> Bool {
            FeedBatch.isEligible(kind, channel: channel, sensorLoaded: false, bay: bay, activity: activity, running: running)
        }
        #expect(eligible(.unload, loaded))
        #expect(!eligible(.load, loaded))
        #expect(eligible(.load, waiting, bay: bay()))
        #expect(!eligible(.unload, waiting, bay: bay()))
        // The printer refuses a load whose lane material is unset: the sheet offers Set Filament.
        #expect(!eligible(.load, waiting, bay: bay(materialSet: false)))
        #expect(!eligible(.unload, loaded, activity: .printing(percent: 10)))
        #expect(!eligible(.unload, loaded, running: true))
        #expect(!eligible(.load, channel("wait_insert", detected: false)))
    }

    /// Why a toolhead shows a dash in the mode (live pass 2026-12-03: two
    /// lanes with unread material were left out without a word).
    @Test func exclusionReasons() {
        let loaded = channel("load_finish", action: "load_finish")
        let waiting = channel("preload_finish", action: "unload_finish")
        func reason(_ kind: FeedBatchKind, _ channel: FeedChannel, bay: AceBay? = nil, running: Bool = false) -> String? {
            FeedBatch.exclusionReason(kind, channel: channel, sensorLoaded: false, bay: bay, activity: .idle, running: running)
        }
        #expect(reason(.load, waiting, bay: bay()) == nil)
        #expect(reason(.unload, loaded) == nil)
        #expect(reason(.load, waiting, bay: bay(materialSet: false)) == "Set filament first")
        #expect(reason(.load, loaded) == "Already loaded")
        #expect(reason(.load, channel("wait_insert", detected: false)) == "No filament")
        #expect(reason(.unload, waiting, bay: bay()) == "Not loaded")
        #expect(reason(.unload, loaded, running: true) == "Busy")
    }

    // MARK: - Step labels

    @Test func stepLabels() {
        #expect(FeedBatch.stepLabel(action: "load_homing") == "Preparing")
        #expect(FeedBatch.stepLabel(action: "unload_picking") == "Preparing")
        #expect(FeedBatch.stepLabel(action: "load_heating") == "Heating")
        #expect(FeedBatch.stepLabel(action: "unload_heating") == "Heating")
        #expect(FeedBatch.stepLabel(action: "load_feeding") == "Loading")
        #expect(FeedBatch.stepLabel(action: "load_extruding") == "Loading")
        #expect(FeedBatch.stepLabel(action: "load_flushing") == "Purging")
        #expect(FeedBatch.stepLabel(action: "unload_heat_finish") == "Unloading")
        #expect(FeedBatch.stepLabel(action: "unload_doing") == "Unloading")
        #expect(FeedBatch.stepLabel(action: "load_finish") == nil)
        #expect(FeedBatch.stepLabel(action: "idle") == nil)
    }
}

struct FeedBatchSelectionTests {
    @Test func selectionTogglesOnlyEligible() {
        var selection = FeedBatchSelection(kind: .load)
        selection.toggle(2, eligible: [0, 2])
        selection.toggle(0, eligible: [0, 2])
        selection.toggle(1, eligible: [0, 2])
        #expect(selection.sorted == [0, 2])
        selection.toggle(2, eligible: [0, 2])
        #expect(selection.sorted == [0])
    }

    @Test func selectionDropsToolheadsThatStopQualifying() {
        var selection = FeedBatchSelection(kind: .unload)
        selection.toggle(1, eligible: [1, 3])
        selection.toggle(3, eligible: [1, 3])
        selection.keep(only: [3])
        #expect(selection.sorted == [3])
    }

    @Test func markerStates() {
        typealias M = FeedBatchMarkerState
        var selection = FeedBatchSelection(kind: .load)
        selection.toggle(0, eligible: [0, 2])
        #expect(M.state(toolhead: 0, selection: nil, run: nil, eligible: [0], liveAction: nil) == nil)
        #expect(M.state(toolhead: 0, selection: selection, run: nil, eligible: [0, 2], liveAction: nil) == .ticked)
        #expect(M.state(toolhead: 2, selection: selection, run: nil, eligible: [0, 2], liveAction: nil) == .unticked)
        #expect(M.state(toolhead: 1, selection: selection, run: nil, eligible: [0, 2], liveAction: nil) == .unavailable)

        var run = FeedBatchRun(kind: .load, toolheads: [0, 2, 3])
        run.finished = [0]
        run.current = 2
        #expect(M.state(toolhead: 0, selection: nil, run: run, eligible: [], liveAction: nil) == .done)
        #expect(M.state(toolhead: 2, selection: nil, run: run, eligible: [], liveAction: "load_heating") == .active("Heating"))
        #expect(M.state(toolhead: 3, selection: nil, run: run, eligible: [], liveAction: nil) == .waiting)
        #expect(M.state(toolhead: 1, selection: nil, run: run, eligible: [], liveAction: nil) == nil)
        run.current = nil
        run.outcome = .failed(toolhead: 2, reason: "x")
        #expect(M.state(toolhead: 2, selection: nil, run: run, eligible: [], liveAction: nil) == .failed)
        // Once the batch has ended, a toolhead it never reached was skipped (live pass 2026-12-03).
        #expect(M.state(toolhead: 3, selection: nil, run: run, eligible: [], liveAction: nil) == .skipped)
        run.outcome = .stopped(after: 0)
        #expect(M.state(toolhead: 0, selection: nil, run: run, eligible: [], liveAction: nil) == .done)
        #expect(M.state(toolhead: 2, selection: nil, run: run, eligible: [], liveAction: nil) == .skipped)
    }

    @Test func statusTexts() {
        var run = FeedBatchRun(kind: .load, toolheads: [1, 2])
        run.current = 1
        #expect(FeedBatchText.status(run: run, liveAction: "load_flushing") == "T2 – Purging…")
        #expect(FeedBatchText.status(run: run, liveAction: "idle") == "Waiting for T2…")
        run.stopping = true
        #expect(FeedBatchText.status(run: run, liveAction: "load_flushing") == "Stopping after T2…")
        run.outcome = .done
        #expect(FeedBatchText.status(run: run, liveAction: nil) == "Loaded T2 and T3.")
        run.outcome = .stopped(after: 1)
        #expect(FeedBatchText.status(run: run, liveAction: nil) == "Stopped after T2.")
        run.outcome = .stopped(after: nil)
        #expect(FeedBatchText.status(run: run, liveAction: nil) == "Stopped.")
        run.outcome = .failed(toolhead: 2, reason: "Blocked.")
        #expect(FeedBatchText.status(run: run, liveAction: nil) == "T3 couldn't load: Blocked.")
        run.outcome = .interrupted
        #expect(FeedBatchText.status(run: run, liveAction: nil) == "Lost the printer during the batch. Check the printer's screen.")
        let unload = FeedBatchRun(kind: .unload, toolheads: [0], outcome: .done)
        #expect(FeedBatchText.status(run: unload, liveAction: nil) == "Unloaded T1.")
    }

    @Test func promptsAndButtons() {
        #expect(FeedBatchText.prompt(.load) == "Select toolheads to load")
        #expect(FeedBatchText.prompt(.unload) == "Select toolheads to unload")
        #expect(FeedBatchText.runButton(.load, count: 2) == "Load 2")
        #expect(FeedBatchText.runButton(.unload, count: 0) == "Unload")
        #expect(FeedBatchText.confirmTitle(.load, toolheads: [1, 2]) == "Load T2 and T3?")
        #expect(FeedBatchText.confirmTitle(.unload, toolheads: [0]) == "Unload T1?")
    }
}
