//
//  TimemoreScaleReader.swift
//  SpoolKid
//
//  Purpose: Read grams out of the frames a TIMEMORE Dot (TES017) coffee scale
//  (issue #32) notifies on FFF1 of service FFF0, following TIMEMORE's
//  published Black Mirror scale protocol (v1.0.3) and checked against the
//  reporter's capture. Unlike the other families it keeps a little state:
//  the scale has no settled flag, so steadiness is judged across frames.
//

//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

import Foundation

/// Frames are `A5 5A | opcode | cmd | length (2, BE) | payload | CRC (2)`;
/// the weight frame, sent every 100 ms, is opcode 01 (notify), cmd 01:
///
///     A5 5A 01 01 00 09 | weight Int32 | flow Int16 | timer UInt16 | overload | CRC
///
/// All big-endian. The weight is in **tenths of a gram**: the protocol does
/// not say so, but the capture peaks at 7209 and the Dot weighs to 2 kg. The
/// CRC was `00 00` on every captured frame, so it is not checked. A
/// notification can carry two frames (the capture has one 34-byte packet), so
/// every frame in it is read.
///
/// **Settled** is SpoolKid's call: the flow is 0, the weight is above zero,
/// and the last `steadyFrames` weight frames (half a second) read the same
/// grams. Flow 0 alone is not enough — the scale reports no flow while a load
/// comes OFF. A negative or overloaded reading is not read and restarts the
/// run. The scale zeroes itself with its own button, so the weight is handed
/// on with a zero mask, like `CAScaleFrame`.
///
/// Unit frames (cmd 06, a notify or a read reply) say g (00) or oz (01). The
/// protocol does not say what the weight means in ounces, so nothing is read
/// between an oz frame and the next g frame. A scale already in ounces when it
/// connects cannot be told apart.
nonisolated struct TimemoreScaleReader {

    static let steadyFrames = 5
    private static let header: [UInt8] = [0xA5, 0x5A]
    private static let frameOverhead = 8   // header, opcode, cmd, length, CRC
    private static let notify: UInt8 = 0x01
    private static let readReply: UInt8 = 0x02
    private static let weightCommand: UInt8 = 0x01
    private static let unitCommand: UInt8 = 0x06
    private static let weightPayload = 9

    private var steadyRun: [Int] = []
    private var showsOunces = false

    /// The last weight frame in the notification, or nil when it holds none
    /// that can be read as grams.
    mutating func weightFrame(from data: Data) -> AiLinkScaleWeightFrame? {
        let bytes = [UInt8](data)
        var latest: AiLinkScaleWeightFrame?
        var start = 0
        while start + 6 <= bytes.count {
            guard Array(bytes[start..<start + 2]) == Self.header else {
                start += 1
                continue
            }
            let length = Int(bytes[start + 4]) << 8 | Int(bytes[start + 5])
            let end = start + Self.frameOverhead + length
            guard end <= bytes.count else { break }
            let frame = Array(bytes[start..<end])
            if let weight = read(frame) { latest = weight }
            start = end
        }
        return latest
    }

    private mutating func read(_ frame: [UInt8]) -> AiLinkScaleWeightFrame? {
        let opcode = frame[2], command = frame[3], payload = frame[6..<frame.count - 2]
        if command == Self.unitCommand, opcode == Self.notify || opcode == Self.readReply, payload.count == 1 {
            showsOunces = payload.first != 0
            steadyRun = []
            return nil
        }
        guard opcode == Self.notify, command == Self.weightCommand,
              payload.count == Self.weightPayload else { return nil }
        let p = Array(payload)
        let tenths = Int32(bitPattern: UInt32(p[0]) << 24 | UInt32(p[1]) << 16 | UInt32(p[2]) << 8 | UInt32(p[3]))
        let flow = Int16(bitPattern: UInt16(p[4]) << 8 | UInt16(p[5]))
        guard !showsOunces, tenths >= 0, p[8] == 0 else {
            steadyRun = []
            return nil
        }
        let grams = (Int(tenths) + 5) / 10
        guard grams <= Int(UInt16.max) else {
            steadyRun = []
            return nil
        }
        steadyRun.append(grams)
        if steadyRun.count > Self.steadyFrames { steadyRun.removeFirst() }
        let isSteady = steadyRun.count == Self.steadyFrames && steadyRun.allSatisfy { $0 == grams }
        return AiLinkScaleWeightFrame(
            masked: UInt16(grams),
            isSettled: isSteady && flow == 0 && grams > 0,
            sequence: 0
        )
    }
}
