//
//  LibraryPageTests.swift
//  SpoolKidTests
//
//  Which Library pages show the floating Library bar, and which pages are
//  gone once their item has been deleted.
//

import Testing
import Foundation
@testable import SpoolKid

@Test func barShowsOnPlaceholderAndItemPages() {
    #expect(LibraryPage.showsLibraryBar(on: nil))
    #expect(LibraryPage.showsLibraryBar(on: .spool(1)))
    #expect(LibraryPage.showsLibraryBar(on: .filament(1)))
    #expect(LibraryPage.showsLibraryBar(on: .manufacturer(1)))
    #expect(LibraryPage.showsLibraryBar(on: .location("Shelf")))
}

@Test func barHidesOnScreensWithTheirOwnControls() {
    #expect(!LibraryPage.showsLibraryBar(on: .locations))
    #expect(!LibraryPage.showsLibraryBar(on: .emptySpools))
    #expect(!LibraryPage.showsLibraryBar(on: .weigh(spoolID: nil)))
    #expect(!LibraryPage.showsLibraryBar(on: .weigh(spoolID: 3)))
    #expect(!LibraryPage.showsLibraryBar(on: .settings))
    #expect(!LibraryPage.showsLibraryBar(on: .backendSettings))
    #expect(!LibraryPage.showsLibraryBar(on: .diagnostics))
    #expect(!LibraryPage.showsLibraryBar(on: .manufacturerPicker(filamentID: 2)))
    #expect(!LibraryPage.showsLibraryBar(on: .colorMatching(.camera)))
}

@Test func deletedItemIsGone() {
    #expect(LibraryPage.spool(12).isGone(spoolIDs: [3], filamentIDs: [], vendorIDs: []))
    #expect(!LibraryPage.spool(12).isGone(spoolIDs: [3, 12], filamentIDs: [], vendorIDs: []))
    #expect(LibraryPage.filament(5).isGone(spoolIDs: [], filamentIDs: [1], vendorIDs: []))
    #expect(!LibraryPage.filament(5).isGone(spoolIDs: [], filamentIDs: [5], vendorIDs: []))
    #expect(LibraryPage.manufacturer(7).isGone(spoolIDs: [], filamentIDs: [], vendorIDs: [2]))
    #expect(!LibraryPage.manufacturer(7).isGone(spoolIDs: [], filamentIDs: [], vendorIDs: [7]))
}

@Test func screensWithoutAnItemAreNeverGone() {
    #expect(!LibraryPage.location("Shelf").isGone(spoolIDs: [], filamentIDs: [], vendorIDs: []))
    #expect(!LibraryPage.locations.isGone(spoolIDs: [], filamentIDs: [], vendorIDs: []))
    #expect(!LibraryPage.settings.isGone(spoolIDs: [], filamentIDs: [], vendorIDs: []))
    #expect(!LibraryPage.weigh(spoolID: 3).isGone(spoolIDs: [], filamentIDs: [], vendorIDs: []))
    #expect(!LibraryPage.manufacturerPicker(filamentID: 2).isGone(spoolIDs: [], filamentIDs: [], vendorIDs: []))
}

@Test func aPushIsDistinguishedByItsNestingAndPage() {
    #expect(LibraryPush(.spool(3)) != LibraryPush(.spool(3), isNested: true))
    #expect(LibraryPush(.spool(3), isNested: true) == LibraryPush(.spool(3), isNested: true))
    #expect(LibraryPush(.spool(3)) != LibraryPush(.filament(3)))
    #expect(!LibraryPush(.weigh(spoolID: 3)).isNested)
}

@Test func pushGoesThroughTheTabsPath() {
    let channel = LibraryDetailChannel()
    var pushed: [LibraryPush] = []
    channel.push = { pushed.append($0) }
    channel.push(LibraryPush(.filament(4), isNested: true))
    #expect(pushed == [LibraryPush(.filament(4), isNested: true)])
}

@Test func detailChannelHoldsUntilEveryHolderReleases() {
    let channel = LibraryDetailChannel()
    let a = UUID(), b = UUID()
    #expect(!channel.isHeld)
    channel.set(a, holding: true)
    channel.set(b, holding: true)
    channel.set(a, holding: false)
    #expect(channel.isHeld)
    channel.set(b, holding: false)
    #expect(!channel.isHeld)
}

@Test func detailChannelReleaseAllClearsEveryHold() {
    let channel = LibraryDetailChannel()
    channel.set(UUID(), holding: true)
    channel.set(UUID(), holding: true)
    channel.releaseAll()
    #expect(!channel.isHeld)
}
