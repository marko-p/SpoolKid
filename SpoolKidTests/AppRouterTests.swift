//
//  AppRouterTests.swift
//  SpoolKidTests
//
//  Purpose: Which links open a screen, and what a repeated one does.
//

//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

import Foundation
import Testing
@testable import SpoolKid

@Suite struct AppRouteTests {
    @Test(arguments: ["spoolkid://scan/assign-location", "spoolkid://scan/assign-location/", "SPOOLKID://Scan/Assign-Location",
                      "https://www.spoolkid.com/l", "https://www.spoolkid.com/l/", "https://WWW.SpoolKid.com/l"])
    func theAssignLinkOpensAssignSpools(link: String) throws {
        #expect(AppRoute.route(for: try #require(URL(string: link))) == .assignSpools)
    }

    @Test(arguments: [OIDCConfiguration.redirectURI, OIDCConfiguration.redirectURI + "?code=1&state=2",
                      "spoolkid://scan", "spoolkid://scan/other", "spoolkid://assign-location",
                      "spoolkid://scan/assign-location/extra", "https://scan/assign-location",
                      "https://www.spoolkid.com/", "https://www.spoolkid.com/l/extra", "https://spoolkid.com/l",
                      "http://www.spoolkid.com/l"])
    func everyOtherLinkOpensNothing(link: String) throws {
        #expect(AppRoute.route(for: try #require(URL(string: link))) == nil)
    }

    @Test @MainActor func aSecondRequestAsksForAnotherScan() {
        let router = AppRouter()
        router.open(.assignSpools)
        #expect(router.isAssigningSpools)
        let first = router.scanRequest
        router.open(.assignSpools)
        #expect(router.scanRequest != first)
    }

    @Test @MainActor func aLinkNotReadFromATagOpensTheScreenWithNoLocation() {
        let router = AppRouter()
        let activity = NSUserActivity(activityType: NSUserActivityTypeBrowsingWeb)
        activity.webpageURL = LocationTagPayload.link
        router.open(activity)
        #expect(router.isAssigningSpools)
        #expect(router.locationTag == nil)
    }

    @Test @MainActor func anotherPageOfTheWebsiteOpensNothing() {
        let router = AppRouter()
        let activity = NSUserActivity(activityType: NSUserActivityTypeBrowsingWeb)
        activity.webpageURL = URL(string: "https://www.spoolkid.com/")
        router.open(activity)
        #expect(!router.isAssigningSpools)
    }

    /// Otherwise the plain link would fill in the shelf of an earlier tag.
    @Test @MainActor func aRequestWithoutATagForgetsTheEarlierOne() {
        let router = AppRouter()
        router.open(.assignSpools, locationTag: LocationTagPayload(uuid: UUID(), name: "Shelf A"))
        #expect(router.locationTag?.name == "Shelf A")
        router.open(.assignSpools)
        #expect(router.locationTag == nil)
    }
}
