//
//  HarmonizedSearchListTitleTests.swift
//  SpoolKidTests
//
//  The search lists drop the large title beside the iPhone Duo's side rail:
//  there a large title with a principal bar item, pushed from a scrolled
//  page, loops the bar's layout forever (0.37 feedback, 2026-12-16).
//

import Testing
@testable import SpoolKid

struct HarmonizedSearchListTitleTests {

    @Test func theSideRailGetsAnInlineTitle() {
        #expect(HarmonizedSearchListTitle.isInline(hasTitleMenu: false, showsLargeTitle: true, tabBarPosition: .side))
    }

    @Test func aBottomOrTopTabBarKeepsTheLargeTitle() {
        #expect(!HarmonizedSearchListTitle.isInline(hasTitleMenu: false, showsLargeTitle: true, tabBarPosition: .bottom))
        #expect(!HarmonizedSearchListTitle.isInline(hasTitleMenu: false, showsLargeTitle: true, tabBarPosition: .top))
    }

    @Test func anUnmeasuredTabBarKeepsTheLargeTitle() {
        #expect(!HarmonizedSearchListTitle.isInline(hasTitleMenu: false, showsLargeTitle: true, tabBarPosition: nil))
    }

    @Test func aTitleMenuOrACallerChoiceStillMakesItInline() {
        #expect(HarmonizedSearchListTitle.isInline(hasTitleMenu: true, showsLargeTitle: true, tabBarPosition: .bottom))
        #expect(HarmonizedSearchListTitle.isInline(hasTitleMenu: false, showsLargeTitle: false, tabBarPosition: .bottom))
    }
}
