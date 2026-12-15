//
//  PrusaConnectClient.swift
//  SpoolKid
//
//  Purpose: The REST client for Prusa Connect Local (PCL) and its Spoolman
//  Connect extension. Written from PCL's /openapi.json, its docs and live
//  probes (clean room). Every failure is one PrusaConnectError keyed on the
//  HTTP status and PCL's stable `code`; PCL's and Spoolman Connect's own
//  `detail` text is never shown (Spoolman Connect's is always German).
//

//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

import Foundation
import os

nonisolated enum PrusaConnectError: Error, Equatable {
    /// The typed address is not a usable server address.
    case unusableAddress
    /// No answer at all.
    case unreachable
    /// An answer that is not PCL's data: a web page, whatever its status.
    case notPrusaConnect
    /// PCL does not accept the token or key (401).
    case tokenRefused
    /// The credential may not do this (403).
    case forbidden
    /// PCL does not have it (404).
    case notFound
    /// The record changed since it was read (409).
    case conflict
    /// PCL or the extension refused the content (422), such as an unknown spool.
    case unprocessable
    /// Any other refusal: its status, PCL's stable `code` and the `trace_id` to report.
    case refused(status: Int, code: String, traceID: String?)
    /// A 2xx answer that does not decode.
    case badReply

    var message: String {
        switch self {
        case .unusableAddress:
            String(localized: "That Prusa Connect address can't be used.",
                   comment: "Error when connecting to Prusa Connect Local: the typed address is not usable. Prusa Connect is a product name.")
        case .unreachable:
            String(localized: "Prusa Connect didn't answer at that address. Check the address and that Prusa Connect is running.",
                   comment: "Error when connecting to Prusa Connect Local: no answer at all from the address.")
        case .notPrusaConnect:
            String(localized: "The address answered, but not with Prusa Connect. Check that it is your Prusa Connect address.",
                   comment: "Error when connecting to Prusa Connect Local: the address sent a web page or something else instead of Prusa Connect's data.")
        case .tokenRefused:
            String(localized: "Prusa Connect doesn't accept SpoolKid's sign-in any more. Pair SpoolKid again in Printer Settings.",
                   comment: "Error from Prusa Connect Local: the stored token or key was refused (expired or revoked).")
        case .forbidden:
            String(localized: "Your Prusa Connect sign-in isn't allowed to operate this printer.",
                   comment: "Error from Prusa Connect Local: the token or key lacks the operate permission for this printer.")
        case .notFound:
            String(localized: "Prusa Connect no longer lists this printer.",
                   comment: "Error from Prusa Connect Local: the printer (or the thing asked for) is gone.")
        case .conflict:
            String(localized: "Someone changed this printer's spools meanwhile. Try again.",
                   comment: "Error from Prusa Connect Local: the spool assignment changed between reading and writing it.")
        case .unprocessable:
            String(localized: "This spool isn't active in Spoolman Connect's Spoolman.",
                   comment: "Error from Prusa Connect Local: the Spoolman Connect extension refused the spool (unknown or archived). Spoolman Connect and Spoolman are product names.")
        case .refused(let status, let code, let traceID):
            refusedMessage(status: status, code: code, traceID: traceID)
        case .badReply:
            String(localized: "Prusa Connect sent a reply SpoolKid doesn't understand.",
                   comment: "Error from Prusa Connect Local: a successful answer without the expected data.")
        }
    }

    private func refusedMessage(status: Int, code: String, traceID: String?) -> String {
        let sentence = String(localized: "Prusa Connect refused the request (HTTP \(status)).",
                              comment: "Error from Prusa Connect Local: the request was refused. %lld is the HTTP status code.")
        // PCL's stable code and trace id help a bug report; its prose is not shown.
        let reference = [code.isEmpty ? nil : code, traceID].compactMap { $0 }.joined(separator: " · ")
        return reference.isEmpty ? sentence : sentence + " (" + reference + ")"
    }
}

