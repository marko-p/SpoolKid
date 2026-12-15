//
//  BamBuddyClient.swift
//  SpoolKid
//
//  Purpose: The REST client for a BamBuddy server. Every request carries the
//  printer's API key as X-API-Key and goes to the address the person typed, under
//  /api/v1. A web page is never data: it is `.notBamBuddy` whatever its status,
//  and every other answer maps to one BamBuddyError, so a caller never reads a
//  refusal as success.
//

//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

import Foundation
import os

nonisolated enum BamBuddyError: Error, Equatable {
    /// The typed address is not a usable server address.
    case unusableAddress
    /// No answer at all: the address is wrong, BamBuddy is not running, or the network is down.
    case unreachable
    /// An answer that is not BamBuddy's data: a web page, whatever its status.
    case notBamBuddy
    /// BamBuddy does not accept the API key (401).
    case keyRefused
    /// The key lacks the scope for this request (403); the detail is BamBuddy's own text.
    case forbidden(String)
    /// BamBuddy does not have what was asked for (404); the detail is BamBuddy's own text.
    case notFound(String)
    /// Any other refusal, with its status and BamBuddy's own text (empty when it sent none).
    case refused(status: Int, detail: String)
    /// A 2xx answer that does not decode as the data it should be.
    case badReply

    var message: String {
        switch self {
        case .unusableAddress:
            return String(localized: "That BamBuddy address can't be used.",
                          comment: "Error when connecting to a BamBuddy server: the typed address is not usable.")
        case .unreachable:
            return String(localized: "BamBuddy didn't answer at that address. Check the address and that BamBuddy is running.",
                          comment: "Error when connecting to a BamBuddy server: no answer at all from the address.")
        case .notBamBuddy:
            return String(localized: "The address answered, but not with BamBuddy. Check that it is your BamBuddy address, not a page inside it.",
                          comment: "Error when connecting to a BamBuddy server: the address sent a web page instead of BamBuddy's data.")
        case .keyRefused:
            return String(localized: "BamBuddy doesn't accept this API key. Check the key.",
                          comment: "Error when connecting to a BamBuddy server: BamBuddy answered 401 to the API key.")
        case .forbidden(let detail):
            return String(localized: "BamBuddy refused the request: \(detail)",
                          comment: "Error from a BamBuddy server: the API key lacks the permission. %@ is BamBuddy's own explanation.")
        case .notFound(let detail):
            return String(localized: "BamBuddy couldn't find it: \(detail)",
                          comment: "Error from a BamBuddy server: the thing asked for does not exist. %@ is BamBuddy's own explanation.")
        case .refused(let status, let detail):
            // BamBuddy's own explanation, when it sent one, follows the localized sentence.
            let sentence = String(localized: "BamBuddy refused the request (HTTP \(status)).",
                                  comment: "Error from a BamBuddy server: the request was refused. %lld is the HTTP status code.")
            return detail.isEmpty ? sentence : sentence + " " + detail
        case .badReply:
            return String(localized: "BamBuddy sent a reply SpoolKid doesn't understand.",
                          comment: "Error from a BamBuddy server: a successful answer that does not have the expected data.")
        }
    }
}

