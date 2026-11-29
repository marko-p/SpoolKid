//
//  OIDCWebSignIn.swift
//  SpoolKid
//
//  Purpose: Presents the provider's sign-in page in the system's web
//  authentication sheet and hands back the callback URL. The sheet shares
//  Safari's cookies, so an existing provider session signs in without typing.
//

//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

import AuthenticationServices
import SwiftUI

@MainActor
enum OIDCWebSignIn {
    /// Shows `url` from the calling view's own window and returns the URL
    /// the provider redirected to. `session` is the view's
    /// `@Environment(\.webAuthenticationSession)`.
    static func present(_ url: URL, using session: WebAuthenticationSession) async throws(OIDCError) -> URL {
        do {
            return try await session.authenticate(
                using: url,
                callback: .customScheme(OIDCConfiguration.callbackScheme),
                preferredBrowserSession: .shared,
                additionalHeaderFields: [:]
            )
        } catch {
            throw mapError(error)
        }
    }

    nonisolated static func mapError(_ error: Error) -> OIDCError {
        if let oidc = error as? OIDCError { return oidc }
        if let web = error as? ASWebAuthenticationSessionError, web.code == .canceledLogin {
            return .cancelled
        }
        // The same cancel can arrive as a bare NSError, or as the task's own
        // cancellation, depending on which layer reports it.
        let ns = error as NSError
        if ns.domain == ASWebAuthenticationSessionErrorDomain,
           ns.code == ASWebAuthenticationSessionError.canceledLogin.rawValue {
            return .cancelled
        }
        if error is CancellationError { return .cancelled }
        return .providerError(error.localizedDescription)
    }
}
