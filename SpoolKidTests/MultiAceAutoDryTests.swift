//
//  MultiAceAutoDryTests.swift
//  SpoolKidTests
//
//  Purpose: Humidity auto-dry on a multiACE unit: the command, its readback,
//  the form's validity and the card's label. Values follow the live capture
//  of 2026-12-16.
//

import Foundation
import Testing
@testable import SpoolKid

@MainActor
struct MultiAceAutoDryTests {
    private static func ace(autoDry: [String: Any], running: Bool = false) -> [String: Any] {
        let slots: [[String: Any]] = (0..<4).map { index in
            ["index": index, "status": "ready", "sku": "", "material": "PETG", "subtype": "", "rfid": 0,
             "brand": "", "color": [255, 255, 255], "uid": "", "tag_format": "", "ident_src": ""]
        }
        return ["api_version": 1, "mode": "multi", "spool_mode": "spoolman", "spools": [String: Any](),
                "spool_binding": [String: Any](), "head_source": [String: Any](),
                "head_loading": Dictionary(uniqueKeysWithValues: (0..<4).map { ("\($0)", false) }),
                "swap_in_progress": false, "unload_all_active": false,
                "aces": [
                    ["idx": 0, "connected": false, "unit_present": false, "unit_name": "", "slots": [[String: Any]]()],
                    ["idx": 1, "connected": true, "unit_present": true, "unit_name": "", "model": "ACE 2 Pro (ace2k)",
                     "temp": 23.2, "humidity": 19.3, "caps": ["has_humidity": true, "has_dryer": true],
                     "auto_dry": autoDry, "auto_dry_running": running,
                     "dryer_status": ["status": "stop", "target_temp": 0, "duration": 0, "remain_time": 0,
                                      "state": "idle", "fault": ""] as [String: Any],
                     "slots": slots] as [String: Any],
                ]]
    }

