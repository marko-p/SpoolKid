//
//  WriteCapture.swift
//  SpoolKid
//
//  Purpose: One failed tag write, as it leaves the phone.
//
//  The NFC sheet shows a failure as one line of the system's text — "Write
//  failed: Stack Error" (tester, iPhone 18 Pro Max, 2026-12-18) — and that
//  line is all a bug report had. The error's domain, code and underlying
//  errors, the tag, and the bytes that were being written are what a cause
//  can be found from, so a failed write keeps them here for the tester to
//  share from Help Improve SpoolKid. Every write kind and every format.
//

//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

import Foundation
import CoreNFC

nonisolated struct WriteCapture: Codable, Equatable {

    /// What the chip said about itself, asked after the failure.
    nonisolated struct Chip: Codable, Equatable {
        /// NTAG / Ultralight GET_VERSION reply, hex.
        let getVersion: String?
        /// ISO 15693 Get System Info.
        let icReference: Int?
        let blockSize: Int?
        let totalBlocks: Int?
    }

    /// One trace step of the write, from its session's start to the failure.
    nonisolated struct Event: Codable, Equatable {
        let at: Date
        let step: String
        let details: [String: String]
    }

    let capturedAt: Date
    let appVersion: String
    /// `ProcessInfo`'s version string, which carries the build as well.
    let systemVersion: String
    /// The hardware identifier, such as iPhone18,2.
    let deviceModel: String
    /// filament, location, slot, clear or clone.
    let write: String
    /// The format's name, such as OpenPrintTag, for a filament write.
    let format: String?
    let tagType: String?
    let uid: String?
    let chip: Chip?
    /// The message the NFC sheet showed.
    let failure: String
    let trace: [Event]

    static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return encoder
    }()

    static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }()

    /// The Diagnostics row. Format names are product names and stay as is.
    static func describe(format: String?, failure: String) -> String {
        guard let format, !format.isEmpty else { return failure }
        return "\(format) · \(failure)"
    }

    /// The hardware identifier (`utsname.machine`), such as iPhone18,2.
    static var deviceModel: String {
        var info = utsname()
        uname(&info)
        return withUnsafeBytes(of: &info.machine) { raw in
            String(decoding: raw.prefix { $0 != 0 }, as: UTF8.self)
        }
    }

    /// Writes the capture into a new capture directory and hands it to the
    /// store, which keeps it beside label scans and tag dumps.
    @discardableResult
    func keep() throws -> URL {
        let directory = try DiagnosticBundle.makeWorkDirectory(
            kind: DiagnosticCaptureKind.writeFailure.rawValue, at: capturedAt)
        try Self.encoder.encode(self).write(
            to: directory.appendingPathComponent(DiagnosticCaptureKind.writeFailure.manifestFilename))
        return try DiagnosticCaptureStore.keep(directory)
    }
}

/// Trace text for a write: errors in full, bytes as hex. Data, never
/// translated.
nonisolated enum WriteTrace {

    /// The system's text with its domain and code, for the NFC sheet: a
    /// screenshot of "Stack Error" alone says nothing a cause can be found
    /// from.
    static func errorText(_ error: Error) -> String {
        let error = error as NSError
        return "\(error.localizedDescription) (\(error.domain) \(error.code))"
    }

    /// Domain, code, description, every `userInfo` entry and the chain of
    /// underlying errors, flattened for a trace step.
    static func errorDetails(_ error: Error) -> [String: String] {
        var details: [String: String] = [:]
        var current: NSError? = error as NSError
        var prefix = ""
        while let error = current {
            details[prefix + "domain"] = error.domain
            details[prefix + "code"] = String(error.code)
            details[prefix + "description"] = error.localizedDescription
            for (key, value) in error.userInfo where key != NSUnderlyingErrorKey && key != NSLocalizedDescriptionKey {
                details[prefix + "userInfo." + key] = String(describing: value)
            }
            current = error.userInfo[NSUnderlyingErrorKey] as? NSError
            prefix += "underlying."
        }
        return details
    }

    /// `page:hex` for each page, in write order.
    static func pages(_ pages: [(page: Int, data: Data)]) -> String {
        pages.map { "\($0.page):\(hex($0.data))" }.joined(separator: " ")
    }

    /// `tnf:typeHex:payloadHex` for each record, in order.
    static func records(_ records: [NFCNDEFPayload]) -> String {
        records.map { "\($0.typeNameFormat.rawValue):\(hex($0.type)):\(hex($0.payload))" }
            .joined(separator: " ")
    }

    static func hex(_ data: Data) -> String {
        data.map { String(format: "%02X", $0) }.joined()
    }
}
