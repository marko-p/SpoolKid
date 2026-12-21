//
//  MultiAcePrinterServiceTests.swift
//  SpoolKidTests
//
//  Purpose: Load, Unload, Eject, dryer and batch actions on a U1 running
//  multiACE, judged by the `ace` object's state. Values follow the live
//  capture of 2026-12-16.
//

import Foundation
import Testing
@testable import SpoolKid

@MainActor
struct MultiAcePrinterServiceTests {
    private nonisolated static var idleDryer: [String: Any] {
        ["status": "stop", "target_temp": 0, "duration": 0, "remain_time": 0, "state": "idle", "fault": ""]
    }

    private static func slots(emptySlot: Int? = nil) -> [[String: Any]] {
        (0..<4).map { (index: Int) -> [String: Any] in
            ["index": index, "status": index == emptySlot ? "empty" : "ready", "sku": "", "material": "PETG",
             "subtype": "", "rfid": 0, "brand": "", "color": [255, 255, 255], "uid": "", "tag_format": "",
             "ident_src": ""]
        }
    }

    private static func aces(connected: Bool = true, dryer: [String: Any] = idleDryer, emptySlot: Int? = nil) -> [[String: Any]] {
        [
            ["idx": 0, "connected": false, "unit_present": false, "unit_name": "", "slots": [[String: Any]]()],
            ["idx": 1, "connected": connected, "unit_present": true, "unit_name": "", "model": "ACE 2 Pro (ace2k)",
             "temp": 23.2, "humidity": 19.3, "caps": ["has_humidity": true, "has_dryer": true],
             "auto_dry": ["enabled": false, "rh_start": 45.0, "rh_end": 35.0, "temp": 50, "master": -1, "add_time": 60],
             "auto_dry_running": false, "dryer_status": dryer, "slots": slots(emptySlot: emptySlot)],
        ]
    }

    private static func headSource(_ heads: [Int]) -> [String: Any] {
        Dictionary(uniqueKeysWithValues: heads.map { head in
            ("\(head)", ["ace_index": 1, "slot": head, "type": "PETG", "color": "FFFFFF", "brand": "AzureFilm", "subtype": "Basic"] as [String: Any])
        })
    }

    private static func ace(mode: String = "multi", heads: [Int] = [0, 1, 2, 3], loading: [Int] = [],
                            swap: Bool = false, manual: [Int] = []) -> [String: Any] {
        ["api_version": 1, "mode": mode, "head_manual": Dictionary(uniqueKeysWithValues: manual.map { ("\($0)", true) }), "spool_mode": "spoolman", "spools": [String: Any](),
         "spool_binding": [String: Any](), "head_source": headSource(heads),
         "head_loading": Dictionary(uniqueKeysWithValues: (0..<4).map { ("\($0)", loading.contains($0)) }),
         "swap_in_progress": swap, "unload_all_active": false, "aces": aces()]
    }

    private static func channel(_ action: String, state: String) -> [String: Any] {
        ["channel_action_state": action, "channel_error": NSNull(), "filament_detected": true, "channel_state": state]
    }

    private func connect(_ status: [String: Any], sleep: @escaping (Duration) async -> Void = { try? await Task.sleep(for: $0) })
        async -> (PrinterService, FakeTransport) {
        let fake = FakeTransport()
        fake.replies["printer.info"] = ["software_version": "2.0.0-paxx12-24"]
        fake.replies["printer.objects.subscribe"] = ["status": status]
        let printer = PrinterService(
            printer: .fixture(address: "http://192.168.1.50"), defaults: UserDefaults(suiteName: UUID().uuidString)!,
            makeTransport: { _ in fake }, fetchText: { _, _ in nil }, readCredentials: { nil },
            writeCredentials: { _ in true }, pause: {}, sleep: sleep
        )
        printer.keepAwake = { _ in }
        await printer.connect()
        return (printer, fake)
    }

    private func push(_ fake: FakeTransport, _ update: [String: Any]) {
        fake.onNotification?("notify_status_update", [update, 1.0])
    }

