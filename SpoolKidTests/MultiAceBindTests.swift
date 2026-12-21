//
//  MultiAceBindTests.swift
//  SpoolKidTests
//
//  Purpose: Assign binding the spool in multiACE's spool table: the plan from
//  the `ace` state, the bind-then-toolhead order and split outcomes, and the
//  ACE spool offer's SKU fallback. Values follow the live capture of
//  2026-12-16.
//

import Foundation
import Testing
@testable import SpoolKid

@MainActor
struct MultiAceBindTests {
    nonisolated private static let sharedTarget = "spoolman|\(ServerAddress.identity(of: "http://192.168.1.20:7912"))"

    private static func spool(id: Int, vendor: String = "AzureFilm", color: String = "282D2C") -> Spool {
        let filament = Filament(id: 3, name: "Matte Black HS", material: "PETG", vendor: Vendor(id: 1, name: vendor), colorHex: color)
        return Spool(id: id, filament: filament, remainingWeight: 500, initialWeight: 1000, spoolWeight: 200,
                     statusId: nil, externalId: nil, purchaseDate: nil)
    }

    private static func slots() -> [[String: Any]] {
        (0..<4).map { index in
            ["index": index, "status": "ready", "sku": "", "material": "PETG", "subtype": "", "rfid": 0,
             "brand": "", "color": [255, 255, 255], "uid": "", "tag_format": "", "ident_src": ""]
        }
    }

    private static func ace(binding: [String: Any] = ["1_0": "3", "1_1": "4", "1_2": "5"], mode: String = "multi",
                            spoolMode: String = "spoolman", url: String = "http://192.168.1.20:7912",
                            manual: [Int] = [], heads: [Int] = [0, 1, 2, 3]) -> [String: Any] {
        var sources: [String: Any] = [:]
        for head in heads {
            sources["\(head)"] = ["ace_index": 1, "slot": head, "type": "PETG", "color": "FFFFFF", "brand": "AzureFilm", "subtype": "Basic"]
        }
        let unit: [String: Any] = [
            "idx": 1, "connected": true, "unit_present": true, "unit_name": "", "model": "ACE 2 Pro (ace2k)", "temp": 23.2,
            "humidity": 19.3, "caps": ["has_humidity": true], "dryer_status": ["state": "idle", "fault": ""], "slots": slots()
        ]
        return [
            "api_version": 1, "mode": mode, "spool_mode": spoolMode, "spoolman_url": url,
            "spools": ["3": ["spoolman_id": "30"], "4": ["spoolman_id": " 45 "], "5": ["spoolman_id": "31"]],
            "spool_binding": binding, "head_source": sources,
            "head_manual": Dictionary(uniqueKeysWithValues: (0..<4).map { ("\($0)", manual.contains($0)) }),
            "head_feeder": Dictionary(uniqueKeysWithValues: (0..<4).map { ("\($0)", false) }),
            "head_loading": Dictionary(uniqueKeysWithValues: (0..<4).map { ("\($0)", false) }),
            "swap_in_progress": false, "unload_all_active": false,
            "aces": [["idx": 0, "connected": false, "unit_present": false, "unit_name": "", "slots": [[String: Any]]()], unit]
        ]
    }

    private func plan(_ ace: [String: Any], head: Int, spoolID: Int, target: String = MultiAceBindTests.sharedTarget) -> MultiAceBindPlan {
        MultiAceBind.plan(ace: AceStatus.parse(status: ["ace": ace]), toolhead: head, spoolID: spoolID, connectionTarget: target)
    }

    // MARK: Plan

