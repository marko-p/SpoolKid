//
//  EtekcityScaleFrame.swift
//  SpoolKid
//
//  Purpose: Read grams out of the frames an Etekcity nutrition scale (ESN00
//  family, "Etekcity Nutrition Scale", issue #25) notifies on 2C12 of service
//  1910. Pure and synchronous, like `CAScaleFrame`: the format was checked
//  against one captured session and has to stay checkable against it.
//

//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

import Foundation

/// The 12-byte weight frame, verified on every weight frame of the #25 capture
/// and against its three display photos (1665 g, 0 g, 1664 g):
///
///     FE EF C0 A2 | D0 | 05 | sign | hi | lo | unit | stable | sum
///
/// `hi`/`lo` are the weight in **tenths of a gram**, big-endian and unmasked:
/// the scale zeroes itself with its own Tare button, so it is handed on as an
/// `AiLinkScaleWeightFrame` with a zero mask, like `CAScaleFrame`. `sum` is the
/// low byte of the sum of the bytes from the command (`D0`) up to itself.
/// `stable` is 01 once the display settles. The scale calls an empty pan
/// settled too; it is handed on as not settled, like the other families, so a
/// weigh session never takes 0 g for a spool's weight.
///
/// The scale also sends shorter frames with other commands (`D1`–`D3`, `E4`)
/// whose meaning is not needed for a weight; they are not read. Only `sign` 00
/// and `unit` 00 (grams) were captured, so anything else is not read: a negative
/// or non-gram number must not be taken for grams.
nonisolated enum EtekcityScaleFrame {

    static let header: [UInt8] = [0xFE, 0xEF, 0xC0, 0xA2]
    static let length = 12
    private static let weightCommand: UInt8 = 0xD0
    private static let payloadLength: UInt8 = 0x05
    private static let gramsUnit: UInt8 = 0x00
    private static let settled: UInt8 = 0x01

    /// A weight frame, or nil for a truncated read, another command or
    /// protocol, a bad checksum, a negative reading or a non-gram unit.
    static func weightFrame(from data: Data) -> AiLinkScaleWeightFrame? {
        let bytes = [UInt8](data)
        guard bytes.count == length, Array(bytes[0..<4]) == header,
              bytes[4] == weightCommand, bytes[5] == payloadLength else { return nil }
        let sum = bytes[4..<11].reduce(UInt8(0)) { $0 &+ $1 }
        guard sum == bytes[11], bytes[6] == 0, bytes[9] == gramsUnit else { return nil }
        let tenths = UInt32(bytes[7]) << 8 | UInt32(bytes[8])
        let grams = UInt16((tenths + 5) / 10)
        return AiLinkScaleWeightFrame(
            masked: grams,
            isSettled: bytes[10] == settled && grams > 0,
            sequence: 0
        )
    }
}