    private func waitForScripts(_ fake: FakeTransport, _ count: Int) async {
        for _ in 0..<500 where fake.scripts.count < count { try? await Task.sleep(for: .milliseconds(10)) }
    }

    @Test func loadSendsAceLoadHead() async {
        let (printer, fake) = await connect(["ace": Self.ace()])
        let load = Task { await printer.load(toolhead: 2) }
        await waitForScripts(fake, 1)
        #expect(fake.scripts.last == "ACE_LOAD_HEAD HEAD=2 ACE=1 SLOT=2")
        push(fake, ["ace": ["head_loading": ["2": true]]])
        push(fake, ["ace": ["head_loading": ["2": false]],
                    "filament_feed right": ["extruder2": Self.channel("load_finish", state: "load_finish")]])
        #expect(await load.value == .done)
    }

    @Test func loadDoesNotFinishBeforeTheHeadWasSeenLoading() async {
        let (printer, fake) = await connect(["ace": Self.ace()], sleep: { _ in try? await Task.sleep(for: .milliseconds(200)) })
        let load = Task { await printer.load(toolhead: 2) }
        await waitForScripts(fake, 1)
        push(fake, ["filament_feed right": ["extruder2": Self.channel("load_finish", state: "load_finish")]])
        guard case .notConfirmed = await load.value else {
            Issue.record("a stale loaded state ended the load")
            return
        }
    }

    @Test func loadFailsOnAConsoleLineNamingTheHead() async {
        let (printer, fake) = await connect(["ace": Self.ace()])
        let load = Task { await printer.load(toolhead: 2) }
        await waitForScripts(fake, 1)
        push(fake, ["ace": ["head_loading": ["2": true]]])
        fake.onNotification?("notify_gcode_response", ["// [multiACE] load failed for HEAD=2: no filament"])
        push(fake, ["ace": ["head_loading": ["2": false]]])
        #expect(await load.value == .failed("[multiACE] load failed for HEAD=2: no filament"))
    }

    @Test func loadRefusedWithoutFeeder() async {
        let (printer, fake) = await connect(["ace": Self.ace(mode: "head", heads: [0, 2, 3])])
        let outcome = await printer.load(toolhead: 1)
        #expect(outcome == .failed("SpoolKid can't tell which ACE bay feeds this toolhead. Load it from the bay instead."))
        #expect(fake.scripts.isEmpty)
    }

    @Test func loadRefusedDuringSwap() async {
        let (printer, fake) = await connect(["ace": Self.ace(swap: true)])
        guard case .failed = await printer.load(toolhead: 2) else {
            Issue.record("a swap in progress did not refuse the load")
            return
        }
        #expect(fake.scripts.isEmpty)
    }

    @Test func loadRefusedWhileTheHeadIsLoading() async {
        let (printer, fake) = await connect(["ace": Self.ace(loading: [2])])
        guard case .failed = await printer.load(toolhead: 2) else {
            Issue.record("a head that is loading did not refuse the load")
            return
        }
        #expect(fake.scripts.isEmpty)
    }

    @Test func unloadDoneWhenHeadSourceClears() async {
        let (printer, fake) = await connect(["ace": Self.ace(),
                                             "filament_feed right": ["extruder2": Self.channel("load_finish", state: "load_finish")]])
        let unload = Task { await printer.unload(toolhead: 2) }
        await waitForScripts(fake, 1)
        #expect(fake.scripts.last == "ACE_UNLOAD_HEAD HEAD=2")
        push(fake, ["ace": ["head_source": Self.headSource([0, 1, 3])],
                    "filament_feed right": ["extruder2": Self.channel("unload_finish", state: "preload_finish")]])
        #expect(await unload.value == .done)
    }

    @Test func ejectSendsAceEjectAndWaitsForEmpty() async {
        let (printer, fake) = await connect(["ace": Self.ace()])
        let unit = printer.ace.units[0]
        let eject = Task { await printer.eject(unit.bays[3], of: unit) }
        await waitForScripts(fake, 1)
        #expect(fake.scripts.last == "ACE_EJECT ACE=1 SLOT=3")
        push(fake, ["ace": ["aces": Self.aces(emptySlot: 3)]])
        #expect(await eject.value == .done)
    }