    @Test func findsEntryBySpoolmanIdString() {
        #expect(plan(Self.ace(), head: 1, spoolID: 45)
                == .bind(target: .bay(ace: 1, slot: 1), existingID: "4", clearFirst: nil))
    }

    @Test func newSpoolHasNoEntry() {
        guard case .bind(_, let existing, let clear) = plan(Self.ace(), head: 1, spoolID: 99) else {
            Issue.record("expected a bind")
            return
        }
        #expect(existing == nil)
        #expect(clear == nil)
    }

    @Test func movesBindingFromOtherBay() {
        #expect(plan(Self.ace(), head: 3, spoolID: 30)
                == .bind(target: .bay(ace: 1, slot: 3), existingID: "3", clearFirst: AceBayKeyWire(ace: 1, slot: 0)))
    }

    @Test func otherSpoolman() {
        #expect(plan(Self.ace(url: "http://192.168.1.21:7912"), head: 1, spoolID: 45) == .otherSpoolman)
    }

    @Test func notSpoolmanModeIsNone() {
        #expect(plan(Self.ace(spoolMode: "local"), head: 1, spoolID: 45) == .none)
    }

    @Test func ace2kIsNone() {
        let ace2k = AceStatus.parse(status: [:])
        #expect(MultiAceBind.plan(ace: ace2k, toolhead: 1, spoolID: 45, connectionTarget: Self.sharedTarget) == .none)
    }

    @Test func manualHeadBindsByHead() {
        #expect(plan(Self.ace(manual: [2], heads: [0, 1, 3]), head: 2, spoolID: 99)
                == .bind(target: .head(2), existingID: nil, clearFirst: nil))
    }

    @Test func headWithNoFeederIsNone() {
        #expect(plan(Self.ace(mode: "head", heads: [0, 2, 3]), head: 1, spoolID: 45) == .none)
    }

    // MARK: Service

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

    private func waitForScripts(_ fake: FakeTransport, _ count: Int) async {
        for _ in 0..<500 where fake.scripts.count < count { try? await Task.sleep(for: .milliseconds(10)) }
    }

    /// What the printer reports once head 1 holds spool 45 (AzureFilm PETG 282D2C).
    private static let headOneHoldsSpool: [String: Any] = [
        "filament_type": ["NONE", "PETG", "NONE", "NONE"],
        "filament_vendor": ["NONE", "AzureFilm", "NONE", "NONE"],
        "filament_sub_type": ["NONE", "", "NONE", "NONE"],
        "filament_color_rgba": ["FFFFFFFF", "282D2CFF", "FFFFFFFF", "FFFFFFFF"],
        "filament_color_multi": (0..<4).map { index -> [String: Any] in
            ["nums": 1, "alpha": 255, "mode": 0, "colors": [index == 1 ? "282D2C" : "FFFFFF"]]
        },
        "filament_official": [false, false, false, false],
        "filament_exist": [false, true, false, false],
        "filament_spool_id": [0, 45, 0, 0]
    ]

    private func assign(_ spool: Spool, head: Int, printer: PrinterService) async -> ToolheadWriteOutcome? {
        let step = ToolheadImportAssignment.send(spool: spool, route: nil, assignsSpoolID: false)
        return await ToolheadImportAssignment.perform(step, toolhead: head, force: false, printer: printer,
                                                      spool: spool, connectionTarget: Self.sharedTarget)
    }

    @Test func bindFirstThenToolhead() async {
        let (printer, fake) = await connect(["ace": Self.ace(binding: ["1_0": "3", "1_2": "5"])])
        fake.queryReplies = [["status": ["print_task_config": Self.headOneHoldsSpool]]]
        let work = Task { await assign(Self.spool(id: 45), head: 1, printer: printer) }
        await waitForScripts(fake, 1)
        #expect(fake.scripts == ["ACE_SPOOL_ASSIGN ACE=1 SLOT=1 ID=4"])
        fake.onNotification?("notify_status_update", [["ace": ["spool_binding": ["1_0": "3", "1_1": "4", "1_2": "5"]]], 1.0])
        #expect(await work.value == .confirmed)
        #expect(fake.scripts.count == 2)
        #expect(fake.scripts[1].hasPrefix("SET_PRINT_FILAMENT_CONFIG CONFIG_EXTRUDER=1 "))
    }

    @Test func aBayAlreadyBoundSendsNoBind() async {
        let (printer, fake) = await connect(["ace": Self.ace()])
        fake.queryReplies = [["status": ["print_task_config": Self.headOneHoldsSpool]]]
        #expect(await assign(Self.spool(id: 45), head: 1, printer: printer) == .confirmed)
        #expect(fake.scripts.count == 1)
        #expect(fake.scripts[0].hasPrefix("SET_PRINT_FILAMENT_CONFIG"))
    }

    @Test func splitOutcomeNamesFailedHalf() async {
        let (printer, fake) = await connect(["ace": Self.ace(binding: ["1_0": "3", "1_2": "5"])], sleep: { _ in })
        fake.queryReplies = [["status": ["print_task_config": Self.headOneHoldsSpool]]]
        let outcome = await assign(Self.spool(id: 45), head: 1, printer: printer)
        #expect(outcome == .failed("The toolhead is set, but multiACE didn't bind the spool to the bay."))
        #expect(fake.scripts.count == 2)
    }

    @Test func noBindKeepsTodayFlow() async {
        let (printer, fake) = await connect([:])
        fake.queryReplies = [["status": ["print_task_config": Self.headOneHoldsSpool]]]
        #expect(await assign(Self.spool(id: 45), head: 1, printer: printer) == .confirmed)
        #expect(fake.scripts.count == 1)
        #expect(fake.scripts[0].hasPrefix("SET_PRINT_FILAMENT_CONFIG"))
    }

    @Test func boundButToolheadFailedIsPrefixed() {
        let outcome = ToolheadImportAssignment.combined(bind: .confirmed, toolhead: .failed("The printer is busy with a print."))
        #expect(outcome == .failed("multiACE bound the spool. The printer is busy with a print."))
        #expect(ToolheadImportAssignment.combined(bind: .confirmed, toolhead: .confirmed) == .confirmed)
        // An unconfirmed toolhead is not a failure, and a failed bind is still named beside it.
        #expect(ToolheadImportAssignment.combined(bind: .confirmed, toolhead: .notConfirmed) == .notConfirmed)
        let both = ToolheadImportAssignment.combined(bind: .failed(PrinterService.multiAceBindFailedMessage), toolhead: .notConfirmed)
        #expect(both.message?.hasPrefix("multiACE didn't bind the spool to the bay.") == true)
        #expect(both.message?.contains("Check the toolhead.") == true)
        #expect(ToolheadImportAssignment.combined(bind: nil, toolhead: .notConfirmed) == .notConfirmed)
    }

    @Test func manualHeadAddsThenBindsByHead() async {
        let (printer, fake) = await connect(["ace": Self.ace(manual: [2], heads: [0, 1, 3])])
        let spool = Self.spool(id: 99)
        let plan = MultiAceBind.plan(ace: printer.ace, toolhead: 2, spoolID: 99, connectionTarget: Self.sharedTarget)
        let work = Task { await printer.bindMultiAce(spool, toolhead: 2, plan: plan) }
        await waitForScripts(fake, 1)
        #expect(fake.scripts[0].hasPrefix("ACE_SPOOL_ADD "))
        #expect(fake.scripts[0].contains("SPOOLMAN_ID=99"))
        #expect(!fake.scripts[0].contains("ACE="))
        fake.onNotification?("notify_status_update", [["ace": ["spools": ["3": ["spoolman_id": "30"], "7": ["spoolman_id": "99"]]]], 1.0])
        #expect(await work.value == .notConfirmed)
        #expect(fake.scripts.last == "ACE_SPOOL_ASSIGN HEAD=2 ID=7")
    }

    @Test func headWithExistingEntryAssignsAndIsNotConfirmed() async {
        let (printer, fake) = await connect(["ace": Self.ace(binding: ["1_0": "3", "1_2": "5"], manual: [2], heads: [0, 1, 3])])
        let spool = Self.spool(id: 45)
        let plan = MultiAceBind.plan(ace: printer.ace, toolhead: 2, spoolID: 45, connectionTarget: Self.sharedTarget)
        #expect(await printer.bindMultiAce(spool, toolhead: 2, plan: plan) == .notConfirmed)
        #expect(fake.scripts == ["ACE_SPOOL_ASSIGN HEAD=2 ID=4"])
    }

    @Test func unconfirmedBindIsNamedHonestly() {
        let outcome = ToolheadImportAssignment.combined(bind: .notConfirmed, toolhead: .confirmed)
        #expect(outcome == .failed("The toolhead is set, but multiACE hasn't shown the spool bound."))
    }

    @Test func addSpoolNoteNamesOnlyTheBindHalf() {
        let step = ToolheadImportAssignment.send(spool: Self.spool(id: 45), route: nil, assignsSpoolID: false)
        let failed = ToolheadImportAssignment.combined(bind: .failed("x"), toolhead: .confirmed)
        #expect(ToolheadImportAssignment.message(saved: true, outcome: failed, step: step, toolhead: "T2", tagNote: nil)
                == "Saved to the Library and assigned to T2, but multiACE didn't bind the spool to the bay.")
        let unconfirmed = ToolheadImportAssignment.combined(bind: .notConfirmed, toolhead: .confirmed)
        #expect(ToolheadImportAssignment.message(saved: true, outcome: unconfirmed, step: step, toolhead: "T2", tagNote: nil)
                == "Saved to the Library and assigned to T2, but multiACE hasn't shown the spool bound.")
    }

    @Test func clearThenBind() async {
        let (printer, fake) = await connect(["ace": Self.ace()])
        let plan = MultiAceBind.plan(ace: printer.ace, toolhead: 3, spoolID: 30, connectionTarget: Self.sharedTarget)
        let work = Task { await printer.bindMultiAce(Self.spool(id: 30), toolhead: 3, plan: plan) }
        await waitForScripts(fake, 1)
        #expect(fake.scripts == ["ACE_SPOOL_ASSIGN ACE=1 SLOT=0"])
        fake.onNotification?("notify_status_update", [["ace": ["spool_binding": ["1_1": "4", "1_2": "5"]]], 1.0])
        await waitForScripts(fake, 2)
        #expect(fake.scripts[1] == "ACE_SPOOL_ASSIGN ACE=1 SLOT=3 ID=3")
        fake.onNotification?("notify_status_update", [["ace": ["spool_binding": ["1_1": "4", "1_2": "5", "1_3": "3"]]], 1.0])
        #expect(await work.value == .confirmed)
    }

    @Test func rejectedClearFailsTheBindWithNoSecondScript() async {
        let (printer, fake) = await connect(["ace": Self.ace()])
        fake.rejectScript = { _ in MoonrakerError.rejected("nope") }
        let plan = MultiAceBind.plan(ace: printer.ace, toolhead: 3, spoolID: 30, connectionTarget: Self.sharedTarget)
        let outcome = await printer.bindMultiAce(Self.spool(id: 30), toolhead: 3, plan: plan)
        #expect(outcome == .failed("multiACE didn't bind the spool to the bay."))
        #expect(fake.scripts == ["ACE_SPOOL_ASSIGN ACE=1 SLOT=0"])
    }

    // MARK: Spool offer by SKU

    private func skuBay() -> AceBay {
        AceBay(lane: 2, hasFilament: true, motion: .idle, isBlocked: false, error: nil,
               tagUID: "048C1356C92A81", tagMaterial: "PETG", tagBrand: "AzureFilm", tagColorHex: "282D2C",
               materialSet: nil, toolhead: 1, slot: 1, tagFormat: "anycubic", sku: "SM45")
    }

    private func head() -> ToolheadState {
        ToolheadState(index: 1, material: "PETG", vendor: "Generic", colorHexes: ["282D2C"], alpha: 255,
                      isLoaded: true, isOfficial: false, spoolID: nil)
    }

    @Test func offerFallsBackToSkuInSpoolIDMode() {
        let offered = AceSpoolOffer.spool(for: head(), bay: skuBay(), spools: [Self.spool(id: 45)],
                                          route: .spoolman, assignsSpoolID: true, spoolIDMode: true)
        #expect(offered?.id == 45)
    }

    @Test func offerIgnoresSkuOutsideSpoolIDMode() {
        let offered = AceSpoolOffer.spool(for: head(), bay: skuBay(), spools: [Self.spool(id: 45)],
                                          route: .spoolman, assignsSpoolID: true, spoolIDMode: false)
        #expect(offered == nil)
    }
}
