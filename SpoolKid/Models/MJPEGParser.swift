//
//  MJPEGParser.swift
//  SpoolKid
//
//  Purpose: Cuts a camera's MJPEG stream (multipart/x-mixed-replace) into
//  its JPEG pictures as the bytes arrive. A part's Content-Length says where
//  its picture ends (camera-streamer and mjpg-streamer both send one); a
//  part without it ends at the JPEG end marker. Pure, fed chunk by chunk.
//

//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

import Foundation

nonisolated struct MJPEGParser {
    private var buffer = Data()

    /// More than this without a whole picture is not a stream: start over.
    static let bufferLimit = 8 * 1024 * 1024

    private static let startMarker = Data([0xFF, 0xD8])
    private static let endMarker = Data([0xFF, 0xD9])

    /// Adds `chunk` and returns the newest picture it completed, if any.
    /// Older pictures completed by the same chunk are dropped: only the
    /// latest one is worth showing.
    mutating func append(_ chunk: Data) -> Data? {
        buffer.append(chunk)
        var latest: Data?
        while let start = buffer.range(of: Self.startMarker) {
            let header = buffer[buffer.startIndex..<start.lowerBound]
            let end: Int
            if let length = Self.contentLength(in: header) {
                guard buffer.endIndex - start.lowerBound >= length else { break }
                end = start.lowerBound + length
            } else if let marker = buffer.range(of: Self.endMarker, in: start.upperBound..<buffer.endIndex) {
                end = marker.upperBound
            } else {
                break
            }
            latest = buffer.subdata(in: start.lowerBound..<end)
            buffer = buffer.subdata(in: end..<buffer.endIndex)
        }
        if buffer.count > Self.bufferLimit { buffer = Data() }
        return latest
    }

    /// Whether a response belongs to a stream. URLSession splits a multipart
    /// response itself: the stream's own response, then one per picture
    /// with the picture's type (seen in the app, 2026-12-08), and its bytes
    /// then come without part headers.
    static func accepts(status: Int, contentType: String?, isFirst: Bool) -> Bool {
        guard status == 200, let type = contentType?.lowercased() else { return false }
        return type.hasPrefix("multipart/") || (!isFirst && type.hasPrefix("image/"))
    }

    /// The part header's Content-Length, when it has one.
    private static func contentLength(in header: Data) -> Int? {
        guard let text = String(data: header, encoding: .isoLatin1)?.lowercased(),
              let field = text.range(of: "content-length:", options: .backwards) else { return nil }
        let digits = text[field.upperBound...].drop { $0 == " " }.prefix { $0.isNumber }
        return Int(digits).flatMap { $0 > 0 ? $0 : nil }
    }
}