nonisolated struct BamBuddyClient: Sendable {
    nonisolated private static let logger = Logger(subsystem: "com.markopraprotnik.SpoolKid", category: "BamBuddyClient")
    nonisolated private static let timeout: TimeInterval = 10

    private let base: ServerAddress?
    private let apiKey: String
    private let session: URLSession

    init(address: String, apiKey: String, session: URLSession = .shared) {
        self.base = try? ServerAddress.parse(address).get()
        self.apiKey = apiKey
        self.session = session
    }

    func version() async throws -> String {
        let reply: VersionReply = try await get("/api/v1/updates/version")
        return reply.version
    }

    func printers() async throws -> [BamBuddyPrinterSummary] {
        try await get("/api/v1/printers/")
    }

    func status(printerID: Int) async throws -> BamBuddyStatus {
        try await get("/api/v1/printers/\(printerID)/status")
    }

    func spoolmanStatus() async throws -> BamBuddySpoolmanStatus {
        try await get("/api/v1/spoolman/status")
    }

    func spool(id: Int) async throws -> BamBuddySpool {
        try await get("/api/v1/spoolman/inventory/spools/\(id)")
    }

    func assignments() async throws -> [BamBuddySlotAssignment] {
        try await get("/api/v1/spoolman/inventory/slot-assignments/all")
    }

    /// Records the spool in the slot and moves it out of any other slot (`move` is always true:
    /// with `false` one spool could sit in two slots). The 200 means BamBuddy took the record, not
    /// that the printer has the spool; the caller confirms that from the printer's status.
    func assign(spoolID: Int, printerID: Int, slot: BambuSlot) async throws {
        let body = AssignBody(spoolmanSpoolId: spoolID, printerId: printerID, amsId: slot.ams, trayId: slot.tray, move: true)
        let data = try JSONEncoder.bamBuddySnakeCase.encode(body)
        _ = try await send("POST", "/api/v1/spoolman/inventory/slot-assignments", body: data)
    }

    /// Loads the spool in `trayID` into the printer's extruder. The printer's own reply is not the
    /// load's result: the caller confirms it from the printer's status.
    func load(printerID: Int, trayID: Int) async throws {
        _ = try await send("POST", "/api/v1/printers/\(printerID)/ams/load",
                           query: [URLQueryItem(name: "tray_id", value: String(trayID))], body: nil)
    }

    func unload(printerID: Int) async throws {
        _ = try await send("POST", "/api/v1/printers/\(printerID)/ams/unload", body: nil)
    }

    /// Asks the printer to read the spool's RFID tag again.
    func rereadSlot(printerID: Int, ams: Int, slot: Int) async throws {
        _ = try await send("POST", "/api/v1/printers/\(printerID)/ams/\(ams)/slot/\(slot)/refresh", body: nil)
    }

    func refreshStatus(printerID: Int) async throws {
        _ = try await send("POST", "/api/v1/printers/\(printerID)/refresh-status", body: nil)
    }

    func startDrying(printerID: Int, ams: Int, tempC: Int, hours: Int) async throws {
        _ = try await send("POST", "/api/v1/printers/\(printerID)/drying/start",
                           query: [URLQueryItem(name: "ams_id", value: String(ams)),
                                   URLQueryItem(name: "temp", value: String(tempC)),
                                   URLQueryItem(name: "duration", value: String(hours))],
                           body: nil)
    }

    func stopDrying(printerID: Int, ams: Int) async throws {
        _ = try await send("POST", "/api/v1/printers/\(printerID)/drying/stop",
                           query: [URLQueryItem(name: "ams_id", value: String(ams))], body: nil)
    }

    /// Clears the spool's slot record in BamBuddy.
    func removeAssignment(spoolID: Int) async throws {
        _ = try await send("DELETE", "/api/v1/spoolman/inventory/slot-assignments/\(spoolID)", body: nil)
    }

    // MARK: - Transport

    private func get<T: Decodable>(_ path: String) async throws -> T {
        try decode(T.self, from: try await send("GET", path, body: nil))
    }

    /// One request, mapped to the reply's data or to one BamBuddyError. `query` is appended to
    /// the path, percent-encoded by URLComponents.
    private func send(_ method: String, _ path: String, query: [URLQueryItem] = [], body: Data?) async throws -> Data {
        var endpoint = path
        if !query.isEmpty {
            var components = URLComponents()
            components.queryItems = query
            endpoint += "?" + (components.percentEncodedQuery ?? "")
        }
        guard let base, let url = base.url(endpoint: endpoint) else { throw BamBuddyError.unusableAddress }
        var request = URLRequest(url: url, timeoutInterval: Self.timeout)
        request.httpMethod = method
        request.setValue(apiKey, forHTTPHeaderField: "X-API-Key")
        if let body {
            request.httpBody = body
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            Self.logger.error("BamBuddy \(method, privacy: .public) \(path, privacy: .public) got no answer: \(error.localizedDescription, privacy: .public)")
            throw BamBuddyError.unreachable
        }
        guard let http = response as? HTTPURLResponse else { throw BamBuddyError.unreachable }

        // A web page is never data, whatever its status: it is a proxy's page or the wrong address.
        if ServerResponseCheck.isWebPage(mimeType: http.mimeType) { throw BamBuddyError.notBamBuddy }
        switch http.statusCode {
        case 200...299: return data
        case 401: throw BamBuddyError.keyRefused
        case 403: throw BamBuddyError.forbidden(Self.detail(of: data))
        case 404: throw BamBuddyError.notFound(Self.detail(of: data))
        default: throw BamBuddyError.refused(status: http.statusCode, detail: Self.detail(of: data))
        }
    }

    private func decode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        do {
            return try JSONDecoder.bamBuddySnakeCase.decode(T.self, from: data)
        } catch {
            Self.logger.error("BamBuddy reply did not decode as \(String(describing: T.self), privacy: .public): \(error.localizedDescription, privacy: .public)")
            throw BamBuddyError.badReply
        }
    }

    /// BamBuddy's own explanation: the `detail` field when it is a string, else empty.
    nonisolated private static func detail(of data: Data) -> String {
        (try? JSONDecoder().decode(ErrorDetail.self, from: data))?.detail ?? ""
    }
}

// MARK: - Wire types

nonisolated private struct VersionReply: Decodable {
    let version: String
}

nonisolated private struct ErrorDetail: Decodable {
    let detail: String?
}

nonisolated private struct AssignBody: Encodable {
    let spoolmanSpoolId: Int
    let printerId: Int
    let amsId: Int
    let trayId: Int
    let move: Bool
}

private extension JSONDecoder {
    /// BamBuddy's JSON is snake_case with ISO 8601 dates (`created_at` is `2026-12-11T00:30:16Z`).
    nonisolated static var bamBuddySnakeCase: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}

private extension JSONEncoder {
    nonisolated static var bamBuddySnakeCase: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.keyEncodingStrategy = .convertToSnakeCase
        return encoder
    }
}