nonisolated struct PrusaConnectClient: Sendable {
    nonisolated private static let logger = Logger(subsystem: "com.markopraprotnik.SpoolKid", category: "PrusaConnectClient")
    nonisolated static let timeout: TimeInterval = 10
    /// The name the person sees when approving the pairing.
    nonisolated static let pairingAppName = "SpoolKid"

    private let base: ServerAddress?
    private let token: String
    private let session: URLSession

    init(address: String, token: String, session: URLSession = .shared) {
        self.base = try? ServerAddress.parse(address).get()
        self.token = token
        self.session = session
    }

    var hasToken: Bool { !token.isEmpty }

    // MARK: - Server

    func health() async throws -> PCLHealth {
        try await get("/api/v1/health", signed: false)
    }

    func setup() async throws -> PCLSetup {
        try await get("/api/v1/setup", signed: false)
    }

    // MARK: - App pairing (RFC 8628)

    func startPairing(appName: String = PrusaConnectClient.pairingAppName) async throws -> PCLPairing {
        let body = try JSONSerialization.data(withJSONObject: ["app_name": appName, "scopes": ["operate"]])
        return try decode(PCLPairing.self, from: try await send("POST", "/api/v1/auth/app-pairings", body: body, signed: false))
    }

    func collectPairing(deviceCode: String) async throws -> PCLPairingPoll {
        let body = try JSONSerialization.data(withJSONObject: ["device_code": deviceCode])
        do {
            let data = try await send("POST", "/api/v1/auth/app-pairings/token", body: body, signed: false)
            struct Collected: Decodable { let token: String }
            return .approved(token: try decode(Collected.self, from: data).token)
        } catch PrusaConnectError.refused(400, let code, _) {
            switch code {
            case "core.auth/APP_PAIRING_PENDING": return .pending
            case "core.auth/APP_PAIRING_SLOW_DOWN": return .slowDown
            case "core.auth/APP_PAIRING_DENIED": return .denied
            default: return .expired
            }
        }
    }

    // MARK: - Printers

    func devices() async throws -> [PCLDevice] {
        let list: PCLDeviceList = try await get("/api/v1/devices?limit=50")
        return list.items
    }

    func device(id: String) async throws -> PCLDevice {
        try await get("/api/v1/devices/\(Self.segment(id))")
    }

    /// Sends one command. `ok: false` comes back as a reply, not a throw.
    func command(device: String, verb: String, args: [String: String] = [:]) async throws -> PCLCommandReply {
        let payload: [String: Any] = ["verb": verb, "args": args, "key": UUID().uuidString]
        let body = try JSONSerialization.data(withJSONObject: payload)
        return try decode(PCLCommandReply.self, from: try await send("POST", "/api/v1/devices/\(Self.segment(device))/commands", body: body))
    }

    func cameras() async throws -> [PCLCamera] {
        let list: PCLCameraList = try await get("/api/v1/cameras")
        return list.items
    }

    /// A camera's snapshot or stream, signed; nil when the address is unusable.
    func cameraRequest(_ path: String) -> URLRequest? {
        guard let url = base?.url(endpoint: path) else { return nil }
        var request = URLRequest(url: url, timeoutInterval: Self.timeout)
        if !token.isEmpty { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        return request
    }

    static func cameraPath(_ camera: String, stream: Bool) -> String {
        "/api/v1/cameras/\(segment(camera))/\(stream ? "stream" : "snapshot")"
    }

    // MARK: - Spoolman Connect

    func sinks() async throws -> [PCLResource] {
        let list: PCLResourceList = try await get("/api/v1/resources?kind=sink")
        return list.items
    }

    func positions(namespace: String) async throws -> [PCLPosition] {
        try await get("/api/v1/modules/\(Self.segment(namespace))/positions")
    }

    func spools(namespace: String) async throws -> [PCLSpool] {
        try await get("/api/v1/modules/\(Self.segment(namespace))/spools")
    }

    /// Writes one tool's spool (0 clears it). A 200 means the record took it; the caller reads it back.
    func setPosition(namespace: String, device: String, tool: String, spoolID: Int, version: Int) async throws {
        let payload: [String: Any] = ["device": device, "tool": tool, "spool_id": spoolID, "version": version]
        let body = try JSONSerialization.data(withJSONObject: payload)
        _ = try await send("POST", "/api/v1/modules/\(Self.segment(namespace))/positions", body: body)
    }

    // MARK: - Transport

    private func get<T: Decodable>(_ endpoint: String, signed: Bool = true) async throws -> T {
        try decode(T.self, from: try await send("GET", endpoint, body: nil, signed: signed))
    }

    private func send(_ method: String, _ endpoint: String, body: Data?, signed: Bool = true) async throws -> Data {
        guard let base, let url = base.url(endpoint: endpoint) else { throw PrusaConnectError.unusableAddress }
        var request = URLRequest(url: url, timeoutInterval: Self.timeout)
        request.httpMethod = method
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if signed, !token.isEmpty { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        if let body {
            request.httpBody = body
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            Self.logger.error("PCL \(method, privacy: .public) \(endpoint, privacy: .public) got no answer: \(error.localizedDescription, privacy: .public)")
            throw PrusaConnectError.unreachable
        }
        guard let http = response as? HTTPURLResponse else { throw PrusaConnectError.unreachable }
        // A web page is never data, whatever its status: a proxy's page or the wrong address.
        if ServerResponseCheck.isWebPage(mimeType: http.mimeType) { throw PrusaConnectError.notPrusaConnect }
        switch http.statusCode {
        case 200...299: return data
        case 401: throw PrusaConnectError.tokenRefused
        case 403: throw PrusaConnectError.forbidden
        case 404: throw PrusaConnectError.notFound
        case 409: throw PrusaConnectError.conflict
        case 422: throw PrusaConnectError.unprocessable
        default:
            let problem = try? JSONDecoder().decode(PCLProblem.self, from: data)
            Self.logger.error("PCL \(method, privacy: .public) \(endpoint, privacy: .public) refused: \(http.statusCode) \(problem?.code ?? "-", privacy: .public)")
            throw PrusaConnectError.refused(status: http.statusCode, code: problem?.code ?? "", traceID: problem?.traceID)
        }
    }

    private func decode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        do {
            return try JSONDecoder().decode(T.self, from: data)
        } catch {
            Self.logger.error("PCL reply did not decode as \(String(describing: T.self), privacy: .public): \(error.localizedDescription, privacy: .public)")
            throw PrusaConnectError.badReply
        }
    }

    /// One path segment, percent-encoded: ids and namespaces are PCL's own text.
    nonisolated static func segment(_ text: String) -> String {
        text.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed.subtracting(CharacterSet(charactersIn: "/"))) ?? text
    }
}