    @Test func ejectRefusedWithoutSlot() async {
        let (printer, fake) = await connect(["ace": Self.ace()])
        let unit = printer.ace.units[0]
        var bay = unit.bays[3]
        bay.slot = nil
        guard case .failed = await printer.eject(bay, of: unit) else {
            Issue.record("an eject without a slot was sent")
            return
        }
        #expect(fake.scripts.isEmpty)
    }

    @Test func loadFailureBeatsAStaleLoadedState() async {
        let (printer, fake) = await connect(["ace": Self.ace(),
                                             "filament_feed right": ["extruder2": Self.channel("load_finish", state: "load_finish")]])
        let load = Task { await printer.load(toolhead: 2) }
        await waitForScripts(fake, 1)
        push(fake, ["ace": ["head_loading": ["2": true]]])
        fake.onNotification?("notify_gcode_response", ["// [multiACE] load failed for HEAD=2: no filament"])
        push(fake, ["ace": ["head_loading": ["2": false]]])
        #expect(await load.value == .failed("[multiACE] load failed for HEAD=2: no filament"))
    }

    @Test func ejectIgnoresUnlinkedUnit() async {
        let (printer, fake) = await connect(["ace": Self.ace()], sleep: { _ in try? await Task.sleep(for: .milliseconds(150)) })
        let unit = printer.ace.units[0]
        let eject = Task { await printer.eject(unit.bays[3], of: unit) }
        await waitForScripts(fake, 1)
        push(fake, ["ace": ["aces": Self.aces(connected: false, emptySlot: 3)]])
        guard case .notConfirmed = await eject.value else {
            Issue.record("an unlinked unit's empty bays settled the eject")
            return
        }
    }

    @Test func dryStartAndStop() async {
        let (printer, fake) = await connect(["ace": Self.ace()])
        let unit = printer.ace.units[0]
        let start = Task { await printer.startDrying(unit, tempC: 55, minutes: 240) }
        await waitForScripts(fake, 1)
        #expect(fake.scripts.last == "ACE_DRY ACE=1 TEMP=55 DURATION=240")
        let drying: [String: Any] = ["status": "drying", "target_temp": 55, "duration": 240, "remain_time": 14400,
                                     "state": "heating", "fault": ""]
        push(fake, ["ace": ["aces": Self.aces(dryer: drying)]])
        #expect(await start.value == .done)

        let stop = Task { await printer.stopDrying(printer.ace.units[0]) }
        await waitForScripts(fake, 2)
        #expect(fake.scripts.last == "ACE_STOP_DRYING ACE=1")
        let cooldown: [String: Any] = ["status": "stop", "target_temp": 0, "duration": 0, "remain_time": 0,
                                       "state": "cooldown", "fault": ""]
        push(fake, ["ace": ["aces": Self.aces(dryer: cooldown)]])
        #expect(await stop.value == .done)
    }

    @Test func batchLoadRunsHeadsInOrderWithoutAutoFeedingBatch() async {
        let (printer, fake) = await connect(["ace": Self.ace()])
        let batch = Task { await printer.runBatch(.load, toolheads: [1, 0]) }
        for head in [0, 1] {
            await waitForScripts(fake, head + 1)
            push(fake, ["ace": ["head_loading": ["\(head)": true]]])
            push(fake, ["ace": ["head_loading": ["\(head)": false]],
                        "filament_feed left": ["extruder\(head)": Self.channel("load_finish", state: "load_finish")]])
        }
        #expect(await batch.value == .done)
        #expect(fake.scripts == ["ACE_LOAD_HEAD HEAD=0 ACE=1 SLOT=0", "ACE_LOAD_HEAD HEAD=1 ACE=1 SLOT=1"])
        #expect(!fake.scripts.contains { $0.contains("AUTO_FEEDING_BATCH") })
        #expect(printer.runningFeed.isEmpty)
    }

    @Test func ace2kPathUnchanged() async {
        let (printer, fake) = await connect([:], sleep: { _ in try? await Task.sleep(for: .milliseconds(100)) })
        _ = await printer.load(toolhead: 0)
        #expect(fake.scripts == ["AUTO_FEEDING EXTRUDER=0 LOAD=1"])
    }

