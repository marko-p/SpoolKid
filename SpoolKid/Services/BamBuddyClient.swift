//
//  BamBuddyClient.swift
//  SpoolKid
//
//  Purpose: The five BamBuddy REST calls SpoolKid makes, and nothing else.
//  SpoolKid never talks to the printer's MQTT: BamBuddy holds that connection,
//  records which spool is in which slot, and configures the slot itself when a
//  spool is assigned (issue #1, "talk to BamBuddy, not to the printer").
//
//  The transport is a closure so tests answer requests directly, without a
//  shared URLProtocol stub.
//

//
// Copyright (c) 2026 Greg Stephens. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

import Foundation

nonisolated enum BamBuddyError: Error, Equatable, LocalizedError {
    case invalidAddress
    case unreachable(String)
    case unauthorized
    case webPage
    case http(status: Int, detail: String?)
    case badResponse

    var errorDescription: String? {
        switch self {
        case .invalidAddress:
            return String(localized: "The BamBuddy address is not valid.", comment: "Error when the BamBuddy server address cannot be used.")
        case .unreachable(let reason):
            return String(localized: "BamBuddy could not be reached: \(reason)", comment: "Error when the BamBuddy server did not answer. %@ is the system's reason.")
        case .unauthorized:
            return String(localized: "BamBuddy refused the API key. Check the key and its permissions.", comment: "Error when BamBuddy answered 401 or 403.")
        case .webPage:
            return String(localized: "That address answered with a web page, not BamBuddy's API. Check the address and port.", comment: "Error when the BamBuddy address returned HTML instead of JSON.")
        case .http(let status, let detail):
            if let detail, !detail.isEmpty {
                return String(localized: "BamBuddy answered \(status): \(detail)", comment: "Error with BamBuddy's own message. %lld is the HTTP status code, %@ BamBuddy's message.")
            }
            return String(localized: "BamBuddy answered \(status).", comment: "Error when BamBuddy answered with an HTTP error and no message. %lld is the HTTP status code.")
        case .badResponse:
            return String(localized: "BamBuddy sent an answer SpoolKid does not understand. Is it version \(BamBuddyVersion.minimum) or later?", comment: "Error when BamBuddy's answer could not be decoded. %@ is the minimum BamBuddy version.")
        }
    }
}

nonisolated struct BamBuddySpoolmanStatus: Decodable, Equatable, Sendable {
    let enabled: Bool
    let connected: Bool
    let url: String?
}

nonisolated struct BamBuddyClient: Sendable {
    typealias Send = @Sendable (URLRequest) async throws -> (Data, URLResponse)

    let baseURL: String
    let apiKey: String?
    private let send: Send

    init(baseURL: String, apiKey: String?, send: Send? = nil) {
        self.baseURL = baseURL
        let key = apiKey?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        self.apiKey = key.isEmpty ? nil : key
        self.send = send ?? { try await URLSession.shared.data(for: $0) }
    }

    // MARK: - Calls

    /// Unauthenticated in BamBuddy, so it also tells "wrong address" apart from
    /// "wrong key".
    func version() async throws -> String {
        struct Reply: Decodable { let version: String }
        let reply: Reply = try await request("GET", "/api/v1/updates/version")
        return reply.version
    }

    func spoolmanStatus() async throws -> BamBuddySpoolmanStatus {
        try await request("GET", "/api/v1/spoolman/status")
    }

    func printers() async throws -> [BamBuddyPrinter] {
        try await request("GET", "/api/v1/printers/")
    }

    func printerStatus(printerId: Int) async throws -> BamBuddyPrinterStatus {
        try await request("GET", "/api/v1/printers/\(printerId)/status")
    }

    /// When Spoolman registered spool `id`, read through BamBuddy from the
    /// Spoolman BamBuddy uses. Nil when BamBuddy sends no date.
    func spoolmanSpoolRegistered(id: Int) async throws -> Date? {
        struct Reply: Decodable {
            let createdAt: String?
            enum CodingKeys: String, CodingKey { case createdAt = "created_at" }
        }
        let reply: Reply = try await request("GET", "/api/v1/spoolman/inventory/spools/\(id)")
        return FlexibleDateParser.date(from: reply.createdAt)
    }

    /// Records the spool in the slot and, best-effort, configures the slot on
    /// the printer over MQTT. `move` takes it out of any other slot it held.
    func assign(spoolmanSpoolId: Int, to slot: BambuSlot) async throws {
        let body: [String: Any] = [
            "spoolman_spool_id": spoolmanSpoolId,
            "printer_id": slot.printerId,
            "ams_id": slot.amsId,
            "tray_id": slot.trayId,
            "move": true
        ]
        _ = try await raw("POST", "/api/v1/spoolman/inventory/slot-assignments", body: body)
    }

    // MARK: - Transport

    private func request<T: Decodable>(_ method: String, _ endpoint: String, body: [String: Any]? = nil) async throws -> T {
        let data = try await raw(method, endpoint, body: body)
        do {
            return try JSONDecoder().decode(T.self, from: data)
        } catch {
            throw BamBuddyError.badResponse
        }
    }

    func makeRequest(_ method: String, _ endpoint: String, body: [String: Any]? = nil) throws -> URLRequest {
        guard let url = try? ServerAddress.requestURL(baseURL, endpoint: endpoint) else {
            throw BamBuddyError.invalidAddress
        }
        var request = URLRequest(url: url, timeoutInterval: 15)
        request.httpMethod = method
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let apiKey { request.setValue(apiKey, forHTTPHeaderField: "X-API-Key") }
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: body, options: [.sortedKeys])
        }
        return request
    }

    private func raw(_ method: String, _ endpoint: String, body: [String: Any]? = nil) async throws -> Data {
        let request = try makeRequest(method, endpoint, body: body)
        let data: Data, response: URLResponse
        do {
            (data, response) = try await send(request)
        } catch {
            throw BamBuddyError.unreachable(error.localizedDescription)
        }
        guard let http = response as? HTTPURLResponse else { throw BamBuddyError.badResponse }
        if ServerResponseCheck.isWebPageInsteadOfData(statusCode: http.statusCode, mimeType: http.mimeType) {
            throw BamBuddyError.webPage
        }
        switch http.statusCode {
        case 200...299: return data
        case 401, 403: throw BamBuddyError.unauthorized
        default: throw BamBuddyError.http(status: http.statusCode, detail: Self.detail(in: data))
        }
    }

    /// FastAPI's `{"detail": "…"}`, or a validation error's
    /// `{"detail": [{"msg": "…"}, …]}`.
    static func detail(in data: Data) -> String? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        if let text = object["detail"] as? String { return text }
        if let list = object["detail"] as? [[String: Any]] {
            let messages = list.compactMap { $0["msg"] as? String }
            return messages.isEmpty ? nil : messages.joined(separator: "; ")
        }
        return nil
    }
}
