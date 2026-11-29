//
//  ReadableWidthTests.swift
//  SpoolKidTests
//
//  The readable-width cap: no margin until the container passes 740 pt, and per-edge margins that
//  centre on the visible column (the iPad sidebar) while leaving iPhone and Duo output unchanged.
//

import Testing
import Foundation
@testable import SpoolKid

/// What the pre-iPad modifier did: one symmetric margin from the container width plus its insets.
private func oldMargin(_ total: CGFloat) -> CGFloat? {
    guard total > 740 else { return nil }
    return (total - 700) / 2
}

@Test func narrowContainersKeepSystemMargins() {
    #expect(ReadableWidth.margins(visibleWidth: 382, leading: 0, trailing: 0, baseLeading: 0, baseTrailing: 0, countsSafeArea: true) == nil)
    #expect(ReadableWidth.margins(visibleWidth: 740, leading: 0, trailing: 0, baseLeading: 0, baseTrailing: 0, countsSafeArea: true) == nil)
    #expect(ReadableWidth.margins(visibleWidth: 740, leading: 0, trailing: 0, baseLeading: nil, baseTrailing: nil, countsSafeArea: false) == nil)
}

@Test func scrollViewMarginsAreSymmetricFromWidth() throws {
    let m = try #require(ReadableWidth.margins(visibleWidth: 867, leading: 0, trailing: 0, baseLeading: 0, baseTrailing: 0, countsSafeArea: false))
    #expect(m.leading == 83.5 && m.trailing == 83.5)
}

// MARK: Pins today's iPhone and Duo output

@Test func iPhoneLandscapeMatchesTheOldMargin() throws {
    // Pro Max landscape: 874 pt window, 62 pt notch insets, tab root reports the same.
    let w: CGFloat = 874 - 124
    let m = try #require(ReadableWidth.margins(visibleWidth: w, leading: 62, trailing: 62, baseLeading: 62, baseTrailing: 62, countsSafeArea: true))
    let old = try #require(oldMargin(w + 124))
    #expect(m.leading == old && m.trailing == old)
}

@Test func iPhonePortraitStaysInert() {
    #expect(ReadableWidth.margins(visibleWidth: 440, leading: 0, trailing: 0, baseLeading: 0, baseTrailing: 0, countsSafeArea: true) == nil)
}

@Test func duoOpenMatchesTheOldMargin() throws {
    // Open: wide window, rail (70 pt) on the trailing edge, tab root reports the same rail.
    let w: CGFloat = 1100
    let m = try #require(ReadableWidth.margins(visibleWidth: w, leading: 0, trailing: 70, baseLeading: 0, baseTrailing: 70, countsSafeArea: true))
    let old = try #require(oldMargin(w + 70))
    #expect(m.leading == old && m.trailing == old)
}

@Test func duoHalfOpenMatchesTheOldMargin() throws {
    let w: CGFloat = 800
    let m = try #require(ReadableWidth.margins(visibleWidth: w, leading: 70, trailing: 0, baseLeading: 70, baseTrailing: 0, countsSafeArea: true))
    let old = try #require(oldMargin(w + 70))
    #expect(m.leading == old && m.trailing == old)
}

@Test func unmeasuredBaseIsTodaysOutput() throws {
    let m = try #require(ReadableWidth.margins(visibleWidth: 1000, leading: 330, trailing: 0, baseLeading: nil, baseTrailing: nil, countsSafeArea: true))
    let old = try #require(oldMargin(1330))
    #expect(m.leading == old && m.trailing == old)
}

// MARK: iPad split detail column

@Test func iPadMiniLandscapeCentresOnTheColumn() throws {
    // 1133 pt window, floating sidebar = 330 leading inset, column 803 wide, tab root insets 0.
    let m = try #require(ReadableWidth.margins(visibleWidth: 803, leading: 330, trailing: 0, baseLeading: 0, baseTrailing: 0, countsSafeArea: true))
    #expect(m.leading == 381.5 && m.trailing == 51.5)
    // Content spans 381.5 ..< 1081.5, centred on the column 330 ..< 1133.
    #expect(1133 - m.trailing - m.leading == ReadableWidth.maxContentWidth)
}

@Test func iPadPro13LandscapeCentresOnTheColumn() throws {
    // 1376 pt window, 330 pt sidebar.
    let m = try #require(ReadableWidth.margins(visibleWidth: 1046, leading: 330, trailing: 0, baseLeading: 0, baseTrailing: 0, countsSafeArea: true))
    #expect(m.leading == 330 + 173 && m.trailing == 173)
    #expect(1376 - m.trailing - m.leading == ReadableWidth.maxContentWidth)
}

@Test func narrowColumnBesideSidebarKeepsSystemMargins() {
    // iPad portrait: sidebar 280, column 488.
    #expect(ReadableWidth.margins(visibleWidth: 488, leading: 280, trailing: 0, baseLeading: 0, baseTrailing: 0, countsSafeArea: true) == nil)
}