    private static func autoDry(enabled: Bool, start: Double = 45, end: Double = 35, temp: Int = 50) -> [String: Any] {
        ["enabled": enabled, "rh_start": start, "rh_end": end, "temp": temp, "master": -1, "add_time": 60]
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

    private func waitForScripts(_ fake: FakeTransport, _ count: Int) async {
        for _ in 0..<500 where fake.scripts.count < count { try? await Task.sleep(for: .milliseconds(10)) }
    }

    @Test func setAutoDrySendsAndConfirms() async throws {
        let (printer, fake) = await connect(["ace": Self.ace(autoDry: Self.autoDry(enabled: false))])
        let unit = try #require(printer.ace.units.first)
        let task = Task { await printer.setAutoDry(unit, enabled: true, rhStart: 50, rhEnd: 40, tempC: 55) }
        await waitForScripts(fake, 1)
        #expect(fake.scripts == ["ACE_SET_AUTO_DRY ACE=1 ENABLE=1 RH_START=50 RH_END=40 TEMP=55"])
        fake.onNotification?("notify_status_update", [["ace": Self.ace(autoDry: Self.autoDry(enabled: true, start: 50, end: 40, temp: 55))], 1.0])
        #expect(await task.value == .done)
    }

    @Test func autoDryOffConfirms() async throws {
        let (printer, fake) = await connect(["ace": Self.ace(autoDry: Self.autoDry(enabled: true))])
        let unit = try #require(printer.ace.units.first)
        let task = Task { await printer.setAutoDry(unit, enabled: false, rhStart: 45, rhEnd: 35, tempC: 50) }
        await waitForScripts(fake, 1)
        #expect(fake.scripts == ["ACE_SET_AUTO_DRY ACE=1 ENABLE=0"])
        fake.onNotification?("notify_status_update", [["ace": Self.ace(autoDry: Self.autoDry(enabled: false))], 1.0])
        #expect(await task.value == .done)
    }

    @Test func formValidity() {
        func form(_ start: Int, _ end: Int, _ temp: Int) -> AutoDryForm {
            var form = AutoDryForm(AceAutoDry(enabled: true, running: false, rhStart: 45, rhEnd: 35, tempC: 50))
            form.rhStart = start
            form.rhEnd = end
            form.tempC = temp
            return form
        }
        #expect(form(45, 35, 50).isValid)
        #expect(!form(40, 38, 50).isValid)
        #expect(!form(95, 35, 50).isValid)
        #expect(!form(45, 35, 75).isValid)
    }

    @Test func formChangedComparesRoundedValues() {
        let stored = AceAutoDry(enabled: true, running: false, rhStart: 45.0, rhEnd: 35.0, tempC: 50)
        var form = AutoDryForm(stored)
        #expect(!form.changed(from: stored))
        form.rhEnd = 30
        #expect(form.changed(from: stored))
    }

    @Test func aReadbackThatNeverMatchesIsNotConfirmed() async throws {
        let (printer, fake) = await connect(["ace": Self.ace(autoDry: Self.autoDry(enabled: false))],
                                            sleep: { _ in try? await Task.sleep(for: .milliseconds(150)) })
        let unit = try #require(printer.ace.units.first)
        let task = Task { await printer.setAutoDry(unit, enabled: true, rhStart: 50, rhEnd: 40, tempC: 55) }
        await waitForScripts(fake, 1)
        fake.onNotification?("notify_status_update", [["ace": Self.ace(autoDry: Self.autoDry(enabled: true, start: 50, end: 40, temp: 60))], 1.0])
        guard case .notConfirmed = await task.value else {
            Issue.record("expected notConfirmed")
            return
        }
    }

    private func form(_ start: Int, _ end: Int, _ temp: Int = 50) -> AutoDryForm {
        var form = AutoDryForm(AceAutoDry(enabled: true, running: false, rhStart: 45, rhEnd: 35, tempC: 50))
        form.rhStart = start
        form.rhEnd = end
        form.tempC = temp
        return form
    }

    private func stored(enabled: Bool) -> AceAutoDry {
        AceAutoDry(enabled: enabled, running: false, rhStart: 45, rhEnd: 35, tempC: 50)
    }

    @Test func turningOnWithAnInvalidFormCannotSave() {
        #expect(!form(40, 38).canSave(enabled: true, stored: stored(enabled: false)))
    }

    @Test func turningOnWithAValidFormCanSave() {
        #expect(form(45, 35).canSave(enabled: true, stored: stored(enabled: false)))
    }

    @Test func turningOffWhenStoredOnCanSave() {
        #expect(form(40, 38).canSave(enabled: false, stored: stored(enabled: true)))
    }

    @Test func unchangedCannotSave() {
        #expect(!form(45, 35).canSave(enabled: true, stored: stored(enabled: true)))
        #expect(!form(45, 35).canSave(enabled: false, stored: stored(enabled: false)))
    }

    @Test func editingWhileOnNeedsAValidChange() {
        #expect(form(50, 35).canSave(enabled: true, stored: stored(enabled: true)))
        #expect(!form(36, 35).canSave(enabled: true, stored: stored(enabled: true)))
    }

    @Test func gapAndRangeBoundaries() {
        #expect(form(45, 40).isValid)
        #expect(!form(44, 40).isValid)
        #expect(form(15, 10).isValid)
        #expect(form(90, 85).isValid)
        #expect(!form(50, 9).isValid)
        #expect(!form(91, 40).isValid)
    }

    @Test func seedingKeepsStoredValuesAndEditsSnap() {
        let stored = AceAutoDry(enabled: true, running: false, rhStart: 47.0, rhEnd: 33.0, tempC: 52)
        let form = AutoDryForm(stored)
        #expect(form.rhStart == 47 && form.rhEnd == 33 && form.tempC == 52)
        #expect(!form.changed(from: stored))
        #expect(AutoDryForm.snapped(52, in: 15...70) == 50)
        #expect(AutoDryForm.snapped(48, in: 10...90) == 50)
        #expect(AutoDryForm.snapped(93, in: 10...90) == 90)
    }
}
