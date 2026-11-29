//
//  SupportPromptCopy.swift
//  SpoolKid
//
//  Purpose: Every user-facing string in the support ask, in one place so the
//  tone can be reviewed as a whole and the views stay render-only.
//

//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

import Foundation

/// Short, kind, and specific to the moment. The pitch stands on what the app
/// just did for the user — never on the licence, never on guilt (the tone the
/// 2026-08-11 README rewrite settled on).
nonisolated enum SupportPromptCopy {

    static func headline(for reason: SupportPromptReason) -> String {
        switch reason {
        case .scanMilestone(let count):
            return String(localized: "That's \(count) tags.", comment: "Support prompt headline after a scan milestone. %lld is how many tags the user has scanned.")
        case .editMilestone(let count):
            return String(localized: "\(count) changes to your library.", comment: "Support prompt headline after an edit milestone. %lld is how many edits the user has made.")
        case .upgrade(let version):
            return String(localized: "SpoolKid \(version) is here.", comment: "Support prompt headline after an app update. %@ is the app version, such as 0.31. SpoolKid is the app name, do not translate.")
        case .successMoment:
            return String(localized: "Nicely tagged.", comment: "Support prompt headline shown right after the user successfully wrote a tag.")
        }
    }

    static func body(for reason: SupportPromptReason) -> String {
        switch reason {
        case .scanMilestone:
            return String(localized: "Every one of them free. If SpoolKid saves you time at the bench, a contribution keeps it going.", comment: "Support prompt body after a scan milestone (follows \"That's N tags.\"). Asks for an optional donation. SpoolKid is the app name, do not translate.")
        case .editMilestone:
            return String(localized: "Keeping SpoolKid running has real costs. If it's pulling its weight, a contribution helps.", comment: "Support prompt body after an edit milestone. Asks for an optional donation. SpoolKid is the app name, do not translate.")
        case .upgrade:
            return String(localized: "New work, same price. If it's useful, a contribution helps fund the next one.", comment: "Support prompt body after an app update. Asks for an optional donation.")
        case .successMoment:
            return String(localized: "SpoolKid is free and stays free. If it saves you time, a contribution keeps it going.", comment: "Support prompt body after a successful tag write. Asks for an optional donation. SpoolKid is the app name, do not translate.")
        }
    }

    static var thanksHeadline: String { String(localized: "Thank you.", comment: "Support prompt headline after the user tapped a support link.") }
    static var thanksBody: String { String(localized: "That means a lot. We won't ask again — there's a switch in the iOS Settings app if you ever change your mind.", comment: "Support prompt body after the user tapped a support link: promises no more prompts and points to the iOS Settings app switch.") }

    static var sheetBody: String { String(localized: "SpoolKid is free to use. Subscriptions and services, an Apple Developer account, test hardware and the tags themselves all cost money — a contribution helps keep it going.", comment: "Support sheet body text explaining what running the app costs. SpoolKid is the app name, do not translate.") }

    static var supportButton: String { String(localized: "Support SpoolKid", comment: "Support prompt button that opens the support options. SpoolKid is the app name, do not translate.") }
    static var notNowButton: String { String(localized: "Not now", comment: "Support prompt button that dismisses the banner for now.") }
    static var sheetDismissButton: String { String(localized: "Maybe later", comment: "Support sheet button that closes the sheet and asks again another time.") }
    static var sheetOptOutButton: String { String(localized: "Don't show again", comment: "Support sheet button that stops all support prompts permanently.") }
}
