//
//  BamBuddyService.swift
//  SpoolKid
//
//  Purpose: The app's connection to BamBuddy: its address and API key, the
//  printer chosen there, that printer's AMS layout, and Mount — putting a
//  Spoolman spool into a slot and waiting for the printer to report it.
//
//  One shared instance (`shared`), not an environment object: Mount runs from
//  sheets and the location page, and a missing `environmentObject` there is a
//  crash, where a missing BamBuddy should only mean "no Mount".
//

//
// Copyright (c) 2026 Greg Stephens. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

import Foundation
import Combine
import os

enum BamBuddyConnection: Equatable {
    case notConfigured
    case connecting
    case online
    case offline(String)
}

/// What became of a Mount. Only `.failed` means BamBuddy did not take it.
enum BamBuddyMountOutcome: Equatable {
    /// The printer reports the slot loaded with the spool's material and colour.
    case confirmed
    /// BamBuddy saved it, but the printer is not connected to BamBuddy; the
    /// slot is configured when it reconnects.
    case savedPrinterOffline
    /// BamBuddy saved it, but the printer did not report the change in time.
    case savedNotConfirmed
    case failed(String)
}

/// Whether BamBuddy reads the same Spoolman as SpoolKid. Compared by data,
/// not address: one server is often reached by several addresses (a Docker
/// name, a LAN address, a host name), and two servers can share a host name.
enum SpoolmanMatch: Equatable {
    case same
    /// BamBuddy's Spoolman lacks the spool, or has another spool under its id.
    case different
    /// Not checked: no date to compare, or BamBuddy did not answer (a key
    /// without the inventory read permission, say).
    case unknown
}

@MainActor
final class BamBuddyService: ObservableObject {
    static let shared = BamBuddyService()

    @Published private(set) var connection: BamBuddyConnection = .notConfigured
    @Published private(set) var version: String?
    /// The Spoolman address BamBuddy uses, to compare with SpoolKid's own.
    @Published private(set) var spoolmanURL: String?
    @Published private(set) var printers: [BamBuddyPrinter] = []
    @Published private(set) var status: BamBuddyPrinterStatus?
    @Published private(set) var selectedPrinterId: Int?

