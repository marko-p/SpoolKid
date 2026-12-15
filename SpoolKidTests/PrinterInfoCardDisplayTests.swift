//
//  PrinterInfoCardDisplayTests.swift
//  SpoolKidTests
//
//  Purpose: What the Printer tab's info card shows for each printer state:
//  badge, progress, time left, job line, and the tiles that appear only when
//  the printer reports them.
//

//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

import Foundation
import Testing
@testable import SpoolKid

@Suite struct PrinterInfoCardDisplayTests {
    private static let now = Date(timeIntervalSince1970: 1_000_000)
    private static let address = "http://192.168.20.70"
    private static let capabilities = PrinterCapabilities.of(.extendedFirmware, readerMode: .builtIn, hasSpoolman: false)

    private func make(
        connection: PrinterConnection = .online,
        activity: PrinterActivity = .idle,
        live: PrinterLiveStatus = PrinterLiveStatus(),
        capabilities: PrinterCapabilities? = Self.capabilities,
        estimate: Int? = nil,
        file: PrintFileInfo? = nil
    ) -> PrinterInfoCardDisplay {
        PrinterInfoCardDisplay.make(
            connection: connection, activity: activity, live: live, capabilities: capabilities,
            profile: .snapmakerU1, address: Self.address,
            file: file ?? estimate.map { PrintFileInfo(estimatedSeconds: $0, gcodeStart: nil, gcodeEnd: nil) },
            now: Self.now
        )
    }

    private var printingLive: PrinterLiveStatus {
        PrinterLiveStatus(
            activeToolhead: 1,
            job: PrintJob(
                filename: "small-part-storage-drawer-4x4_PETG_4h14m.gcode",
                currentLayer: 20, totalLayer: 171, printSeconds: 4800
            ),
            bed: HeaterReading(temperature: 60, target: 60),
            chamber: 34
        )
    }

