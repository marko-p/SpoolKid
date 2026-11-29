//
//  FloatingBottomBarTests.swift
//  SpoolKidTests
//
//  The floating bottom bar lines its sides up with iOS 26's floating tab bar,
//  so its outermost buttons sit under the thumb, not at the screen edge.
//

import CoreGraphics
import SwiftUI
import Testing
@testable import SpoolKid

struct FloatingBottomBarTests {

    @Test func aFloatingTabBarSetsTheInsetOnEveryPhoneWidth() {
        // iPhone 17e, 17 and 17 Pro Max: the tab bar is 273 pt wide, centred.
        #expect(FloatingBottomBarMetrics.sideInset(containerWidth: 390, floatingTabBar: true) == 58.5)
        #expect(FloatingBottomBarMetrics.sideInset(containerWidth: 402, floatingTabBar: true) == 64.5)
        #expect(FloatingBottomBarMetrics.sideInset(containerWidth: 440, floatingTabBar: true) == 83.5)
    }

    @Test func aFullWidthTabBarKeepsTheStandardMargin() {
        #expect(FloatingBottomBarMetrics.sideInset(containerWidth: 402, floatingTabBar: false) == 16)
    }

    @Test func aNarrowScreenNeverGoesBelowTheStandardMargin() {
        #expect(FloatingBottomBarMetrics.sideInset(containerWidth: 290, floatingTabBar: true) == 16)
    }

    @Test func aZeroWideContainerGivesAZeroWideBarNotANegativeOne() {
        #expect(FloatingBottomBarMetrics.barWidth(containerWidth: 0, floatingTabBar: true) == 0)
        #expect(FloatingBottomBarMetrics.barWidth(containerWidth: 0, floatingTabBar: false) == 0)
        #expect(FloatingBottomBarMetrics.barWidth(containerWidth: 402, floatingTabBar: true) == 273)
    }

    @Test func aTabBarAtTheBottomIsDetected() {
        // iPhone 17 Pro, a tab's root: the tab bar adds 49 pt to the 34 pt home indicator.
        let outer = EdgeInsets(top: 62, leading: 0, bottom: 34, trailing: 0)
        let inner = EdgeInsets(top: 62, leading: 0, bottom: 83, trailing: 0)
        #expect(TabBarPosition.detect(inner: inner, outer: outer) == .bottom)
    }

    @Test func theDuosRailAddsNoInsetAndIsASideRail() {
        // Closed and open: the rail floats over the content (the 84 pt is the status column).
        let insets = EdgeInsets(top: 0, leading: 0, bottom: 34, trailing: 84)
        #expect(TabBarPosition.detect(inner: insets, outer: insets) == .side)
    }

    @Test func aTabBarThatDeepensTheTopIsAtTheTop() {
        let outer = EdgeInsets(top: 24, leading: 0, bottom: 20, trailing: 0)
        let inner = EdgeInsets(top: 74, leading: 0, bottom: 20, trailing: 0)
        #expect(TabBarPosition.detect(inner: inner, outer: outer) == .top)
    }

    @Test func aFirstReadingIsLatchedForItsWindowSize() {
        let size = CGSize(width: 402, height: 874)
        let latch = TabBarPosition.Latch.accept(reading: .bottom, at: size, stored: nil)
        #expect(latch == TabBarPosition.Latch(position: .bottom, windowSize: size))
    }

    @Test func laterReadingsAtTheSameSizeAreIgnored() {
        // Settings hides the tab bar: the reading turns .side, the latch holds.
        let size = CGSize(width: 402, height: 874)
        let stored = TabBarPosition.Latch(position: .bottom, windowSize: size)
        #expect(TabBarPosition.Latch.accept(reading: .side, at: size, stored: stored) == stored)
        #expect(TabBarPosition.Latch.accept(reading: nil, at: size, stored: stored) == stored)
    }