    private let defaults: UserDefaults
    private let send: BamBuddyClient.Send?
    private let readAPIKey: () -> String?
    private let writeAPIKey: (String?) -> Void
    private let pause: (Duration) async -> Void
    /// Status reads after an assignment before giving up on the read-back.
    private let readBackAttempts: Int
    private let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "SpoolKid", category: "BamBuddy")

    init(
        defaults: UserDefaults = .standard,
        send: BamBuddyClient.Send? = nil,
        readAPIKey: @escaping () -> String? = { KeychainStore.read(account: KeychainStore.bamBuddyAPIKeyAccount) },
        writeAPIKey: @escaping (String?) -> Void = { key in
            if let key, !key.isEmpty {
                _ = KeychainStore.save(key, account: KeychainStore.bamBuddyAPIKeyAccount)
            } else {
                _ = KeychainStore.delete(account: KeychainStore.bamBuddyAPIKeyAccount)
            }
        },
        pause: @escaping (Duration) async -> Void = { try? await Task.sleep(for: $0) },
        readBackAttempts: Int = 8
    ) {
        self.defaults = defaults
        self.send = send
        self.readAPIKey = readAPIKey
        self.writeAPIKey = writeAPIKey
        self.pause = pause
        self.readBackAttempts = readBackAttempts
        let id = defaults.integer(forKey: AppConfig.bamBuddyPrinterIdKey)
        selectedPrinterId = id > 0 ? id : nil
    }

    // MARK: - Settings

    var address: String { defaults.string(forKey: AppConfig.bamBuddyURLKey) ?? "" }
    var hasAPIKey: Bool { !(readAPIKey() ?? "").isEmpty }

    nonisolated static func isConfigured(address: String) -> Bool {
        ServerAddress.isUsable(address)
    }

    /// Whether the Printer tab and Mount use BamBuddy right now.
    nonisolated static func isActive(defaults: UserDefaults = .standard) -> Bool {
        PrinterKind.stored(in: defaults) == .bambuddy
            && isConfigured(address: defaults.string(forKey: AppConfig.bamBuddyURLKey) ?? "")
    }

    var selectedPrinter: BamBuddyPrinter? { printers.first { $0.id == selectedPrinterId } }

    /// Saves the address and, when one is typed, the key. A nil key keeps
    /// the stored one; an empty one removes it.
    func save(address: String, apiKey: String?) {
        if address != self.address {
            defaults.set(address, forKey: AppConfig.bamBuddyURLKey)
            choosePrinter(nil)
            printers = []
            status = nil
        }
        if let apiKey { writeAPIKey(apiKey.trimmingCharacters(in: .whitespacesAndNewlines)) }
    }

    func choosePrinter(_ printer: BamBuddyPrinter?) {
        selectedPrinterId = printer?.id
        if let printer {
            defaults.set(printer.id, forKey: AppConfig.bamBuddyPrinterIdKey)
            defaults.set(printer.name, forKey: AppConfig.bamBuddyPrinterNameKey)
        } else {
            defaults.removeObject(forKey: AppConfig.bamBuddyPrinterIdKey)
            defaults.removeObject(forKey: AppConfig.bamBuddyPrinterNameKey)
        }
        status = nil
    }

    func remove() {
        defaults.removeObject(forKey: AppConfig.bamBuddyURLKey)
        writeAPIKey(nil)
        choosePrinter(nil)
        printers = []
        version = nil
        spoolmanURL = nil
        connection = .notConfigured
    }

    private func client() -> BamBuddyClient {
        BamBuddyClient(baseURL: address, apiKey: readAPIKey(), send: send)
    }

    // MARK: - Connection

    /// Checks, in order: the server is BamBuddy and new enough, the key is
    /// accepted and BamBuddy runs in Spoolman mode, and it has a printer.
    func connect() async {
        guard Self.isConfigured(address: address) else {
            connection = .notConfigured
            return
        }
        connection = .connecting
        let client = client()
        do {
            let version = try await client.version()
            self.version = version
            guard BamBuddyVersion.isAtLeast(version) else {
                connection = .offline(String(localized: "BamBuddy \(version) is too old. SpoolKid needs \(BamBuddyVersion.minimum) or later.", comment: "Error when the BamBuddy server is older than SpoolKid supports. First %@ is its version, second the minimum."))
                return
            }

            let spoolman = try await client.spoolmanStatus()
            spoolmanURL = spoolman.url
            guard spoolman.enabled else {
                connection = .offline(String(localized: "Turn on Spoolman in BamBuddy's settings. SpoolKid mounts Spoolman spools, and BamBuddy keeps them apart from its built-in inventory.", comment: "Error when BamBuddy is not in Spoolman mode."))
                return
            }
            guard spoolman.connected else {
                connection = .offline(String(localized: "BamBuddy cannot reach its Spoolman server right now.", comment: "Error when BamBuddy is in Spoolman mode but its Spoolman is unreachable."))
                return
            }

            let printers = try await client.printers()
            self.printers = printers
            guard !printers.isEmpty else {
                connection = .offline(String(localized: "BamBuddy has no printers yet. Add your printer in BamBuddy first.", comment: "Error when BamBuddy lists no printers."))
                return
            }
            if selectedPrinter == nil {
                choosePrinter(printers.count == 1 ? printers[0] : nil)
            }
            connection = .online
            await refreshStatus()
        } catch {
            logger.error("BamBuddy connect failed: \(error.localizedDescription, privacy: .public)")
            connection = .offline(error.localizedDescription)
        }
    }

    /// Reloads the chosen printer's AMS layout. Nil on failure, with the
    /// reason; the last good layout stays.
    @discardableResult
    func refreshStatus() async -> String? {
        guard let printerId = selectedPrinterId else { return nil }
        do {
            status = try await client().printerStatus(printerId: printerId)
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    // MARK: - Same Spoolman

    /// Looks up spool `spoolId` in BamBuddy's Spoolman and compares when it
    /// was registered with `registered`, SpoolKid's own reading. Spoolman
    /// stamps that on creation, so a spool id and its registration time
    /// identify one Spoolman database however its server is addressed.
    func spoolmanMatch(spoolId: Int, registered: Date?) async -> SpoolmanMatch {
        guard let registered else { return .unknown }
        do {
            guard let theirs = try await client().spoolmanSpoolRegistered(id: spoolId) else { return .unknown }
            return abs(theirs.timeIntervalSince(registered)) < 0.001 ? .same : .different
        } catch BamBuddyError.http(status: 404, _) {
            return .different
        } catch {
            logger.info("Spoolman comparison skipped: \(error.localizedDescription, privacy: .public)")
            return .unknown
        }
    }

    // MARK: - Mount

    /// Puts `spoolId` (a Spoolman spool id) into `slot`, then reads the slot
    /// back until it shows the spool's material — and colour, when known.
    /// With `registered`, first checks that BamBuddy's Spoolman has this very
    /// spool, and refuses when it has another one under the id.
    func mount(
        spoolId: Int, registered: Date? = nil, at slot: BambuSlot,
        expectedMaterial: String?, expectedColorHex: String?
    ) async -> BamBuddyMountOutcome {
        if await spoolmanMatch(spoolId: spoolId, registered: registered) == .different {
            return .failed(Self.differentSpoolmanReason)
        }
        let client = client()
        do {
            try await client.assign(spoolmanSpoolId: spoolId, to: slot)
        } catch {
            logger.error("BamBuddy mount failed: \(error.localizedDescription, privacy: .public)")
            return .failed(error.localizedDescription)
        }

        for attempt in 0..<readBackAttempts {
            if attempt > 0 { await pause(.milliseconds(1500)) }
            guard let status = try? await client.printerStatus(printerId: slot.printerId) else { continue }
            if slot.printerId == selectedPrinterId { self.status = status }
            guard status.connected else { return .savedPrinterOffline }
            if let tray = status.tray(at: slot),
               Self.shows(tray, material: expectedMaterial, colorHex: expectedColorHex) {
                return .confirmed
            }
        }
        return .savedNotConfirmed
    }

    static var differentSpoolmanReason: String {
        String(localized: "BamBuddy's Spoolman does not have this spool. BamBuddy and SpoolKid must use the same Spoolman server.", comment: "Reason a Mount was refused: the spool id means another spool, or none, in the Spoolman BamBuddy uses.")
    }

    /// The printer writes its own material names ("PLA" for "PLA+", "PETG"
    /// for "PETG HF"), so a material only has to share its first word.
    nonisolated static func shows(_ tray: BamBuddyTray, material: String?, colorHex: String?) -> Bool {
        guard let trayMaterial = tray.material else { return false }
        if let colorHex = normalizedHex(colorHex), tray.colorHex != colorHex { return false }
        guard let material = material?.trimmingCharacters(in: .whitespaces), !material.isEmpty else { return true }
        func stem(_ text: String) -> String {
            String(text.uppercased().prefix { $0.isLetter })
        }
        return stem(trayMaterial) == stem(material)
    }

    nonisolated static func normalizedHex(_ hex: String?) -> String? {
        let cleaned = (hex ?? "").trimmingCharacters(in: .whitespaces)
            .trimmingCharacters(in: CharacterSet(charactersIn: "#")).uppercased()
        guard cleaned.count >= 6, cleaned.allSatisfy(\.isHexDigit) else { return nil }
        return String(cleaned.prefix(6))
    }
}
