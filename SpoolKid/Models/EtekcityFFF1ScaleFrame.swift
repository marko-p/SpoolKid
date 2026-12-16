//
//  EtekcityFFF1ScaleFrame.swift
//  SpoolKid
//
//  Purpose: Read grams out of the frames an Etekcity ENS-C551S-SUS nutrition
//  scale (issue #28) notifies on FFF1 of service FFF0. A different protocol
//  from the ESN00 family `EtekcityScaleFrame` reads, though both advertise as
//  "Etekcity Nutrition Scale". Pure and synchronous, like `CAScaleFrame`: the
//  format was checked against one captured session and has to stay checkable
//  against it.
//

//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

import Foundation

/// The 16-byte weight frame, verified on every frame of the #28 capture and
/// against its four display photos (51 g, 597 g, 17 g, 207 g):
///
///     A5 02 | seq | len 0A | 00 | sum | 01 83 A1 | 00 00 | lo hi | unit | 00 | stable
///
/// `lo`/`hi` are the weight in **tenths of a gram**, little-endian and
/// unmasked: the scale zeroes itself with its own Z/T button, so it is handed
/// on as an `AiLinkScaleWeightFrame` with a zero mask, like `CAScaleFrame`.
/// `len` counts the bytes after the six-byte header. `sum` makes the low byte
/// of the sum of all sixteen bytes `FF`. `stable` is 01 once the display
/// settles. The scale calls an empty pan settled too; it is handed on as not
/// settled, like the other families, so a weigh session never takes 0 g for a
/// spool's weight.
///
/// The scale also sends an 11-byte frame (`01 78 A1 …`) as the load starts to
/// change; it carries no weight and is not read. Only bytes 9–10 at 00 and
/// `unit` 02 (grams) were captured, so anything else is not read: a negative
/// or non-gram number must not be taken for grams.
nonisolated enum EtekcityFFF1ScaleFrame {

    static let header: [UInt8] = [0xA5, 0x02]
    static let length = 16
    private static let payloadLength: UInt8 = 0x0A
    private static let weightCommand: [UInt8] = [0x01, 0x83, 0xA1]
    private static let gramsUnit: UInt8 = 0x02
    private static let settled: UInt8 = 0x01

    /// A weight frame, or nil for a truncated read, another command or
    /// protocol, a bad checksum, a possibly negative reading or a non-gram unit.
    static func weightFrame(from data: Data) -> AiLinkScaleWeightFrame? {
        let bytes = [UInt8](data)
        guard bytes.count == length, Array(bytes[0..<2]) == header,
              bytes[3] == payloadLength, bytes[4] == 0,
              Array(bytes[6..<9]) == weightCommand else { return nil }
        guard bytes.reduce(UInt8(0), { $0 &+ $1 }) == 0xFF,
              bytes[9] == 0, bytes[10] == 0, bytes[13] == gramsUnit else { return nil }
        let tenths = UInt32(bytes[12]) << 8 | UInt32(bytes[11])
        let grams = UInt16((tenths + 5) / 10)
        return AiLinkScaleWeightFrame(
            masked: grams,
            isSettled: bytes[15] == settled && grams > 0,
            sequence: 0
        )
    }
}