    private static let identityRejection = "[print_task_config] filament_spool_id, is configured, use FORCE=1 to overwrite"

    /// A short grace instead of two seconds; every other wait is real.
    private static func shortGrace(_ duration: Duration) async {
        try? await Task.sleep(for: duration == .seconds(2) ? .milliseconds(150) : duration)
    }

    @Test func loadRejectedButFinishedWithinTheGraceIsDone() async {
        let (printer, fake) = await connect(["ace": Self.ace()], sleep: Self.shortGrace)
        fake.rejectScript = { _ in MoonrakerError.rejected(Self.identityRejection) }
        let load = Task { await printer.load(toolhead: 2) }
        await waitForScripts(fake, 1)
        push(fake, ["ace": ["head_loading": ["2": true]]])
        push(fake, ["ace": ["head_loading": ["2": false]],
                    "filament_feed right": ["extruder2": Self.channel("load_finish", state: "load_finish")]])
        #expect(await load.value == .done)
    }

    @Test func loadRejectedAndNeverFinishedFailsWithTheReason() async {
        let (printer, fake) = await connect(["ace": Self.ace()], sleep: Self.shortGrace)
        fake.rejectScript = { _ in MoonrakerError.rejected(Self.identityRejection) }
        #expect(await printer.load(toolhead: 2) == .failed(Self.identityRejection))
    }

    @Test func ace2kRejectionStillFailsAtOnce() async {
        let (printer, fake) = await connect([:], sleep: { duration in
            if duration == .seconds(2) { Issue.record("an ace2k rejection waited a grace") }
            try? await Task.sleep(for: duration)
        })
        fake.rejectScript = { _ in MoonrakerError.rejected("Printer busy") }
        #expect(await printer.load(toolhead: 0) == .failed("Printer busy"))
    }

    // MARK: - Final review

    @Test func normalModeLoadKeepsTheStockPath() async {
        let (printer, fake) = await connect(["ace": Self.ace(mode: "normal", heads: [])], sleep: { _ in try? await Task.sleep(for: .milliseconds(100)) })
        _ = await printer.load(toolhead: 1)
        _ = await printer.unload(toolhead: 1)
        #expect(fake.scripts == ["AUTO_FEEDING EXTRUDER=1 LOAD=1", "AUTO_FEEDING EXTRUDER=1 UNLOAD=1"])
    }

    @Test func manualHeadKeepsTheStockPath() async {
        let (printer, fake) = await connect(["ace": Self.ace(mode: "head", heads: [0, 1, 3], manual: [2])],
                                            sleep: { _ in try? await Task.sleep(for: .milliseconds(100)) })
        _ = await printer.load(toolhead: 2)
        _ = await printer.unload(toolhead: 2)
        #expect(fake.scripts == ["AUTO_FEEDING EXTRUDER=2 LOAD=1", "AUTO_FEEDING EXTRUDER=2 UNLOAD=1"])
    }

    @Test func mixedBatchSendsStockBatchForTheManualHeadOnly() async {
        let (printer, fake) = await connect(["ace": Self.ace(mode: "head", heads: [0, 1, 3], manual: [2])],
                                            sleep: { _ in try? await Task.sleep(for: .milliseconds(50)) })
        _ = await printer.runBatch(.load, toolheads: [0, 2])
        #expect(fake.scripts.first == PrinterCommands.batchStart)
        #expect(fake.scripts.contains { $0.contains("EXTRUDER=2") })
        #expect(!fake.scripts.contains { $0.hasPrefix("ACE_LOAD_HEAD HEAD=2") })
    }

