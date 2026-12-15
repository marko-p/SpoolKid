//
//  BambuBarStateTests.swift
//  SpoolKidTests
//
//  Purpose: Which buttons of a Bambu printer's bottom bar are enabled.
//

import Foundation
import Testing
@testable import SpoolKid

struct BambuBarStateTests {
    private func tray(_ id: Int, filled: Bool) -> BamBuddyTray {
        BamBuddyTray(id: id, material: filled ? "PLA" : nil, colorHex: nil, subBrand: nil, isLoaded: filled, remainPercent: nil)
    }

    private func status(filled: [Int] = [0, 1], trayNow: Int? = 255, state: String? = "IDLE") -> BamBuddyStatus {
        let unit = BamBuddyAmsUnit(id: 0, isHT: false, humidity: nil, temperature: nil, amsType: 1, dryer: nil,
                                   trays: (0...3).map { tray($0, filled: filled.contains($0)) })
        return BamBuddyStatus(
            connected: true, state: state, progress: nil, remainingMinutes: nil, layer: nil, totalLayers: nil,
            jobName: nil, nozzle: nil, nozzleTarget: nil, bed: nil, bedTarget: nil, chamber: nil,
            firmwareVersion: nil, units: [unit], external: nil, trayNow: trayNow,
            supportsDrying: false, supportsDryingWhilePrinting: false)
    }

    private func make(_ status: BamBuddyStatus?, online: Bool = true, busy: Bool = false, mount: MountAvailability = .available) -> BambuBarState {
        BambuBarState.make(status: status, isOnline: online, isBusy: busy, mountAvailability: mount)
    }

    @Test func barAllOffOffline() {
        let off = BambuBarState(refreshEnabled: false, loadEnabled: false, unloadEnabled: false, scanEnabled: false)
        #expect(make(status(trayNow: 1), online: false) == off)
        #expect(make(nil) == off)
    }

    @Test func barDisabledWhileCommandRuns() {
        let off = BambuBarState(refreshEnabled: false, loadEnabled: false, unloadEnabled: false, scanEnabled: false)
        #expect(make(status(trayNow: 1), busy: true) == off)
    }

    @Test func loadOffWithNoFilledSlot() {
        let state = make(status(filled: []))
        #expect(!state.loadEnabled)
        #expect(state.refreshEnabled)
        // The loaded slot is not pickable, so a lone filled slot that is loaded leaves nothing to load.
        #expect(!make(status(filled: [1], trayNow: 1)).loadEnabled)
        #expect(make(status(filled: [0, 1], trayNow: 1)).loadEnabled)
    }

    @Test func unloadOffWithNothingLoaded() {
        #expect(!make(status(trayNow: 255)).unloadEnabled)
        #expect(make(status(trayNow: 1)).unloadEnabled)
    }

    @Test func refreshLoadUnloadOffWhilePrinting() {
        let state = make(status(trayNow: 1, state: "RUNNING"))
        #expect(!state.refreshEnabled)
        #expect(!state.loadEnabled)
        #expect(!state.unloadEnabled)
        #expect(state.scanEnabled)
    }

    @Test func scanFollowsMountAvailability() {
        #expect(!make(status(), mount: .checking).scanEnabled)
        #expect(make(status(), mount: .unavailable("why")).scanEnabled)
        #expect(make(status(), mount: .available).scanEnabled)
        #expect(!make(status(), online: false, mount: .available).scanEnabled)
        #expect(!make(status(), busy: true, mount: .unavailable("why")).scanEnabled)
    }

    @Test func loadedExternalHolderIsPickable() {
        let external = BamBuddyTray(id: 254, material: "PLA", colorHex: nil, subBrand: nil, isLoaded: true, remainPercent: nil)
        let base = status(filled: [], trayNow: 255)
        let withExternal = BamBuddyStatus(
            connected: true, state: "IDLE", progress: nil, remainingMinutes: nil, layer: nil, totalLayers: nil,
            jobName: nil, nozzle: nil, nozzleTarget: nil, bed: nil, bedTarget: nil, chamber: nil,
            firmwareVersion: nil, units: base.units, external: external, trayNow: 255,
            supportsDrying: false, supportsDryingWhilePrinting: false)
        #expect(BambuBarState.pickableSlots(in: withExternal) == [.external])
        #expect(make(withExternal).loadEnabled)
    }
}