    @Test func printingShowsPercentTimeAndJob() {
        let display = make(activity: .printing(percent: 15), live: printingLive, estimate: 15225)

        #expect(display.model == "Snapmaker U1")
        #expect(display.detail == "Extended Firmware · 192.168.20.70")
        #expect(display.badge == .printing)
        #expect(display.percent == 15)
        #expect(display.percentText == "15%")
        // 15225 × 0.85 = 12941 s.
        #expect(display.timeLine == "1h 20m in · 3h 35m left")
        #expect(display.eta == Self.now.addingTimeInterval(12941))
        #expect(display.jobLine == "small-part-storage-drawer-4x4_PETG_4h14m · Layer 20 of 171")
        #expect(display.tiles == [
            .init(kind: .bed, value: "60°"),
            .init(kind: .chamber, value: "34°"),
            .init(kind: .active, value: "T2"),
        ])
    }

    @Test func idleHasNoProgressAndNoActiveTile() {
        let display = make(live: PrinterLiveStatus(activeToolhead: 1, bed: HeaterReading(temperature: 25, target: nil), chamber: 30))

        #expect(display.badge == .idle)
        #expect(display.percent == nil)
        #expect(display.timeLine == nil)
        #expect(display.eta == nil)
        #expect(display.jobLine == nil)
        #expect(display.tiles.map(\.kind) == [.bed, .chamber])
    }

    @Test func finishedShowsOutcome() {
        let complete = make(live: PrinterLiveStatus(lastOutcome: FinishedPrint(outcome: .complete, filename: "x.gcode", minutes: 88)))
        #expect(complete.badge == .finished)
        #expect(complete.jobLine == "x · 1h 28m")
        #expect(complete.percent == nil)
        #expect(complete.timeLine == nil)

        let cancelled = make(live: PrinterLiveStatus(lastOutcome: FinishedPrint(outcome: .cancelled, filename: "x.gcode", minutes: 5)))
        #expect(cancelled.badge == .cancelled)

        let failed = make(live: PrinterLiveStatus(lastOutcome: FinishedPrint(outcome: .error("Nozzle clog"), filename: nil, minutes: nil)))
        #expect(failed.badge == .error)
        #expect(failed.message == "Nozzle clog")
        #expect(failed.jobLine == nil)
    }

    @Test func pausedShowsPercentTimeAndActiveTile() {
        let display = make(activity: .paused(percent: 40), live: printingLive, estimate: 15225)

        #expect(display.badge == .paused)
        #expect(display.percent == 40)
        #expect(display.percentText == "40%")
        // 15225 × 0.6 = 9135 s.
        #expect(display.timeLine == "1h 20m in · 2h 32m left")
        #expect(display.tiles.last == .init(kind: .active, value: "T2"))
    }

    /// The owner's U1 mid-print (2026-12-05): its screen showed 2% and about
    /// 3h left; `virtual_sdcard.progress` alone said 3% and the old formula 2h 27m.
    @Test func printingMatchesTheU1Screen() {
        let live = PrinterLiveStatus(
            activeToolhead: 3,
            job: PrintJob(
                filename: "small-part-storage-drawer-2x3_PETG_3h5m.gcode",
                currentLayer: 8, totalLayer: 171, printSeconds: 2239,
                fileProgress: 0.0312347, filePosition: 264413
            )
        )
        let display = make(activity: .printing(percent: 3), live: live, file: PrintTimeEstimateTests.liveFile)

        #expect(display.percent == 2)
        #expect(display.percentText == "2%")
        #expect(display.timeLine == "37m in · 2h 59m left")
        #expect(display.eta == Self.now.addingTimeInterval(10768))
    }

    @Test func etaAbsentWhenRemainingUnknown() {
        // No slicer estimate and no printed time: nothing to extrapolate from.
        let display = make(activity: .printing(percent: 15), live: PrinterLiveStatus(activeToolhead: 1))
        #expect(display.eta == nil)
        #expect(display.timeLine == nil)
    }

    @Test func connectingAndSignInBadges() {
        #expect(make(connection: .connecting).badge == .connecting)
        #expect(make(connection: .needsSignIn).badge == .signIn)
    }

    @Test func klippyErrorCarriesItsText() {
        let display = make(live: PrinterLiveStatus(klippy: .error("MCU shutdown")))
        #expect(display.badge == .error)
        #expect(display.message == "MCU shutdown")
    }

    @Test func klippyErrorWins() {
        let shutdown = make(activity: .printing(percent: 15), live: PrinterLiveStatus(klippy: .shutdown("Heater fault")))
        #expect(shutdown.badge == .error)
        #expect(shutdown.message == "Heater fault")
        #expect(shutdown.percent == nil)

        let starting = make(activity: .printing(percent: 15), live: PrinterLiveStatus(klippy: .starting("Printer is not ready")))
        #expect(starting.badge == .starting)
        #expect(starting.message == "Printer is not ready")
        #expect(starting.percent == nil)
    }

    @Test func offlineCarriesReason() {
        let display = make(connection: .offline("Timed out"))
        #expect(display.badge == .offline)
        #expect(display.message == "Timed out")
    }

    @Test func unknownSensorsHaveNoTiles() {
        let display = make(capabilities: nil)
        #expect(display.tiles.isEmpty)
        #expect(display.detail == "192.168.20.70")
    }

    @Test func detailShowsHostAndPortWithoutTheScheme() {
        let display = PrinterInfoCardDisplay.make(
            connection: .online, activity: .idle, live: PrinterLiveStatus(), capabilities: nil,
            profile: .snapmakerU1, address: "https://printer.local:7125/", file: nil, now: Self.now
        )
        #expect(display.detail == "printer.local:7125")
    }

    @Test func heatingBedShowsTarget() {
        let heating = make(live: PrinterLiveStatus(bed: HeaterReading(temperature: 45, target: 60)))
        #expect(heating.tiles == [.init(kind: .bed, value: "45° → 60°")])

        let almostThere = make(live: PrinterLiveStatus(bed: HeaterReading(temperature: 59, target: 60)))
        #expect(almostThere.tiles == [.init(kind: .bed, value: "59°")])
    }
}

/// A Bambu printer reached through BamBuddy, shown on the same card as a U1.
@Suite struct BamBuddyInfoCardDisplayTests {
    private static let now = Date(timeIntervalSince1970: 1_000_000)
    private static let address = "http://192.168.20.70"

    private func decodeStatus(_ json: String) throws -> BamBuddyStatus {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return try decoder.decode(BamBuddyStatus.self, from: Data(json.utf8))
    }

