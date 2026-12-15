//
//  SpoolmanConnectSetup.swift
//  SpoolKid
//
//  Purpose: What stands between a Prusa printer and Assign that the
//  person can set up in Prusa Connect Local: Spoolman Connect missing,
//  stopped, on another Spoolman, or not listing the printer yet. Drives
//  the setup guide, the Printer tab's reminder card and Assign's reasons.
//  Pure.
//

//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

import Foundation

nonisolated enum SpoolmanConnectSetup: Equatable, Sendable {
    case notInstalled
    case notRunning
    case otherSpoolman
    case printerNotListed

    /// The guide's three steps, in order.
    enum Step: Int, CaseIterable, Sendable {
        case install = 1, connect, printer
    }

    var step: Step {
        switch self {
        case .notInstalled: .install
        case .notRunning, .otherSpoolman: .connect
        case .printerNotListed: .printer
        }
    }

    var reason: String {
        switch self {
        case .notInstalled: PrusaAssignAvailability.installReason
        case .notRunning: PrusaAssignAvailability.notRunningReason
        case .otherSpoolman: PrusaAssignAvailability.otherSpoolmanReason
        case .printerNotListed: PrusaAssignAvailability.printerNotListedReason
        }
    }

    /// Nil while a read is missing, when Assign works, or when what stops it
    /// is nothing Prusa Connect can fix (SpoolKid has no spools).
    static func problem(
        sinks: [PCLResource]?, positions: [PCLPosition]?, deviceID: String,
        backendSpools: [Spool], connectSpools: [PCLSpool]?
    ) -> SpoolmanConnectSetup? {
        guard let sinks else { return nil }
        if let problem = problem(sinks: sinks) { return problem }
        guard let positions, let connectSpools else { return nil }
        guard positions.contains(where: { $0.device == deviceID }) else { return .printerNotListed }
        let active = backendSpools.filter { $0.archived != true }
        guard !active.isEmpty else { return nil }
        return PrusaAssignAvailability.sameSpoolman(active, connectSpools) ? nil : .otherSpoolman
    }

    /// The extension alone, for Add Printer, before a printer is saved.
    static func problem(sinks: [PCLResource]) -> SpoolmanConnectSetup? {
        guard let sink = sinks.first(where: \.isSpoolmanConnect) else { return .notInstalled }
        return sink.isRunning ? nil : .notRunning
    }

    /// Prusa Connect Local's Settings → Extensions page.
    static func extensionsURL(prusaConnect address: String) -> URL? {
        guard let base = try? ServerAddress.parse(address).get() else { return nil }
        return base.url(endpoint: "/settings/extensions")
    }

    /// The server SpoolKid reads spools from, for the guide's "use this
    /// address" line; nil for the on-device Library.
    static func serverAddress(connectionTarget: String) -> String? {
        guard let separator = connectionTarget.firstIndex(of: "|") else { return nil }
        let address = connectionTarget[connectionTarget.index(after: separator)...]
        return address.isEmpty ? nil : String(address)
    }
}
