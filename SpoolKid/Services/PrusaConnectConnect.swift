//
//  PrusaConnectConnect.swift
//  SpoolKid
//
//  Purpose: Add Printer's checks for Prusa Connect Local, each stopping at the
//  first failure with its own message: the server answers as PCL, its version
//  is one SpoolKid was measured against, whether it needs a sign-in, and the
//  printers it lists. Also polls an app pairing to its token.
//

//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

import Foundation

nonisolated enum PrusaConnectConnect {
    /// The only version measured (2026-12-14).
    static let minimumVersion = "0.1.0-beta.3"

    nonisolated enum Failure: Error, Equatable {
        case client(PrusaConnectError)
        case tooOld(String)
        /// The server needs a credential and the one given (or none) was refused.
        case signInNeeded
        case noPrinters
        case pairingDenied
        case pairingExpired

        var message: String {
            switch self {
            case .client(let error): error.message
            case .tooOld(let version):
                String(localized: "This Prusa Connect is version \(version). Update Prusa Connect to \(PrusaConnectConnect.minimumVersion) or later.",
                       comment: "Add Printer, Prusa form: the Prusa Connect Local server is too old. First placeholder is its version, second the minimum.")
            case .signInNeeded:
                String(localized: "Pair SpoolKid with Prusa Connect, or paste an operator key.",
                       comment: "Add Printer, Prusa form: the server needs a sign-in before it lists printers.")
            case .noPrinters:
                String(localized: "Prusa Connect lists no printers you can operate. Add your printer in Prusa Connect first.",
                       comment: "Add Printer, Prusa form: the server answered, but lists no printer this sign-in may operate.")
            case .pairingDenied:
                String(localized: "The pairing was denied in Prusa Connect.",
                       comment: "Add Printer, Prusa form: the person denied SpoolKid's pairing request in the Prusa Connect web app.")
            case .pairingExpired:
                String(localized: "The pairing expired. Start it again.",
                       comment: "Add Printer, Prusa form: the pairing code timed out (ten minutes) or is unknown.")
            }
        }
    }

    nonisolated struct Server: Equatable, Sendable {
        let version: String
        let instanceID: String?
        /// An `open` server needs no credential.
        let isOpen: Bool
    }

    /// The server answers as PCL, at a supported version.
    static func server(_ client: PrusaConnectClient) async -> Result<Server, Failure> {
        let health: PCLHealth
        do { health = try await client.health() } catch { return .failure(failure(error)) }
        guard isSupported(health.version) else { return .failure(.tooOld(health.version)) }
        let mode = (try? await client.setup())?.mode
        return .success(Server(version: health.version, instanceID: health.instanceID, isOpen: mode == "open"))
    }

    /// The printers this credential may operate.
    static func printers(_ client: PrusaConnectClient) async -> Result<[PCLDevice], Failure> {
        do {
            let devices = try await client.devices()
            let operable = devices.filter { $0.allows("core.command.load_filament") || $0.verbs == nil }
            return operable.isEmpty ? .failure(.noPrinters) : .success(operable)
        } catch PrusaConnectError.tokenRefused {
            return .failure(.signInNeeded)
        } catch {
            return .failure(failure(error))
        }
    }

    /// Polls a pairing until it is approved, denied or expires; nil when the task was cancelled.
    static func waitForToken(_ client: PrusaConnectClient, pairing: PCLPairing,
                             sleep: @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }) async -> Result<String, Failure>? {
        var interval = max(pairing.interval, 1)
        let deadline = ContinuousClock.now + .seconds(pairing.expiresIn)
        while ContinuousClock.now < deadline {
            do { try await sleep(.seconds(interval)) } catch { return nil }
            do {
                switch try await client.collectPairing(deviceCode: pairing.deviceCode) {
                case .pending: continue
                case .slowDown: interval += 5
                case .approved(let token): return .success(token)
                case .denied: return .failure(.pairingDenied)
                case .expired: return .failure(.pairingExpired)
                }
            } catch {
                return .failure(failure(error))
            }
        }
        return .failure(.pairingExpired)
    }

    /// Semantic versions with a pre-release: 0.1.0-beta.3 < 0.1.0-beta.10 < 0.1.0.
    static func isSupported(_ version: String) -> Bool {
        compare(version, minimumVersion) != .orderedAscending
    }

    static func compare(_ a: String, _ b: String) -> ComparisonResult {
        let (coreA, preA) = split(a)
        let (coreB, preB) = split(b)
        for index in 0..<max(coreA.count, coreB.count) {
            let x = index < coreA.count ? coreA[index] : 0
            let y = index < coreB.count ? coreB[index] : 0
            if x != y { return x < y ? .orderedAscending : .orderedDescending }
        }
        switch (preA.isEmpty, preB.isEmpty) {
        case (true, true): return .orderedSame
        case (true, false): return .orderedDescending
        case (false, true): return .orderedAscending
        case (false, false): break
        }
        for index in 0..<max(preA.count, preB.count) {
            guard index < preA.count else { return .orderedAscending }
            guard index < preB.count else { return .orderedDescending }
            let x = preA[index], y = preB[index]
            if let nx = Int(x), let ny = Int(y) {
                if nx != ny { return nx < ny ? .orderedAscending : .orderedDescending }
            } else if x != y {
                return x < y ? .orderedAscending : .orderedDescending
            }
        }
        return .orderedSame
    }

    private static func split(_ version: String) -> ([Int], [String]) {
        let trimmed = version.trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "v"))
        let parts = trimmed.split(separator: "-", maxSplits: 1).map(String.init)
        let core = (parts.first ?? "").split(separator: ".").map { Int($0) ?? 0 }
        let pre = parts.count > 1 ? parts[1].split(separator: ".").map(String.init) : []
        return (core, pre)
    }

    private static func failure(_ error: Error) -> Failure {
        .client((error as? PrusaConnectError) ?? .unreachable)
    }
}