    @Test func bayLoadNamesItsOwnUnitAndSlot() async {
        // Two units both feed head 1 and the status names no source: the head's own Load can't pick.
        var status = Self.ace(heads: [0, 2, 3])
        var first = Self.aces()[1]
        first["idx"] = 0
        status["aces"] = [first, Self.aces()[1]]
        let (printer, fake) = await connect(["ace": status])
        let refused = await printer.load(toolhead: 1)
        guard case .failed = refused else {
            Issue.record("an ambiguous head's own Load was sent")
            return
        }
        #expect(fake.scripts.isEmpty)
        let key = AceBayKey(unit: printer.ace.units[1].object, lane: 2)
        #expect(printer.ace.units.count == 2)
        let load = Task { await printer.load(toolhead: 1, from: key) }
        await waitForScripts(fake, 1)
        #expect(fake.scripts.last == "ACE_LOAD_HEAD HEAD=1 ACE=1 SLOT=1")
        push(fake, ["ace": ["head_loading": ["1": true]]])
        push(fake, ["ace": ["head_loading": ["1": false]],
                    "filament_feed left": ["extruder1": Self.channel("load_finish", state: "load_finish")]])
        #expect(await load.value == .done)
    }

    @Test func aNeutralLineNamingTheHeadDoesNotFailTheLoad() async {
        let (printer, fake) = await connect(["ace": Self.ace()])
        let load = Task { await printer.load(toolhead: 2) }
        await waitForScripts(fake, 1)
        push(fake, ["ace": ["head_loading": ["2": true]]])
        fake.onNotification?("notify_gcode_response", ["// [multiACE] loading HEAD=2 from ACE 1 slot 2"])
        push(fake, ["ace": ["head_loading": ["2": true]]])
        #expect(printer.runningFeed.contains(2))
        push(fake, ["ace": ["head_loading": ["2": false]],
                    "filament_feed right": ["extruder2": Self.channel("load_finish", state: "load_finish")]])
        #expect(await load.value == .done)
    }

    @Test func aMarkedErrorLineFailsTheLoad() async {
        let (printer, fake) = await connect(["ace": Self.ace()])
        let load = Task { await printer.load(toolhead: 2) }
        await waitForScripts(fake, 1)
        fake.onNotification?("notify_gcode_response", ["!! [multiACE] HEAD=2 stopped"])
        push(fake, ["ace": ["head_loading": ["2": true]]])
        #expect(await load.value == .failed("[multiACE] HEAD=2 stopped"))
    }

    @Test func consoleLineMatchesTheWireHeadOnly() {
        #expect(PrinterService.multiAceLine("[multiACE] load failed for HEAD=2", concerns: 2))
        #expect(!PrinterService.multiAceLine("[multiACE] load failed for HEAD=3", concerns: 2))
        #expect(!PrinterService.multiAceLine("[multiACE] load failed for HEAD=21", concerns: 2))
        // A Tn name is not read: the printer's tool numbering is not known.
        #expect(!PrinterService.multiAceLine("[multiACE] load failed for T3", concerns: 2))
        #expect(!PrinterService.multiAceLine("[multiACE] load failed for T2", concerns: 2))
        #expect(PrinterService.readsAsError("Load FAILED"))
        #expect(PrinterService.readsAsError("Error: jam"))
        #expect(!PrinterService.readsAsError("loading head"))
    }

    @Test func multiAceNamesHeadsOneBased() {
        // multiACE writes heads 1-based in words: "head 4" is toolhead 3.
        #expect(PrinterService.multiAceLine("[multiACE] Head 4 unloaded successfully", concerns: 3))
        #expect(PrinterService.multiAceLine("[multiACE] Loading head 4 from MMU 2 / Slot 4...", concerns: 3))
        #expect(PrinterService.multiAceLine("[multiACE] Unloading head 4 (MMU 2 / Slot 4)...", concerns: 3))
        #expect(PrinterService.multiAceLine("[multiACE] head 4: custom tip form", concerns: 3))
        #expect(PrinterService.multiAceLine("[multiACE] HEAD=3 loaded", concerns: 3))
        // Word boundaries: "head 4" is not "head 40", and "head 40" is not head 3.
        #expect(!PrinterService.multiAceLine("[multiACE] Loading head 4 from MMU 2", concerns: 39))
        #expect(!PrinterService.multiAceLine("[multiACE] Loading head 40 from MMU 4", concerns: 3))
        #expect(PrinterService.multiAceLine("[multiACE] Loading head 40 from MMU 4", concerns: 39))
    }