    @Test func aNewWindowSizeDecidesAgain() {
        let stored = TabBarPosition.Latch(position: .bottom, windowSize: CGSize(width: 402, height: 874))
        let open = CGSize(width: 951, height: 555)
        #expect(TabBarPosition.Latch.accept(reading: .side, at: open, stored: stored)
                == TabBarPosition.Latch(position: .side, windowSize: open))
    }

    @Test func noReadingYetLatchesNothing() {
        #expect(TabBarPosition.Latch.accept(reading: nil, at: CGSize(width: 1, height: 1), stored: nil) == nil)
    }

    @Test func unknownWindowInsetsLeaveThePositionUnknown() {
        #expect(TabBarPosition.detect(inner: EdgeInsets(), outer: nil) == nil)
    }

    @Test func aBarShowingTheBottomTabBarKeepsTodaysPadding() {
        let today = BarPadding(top: 16, bottom: 16)
        #expect(FloatingBottomBarMetrics.padding(barShowsBottomTabBar: true, appTabBar: .bottom) == today)
        #expect(FloatingBottomBarMetrics.padding(barShowsBottomTabBar: true, appTabBar: .side) == today)
    }

    @Test func aBarWithoutTheTabBarOnABottomOrUnknownTabBarAppKeepsTodaysPadding() {
        let today = BarPadding(top: 16, bottom: 16)
        #expect(FloatingBottomBarMetrics.padding(barShowsBottomTabBar: false, appTabBar: nil) == today)
        #expect(FloatingBottomBarMetrics.padding(barShowsBottomTabBar: false, appTabBar: .bottom) == today)
    }

    @Test func besideARailTheBarSitsOnTheRailsBottomLine() {
        #expect(FloatingBottomBarMetrics.padding(barShowsBottomTabBar: false, appTabBar: .side)
                == BarPadding(top: 8, bottom: FloatingBottomBarMetrics.sideRailBottomPadding))
        #expect(FloatingBottomBarMetrics.sideRailBottomPadding == -10)
    }

    @Test func belowATopTabBarTheBarKeepsASmallGap() {
        #expect(FloatingBottomBarMetrics.padding(barShowsBottomTabBar: false, appTabBar: .top) == BarPadding(top: 8, bottom: 8))
    }

    @Test func onlyABottomTabBarDeepensTheBottomInset() {
        let outer = EdgeInsets(top: 0, leading: 0, bottom: 34, trailing: 84)
        #expect(FloatingBottomBarMetrics.showsBottomTabBar(inner: EdgeInsets(top: 0, leading: 0, bottom: 83, trailing: 84), outer: outer))
        #expect(!FloatingBottomBarMetrics.showsBottomTabBar(inner: outer, outer: outer))
    }

    @Test func aBarNotAlignedToTheTabBarNeverUsesItsWidth() {
        for shows in [true, false] {
            for position in [nil, TabBarPosition.bottom, .side, .top] {
                #expect(!FloatingBottomBarMetrics.usesFloatingTabBarWidth(alignedToTabBar: false, barShowsBottomTabBar: shows, appTabBar: position))
            }
        }
    }

    @Test func aBarShowingTheBottomTabBarUsesItsWidth() {
        for position in [nil, TabBarPosition.bottom, .side, .top] {
            #expect(FloatingBottomBarMetrics.usesFloatingTabBarWidth(alignedToTabBar: true, barShowsBottomTabBar: true, appTabBar: position))
        }
    }

    @Test func aSheetOrUnmeasuredBarOnABottomTabBarAppKeepsTheWidth() {
        #expect(FloatingBottomBarMetrics.usesFloatingTabBarWidth(alignedToTabBar: true, barShowsBottomTabBar: false, appTabBar: nil))
        #expect(FloatingBottomBarMetrics.usesFloatingTabBarWidth(alignedToTabBar: true, barShowsBottomTabBar: false, appTabBar: .bottom))
    }

    @Test func besideARailOrUnderATopTabBarTheWidthIsDropped() {
        #expect(!FloatingBottomBarMetrics.usesFloatingTabBarWidth(alignedToTabBar: true, barShowsBottomTabBar: false, appTabBar: .side))
        #expect(!FloatingBottomBarMetrics.usesFloatingTabBarWidth(alignedToTabBar: true, barShowsBottomTabBar: false, appTabBar: .top))
    }
}
