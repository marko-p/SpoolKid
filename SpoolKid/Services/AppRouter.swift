//
//  AppRouter.swift
//  SpoolKid
//
//  Purpose: What a link or a Shortcut opens in SpoolKid from outside the app.
//  The root view presents it, once nothing else holds the screen.
//

//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

import Combine
import CoreNFC
import Foundation

nonisolated enum AppRoute: Equatable, Sendable {
    /// spoolkid://scan/assign-location, and the web link on a location tag
    case assignSpools

    /// Nil for every other link, the OIDC sign-in callback included: that one
    /// belongs to the sign-in window that is waiting for it.
    static func route(for url: URL) -> AppRoute? {
        if LocationTagPayload.isLink(url) { return .assignSpools }
        guard url.scheme?.lowercased() == OIDCConfiguration.callbackScheme else { return nil }
        let parts = ([url.host()] + url.pathComponents.filter { $0 != "/" }).compactMap { $0?.lowercased() }
        return parts == ["scan", "assign-location"] ? .assignSpools : nil
    }
}

/// Shared, because the system creates the Shortcut's intent with nothing to
/// hand it: it and the root view meet here.
@MainActor
final class AppRouter: ObservableObject {
    static let shared = AppRouter()

    @Published var isAssigningSpools = false
    /// Counts the requests, so a second one while the screen is open scans again.
    @Published private(set) var scanRequest = 0
    /// The location tag this request came from, if iOS read one for it.
    private(set) var locationTag: LocationTagPayload?

    func open(_ route: AppRoute, locationTag: LocationTagPayload? = nil) {
        switch route {
        case .assignSpools:
            self.locationTag = locationTag
            scanRequest += 1
            isAssigningSpools = true
        }
    }

    /// A web link iOS opened SpoolKid for. One not read from a tag carries a
    /// message without a location, and opens the screen with none chosen.
    func open(_ activity: NSUserActivity) {
        guard let url = activity.webpageURL, let route = AppRoute.route(for: url) else { return }
        let records = activity.ndefMessagePayload.records.map(NDEFRecordSnapshot.init(record:))
        open(route, locationTag: LocationTagPayload.location(in: records))
    }
}