    private func make(
        status: BamBuddyStatus?, connection: BamBuddyConnection = .online
    ) -> PrinterInfoCardDisplay {
        PrinterInfoCardDisplay.make(
            bambuddy: status, connection: connection, model: "X1C",
            address: Self.address, now: Self.now
        )
    }

    @Test func idleShowsNozzleBedAndChamberWithoutProgress() throws {
        let display = make(status: try decodeStatus(BamBuddyFixtures.statusIdle))

        #expect(display.model == "X1C")
        #expect(display.detail == "BamBuddy · 192.168.20.70")
        #expect(display.badge == .idle)
        #expect(display.message == nil)
        #expect(display.percent == nil)
        #expect(display.percentText == nil)
        #expect(display.timeLine == nil)
        #expect(display.eta == nil)
        #expect(display.jobLine == nil)
        #expect(display.tiles == [
            .init(kind: .nozzle, value: "26°"),
            .init(kind: .bed, value: "25°"),
            .init(kind: .chamber, value: "31°"),
        ])
    }

    /// BamBuddy's `progress` is a percent (0-100): the fixture is at layer 2 of 200, which is 1%.
    @Test func printingShowsPercentTimeAndJob() throws {
        let display = make(status: try decodeStatus(BamBuddyFixtures.statusPrinting))

        #expect(display.badge == .printing)
        #expect(display.percent == 1)
        #expect(display.percentText == "1%")
        // 198 minutes as BamBuddy reports them.
        #expect(display.timeLine == "Time left: 3h 18m")
        #expect(display.eta == Self.now.addingTimeInterval(198 * 60))
        #expect(display.jobLine == "Fake Benchy · Layer 2 of 200")
        #expect(display.tiles == [
            .init(kind: .nozzle, value: "220°"),
            .init(kind: .bed, value: "55°"),
            .init(kind: .chamber, value: "31°"),
        ])
    }

    @Test func heatingShowsTarget() throws {
        let json = BamBuddyFixtures.statusIdle
            .replacingOccurrences(of: "\"nozzle\": 26.0", with: "\"nozzle\": 180.0")
            .replacingOccurrences(of: "\"nozzle_target\": 0.0", with: "\"nozzle_target\": 220.0")
        let display = make(status: try decodeStatus(json))

        #expect(display.tiles.first == .init(kind: .nozzle, value: "180° → 220°"))
    }

    @Test func stateNamesMapToBadges() throws {
        func badge(_ state: String) throws -> PrinterInfoCardDisplay.Badge {
            let json = BamBuddyFixtures.statusPrinting.replacingOccurrences(of: "\"RUNNING\"", with: "\"\(state)\"")
            return make(status: try decodeStatus(json)).badge
        }
        #expect(try badge("PREPARE") == .printing)
        #expect(try badge("SLICING") == .printing)
        #expect(try badge("PAUSE") == .paused)
        #expect(try badge("FINISH") == .finished)
        #expect(try badge("FAILED") == .error)
        #expect(try badge("SOMETHING_NEW") == .idle)
    }

    @Test func disconnectedPrinterIsOffline() throws {
        let json = BamBuddyFixtures.statusPrinting.replacingOccurrences(of: "\"connected\": true", with: "\"connected\": false")
        let display = make(status: try decodeStatus(json))

        #expect(display.badge == .offline)
        #expect(display.message == "BamBuddy can't reach the printer.")
        #expect(display.percent == nil)
        #expect(display.tiles.isEmpty)
    }

    @Test func bambuddyUnreachableIsOffline() {
        let display = make(status: nil, connection: .offline(BamBuddyError.unreachable.message))

        #expect(display.badge == .offline)
        #expect(display.message == BamBuddyError.unreachable.message)
        #expect(display.tiles.isEmpty)
    }

    @Test func refusedKeyIsOfflineWithItsMessage() {
        let display = make(status: nil, connection: .keyRefused)

        #expect(display.badge == .offline)
        #expect(display.message == BamBuddyError.keyRefused.message)
    }

    @Test func connectingBeforeAnyStatus() {
        #expect(make(status: nil, connection: .connecting).badge == .connecting)
        #expect(make(status: nil, connection: .online).badge == .connecting)
    }
}
