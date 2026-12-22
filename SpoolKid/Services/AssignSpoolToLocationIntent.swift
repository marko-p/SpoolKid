//
//  AssignSpoolToLocationIntent.swift
//  SpoolKid
//
//  Purpose: Assign Spool to Location as a Shortcuts action, for the Shortcuts
//  app, Siri, Spotlight, the Action button and NFC automations.
//

//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

import AppIntents

struct AssignSpoolToLocationIntent: AppIntent {
    static let title = LocalizedStringResource("Assign Spool to Location", comment: "Name of the Shortcuts action that opens SpoolKid and scans a spool and its location.")
    static let description = IntentDescription(LocalizedStringResource("Opens SpoolKid and scans a spool's tag, then a location's tag, to store the spool there.", comment: "Description of the Assign Spool to Location action in the Shortcuts app. SpoolKid stays as is."))

    @available(iOS 26.0, *)
    static var supportedModes: IntentModes { .foreground }
    /// What iOS 18 reads instead of `supportedModes`.
    static let openAppWhenRun = true

    @MainActor
    func perform() async throws -> some IntentResult {
        AppRouter.shared.open(.assignSpools)
        return .result()
    }
}

struct SpoolKidShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: AssignSpoolToLocationIntent(),
            phrases: ["Assign a spool in \(.applicationName)"],
            shortTitle: LocalizedStringResource("Assign Spool", comment: "Short name of the Assign Spool to Location shortcut, under its icon."),
            systemImageName: "mappin.and.ellipse"
        )
    }
}