    @Test func informationalMultiAceLinesDoNotFailAFeed() async {
        let (printer, fake) = await connect(["ace": Self.ace()])
        let load = Task { await printer.load(toolhead: 2) }
        await waitForScripts(fake, 1)
        push(fake, ["ace": ["head_loading": ["2": true]]])
        fake.onNotification?("notify_gcode_response", ["// [multiACE] Loading head 3 from MMU 1 / Slot 3..."])
        fake.onNotification?("notify_gcode_response", ["// MMU 1: feed slot 3 ended (blocked) after 25 mm"])
        fake.onNotification?("notify_gcode_response", ["// [multiACE] Head 3 unloaded successfully"])
        push(fake, ["ace": ["head_loading": ["2": true]]])
        #expect(printer.runningFeed.contains(2))
        push(fake, ["ace": ["head_loading": ["2": false]],
                    "filament_feed right": ["extruder2": Self.channel("load_finish", state: "load_finish")]])
        #expect(await load.value == .done)
    }

    @Test func aMarkedOneBasedHeadLineFailsTheLoad() async {
        let (printer, fake) = await connect(["ace": Self.ace()])
        let load = Task { await printer.load(toolhead: 2) }
        await waitForScripts(fake, 1)
        fake.onNotification?("notify_gcode_response", ["!! [multiACE] head 3 load failed"])
        push(fake, ["ace": ["head_loading": ["2": true]]])
        #expect(await load.value == .failed("[multiACE] head 3 load failed"))
    }

    @Test func aRepeatFailureWithTheSameCodeIsSeen() async {
        let failed: [String: Any] = ["channel_action_state": "load_fail", "channel_error": "jam", "filament_detected": true, "channel_state": "preload_finish"]
        let (printer, fake) = await connect(["ace": Self.ace(), "filament_feed right": ["extruder2": failed]])
        let load = Task { await printer.load(toolhead: 2) }
        await waitForScripts(fake, 1)
        push(fake, ["filament_feed right": ["extruder2": Self.channel("load_feeding", state: "preload_finish")]])
        push(fake, ["filament_feed right": ["extruder2": failed]])
        #expect(await load.value == .failed("jam"))
    }

    @Test func unloadRejectionSettlesFailedAfterTheGrace() async {
        let (printer, fake) = await connect(["ace": Self.ace()], sleep: Self.shortGrace)
        fake.rejectScript = { _ in MoonrakerError.rejected("Printer busy") }
        #expect(await printer.unload(toolhead: 2) == .failed("Printer busy"))
    }

    @Test func autoDryOnAnAce2kUnitHasItsOwnMessage() async {
        let unit = AceUnit(object: "ace2k a", name: "a", isLinked: true, chamberC: nil, humidity: nil,
                           dryer: AceDryer(state: .idle, targetC: nil, remainingMinutes: nil, durationMinutes: nil,
                                           fault: nil, mode: nil, humidityAllowed: false, lastTempC: nil, lastMinutes: nil),
                           bays: [])
        let (printer, fake) = await connect([:])
        #expect(await printer.setAutoDry(unit, enabled: true, rhStart: 45, rhEnd: 35, tempC: 50) == .failed("This ACE has no auto-dry."))
        #expect(fake.scripts.isEmpty)
    }

    @Test func dryerSheetOpensAtEachFirmwaresDefaults() async {
        let (printer, _) = await connect(["ace": Self.ace()])
        let multi = AceDryerContent.startingProfile(printer.ace.units[0])
        #expect(multi.tempC == 55 && multi.minutes == 240)
        let ace2k = AceUnit(object: "ace2k a", name: "a", isLinked: true, chamberC: nil, humidity: nil,
                            dryer: AceDryer(state: .idle, targetC: nil, remainingMinutes: nil, durationMinutes: nil,
                                            fault: nil, mode: nil, humidityAllowed: false, lastTempC: nil, lastMinutes: nil),
                            bays: [])
        let stock = AceDryerContent.startingProfile(ace2k)
        #expect(stock.tempC == 45 && stock.minutes == 360)
    }
}
