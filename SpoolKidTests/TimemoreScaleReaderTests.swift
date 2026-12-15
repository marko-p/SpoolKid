//
//  TimemoreScaleReaderTests.swift
//  SpoolKidTests
//
//  The weight frames here are real ones, from the "TIMEMORE_Dot" capture
//  attached to issue #32 (2026-12-11), read against TIMEMORE's published
//  Black Mirror scale protocol (v1.0.3). The capture has no marked weights:
//  tenths of a gram is inferred from its 7209 peak, past the Dot's 2 kg.
//

//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

import Foundation
import Testing

@testable import SpoolKid

private func frame(_ hex: String) -> Data {
    let digits = hex.filter { !$0.isWhitespace }
    return Data(stride(from: 0, to: digits.count, by: 2).map { offset in
        let start = digits.index(digits.startIndex, offsetBy: offset)
        let end = digits.index(start, offsetBy: 2)
        return UInt8(digits[start..<end], radix: 16)!
    })
}

/// 60.1 g at rest, flow 0 — the load the capture keeps coming back to.
private let resting = "A55A 0101 0009 00000259 0000 0000 00 0000"

@Suite struct TimemoreScaleReaderTests {

    @Test func aRestingLoadSettlesAfterHalfASecondOfFrames() throws {
        var reader = TimemoreScaleReader()
        for _ in 1..<TimemoreScaleReader.steadyFrames {
            let read = reader.weightFrame(from: frame(resting))
            let weight = try #require(read)
            #expect(weight.masked == 60)
            #expect(!weight.isSettled)
        }
        let read = reader.weightFrame(from: frame(resting))
        let weight = try #require(read)
        #expect(weight.masked == 60)
        #expect(weight.isSettled)
    }

    /// 0x1C29 = 720.9 g with the flow pinned at 999: a pan being pressed.
    @Test func aMovingLoadIsNotSettled() throws {
        var reader = TimemoreScaleReader()
        for _ in 0..<10 {
            let read = reader.weightFrame(from: frame("A55A 0101 0009 00001C29 03E7 0000 00 0000"))
            let weight = try #require(read)
            #expect(weight.masked == 721)
            #expect(!weight.isSettled)
        }
    }

    /// The scale reports no flow while a load comes OFF (537, 41, 8 tenths in
    /// the capture, all with flow 0). A spool on its way off must not settle.
    @Test func aFallingLoadWithNoFlowIsNotSettled() {
        var reader = TimemoreScaleReader()
        for _ in 0..<4 { _ = reader.weightFrame(from: frame(resting)) }
        for hex in ["A55A 0101 0009 00000219 0000 0000 00 0000",
                    "A55A 0101 0009 00000029 0000 0000 00 0000",
                    "A55A 0101 0009 00000008 0000 0000 00 0000"] {
            let read = reader.weightFrame(from: frame(hex))
            #expect(read?.isSettled == false)
        }
    }

    /// A small flow means the scale still sees the load change.
    @Test func aFlowAboveZeroIsNotSettled() {
        var reader = TimemoreScaleReader()
        for _ in 0..<10 {
            let read = reader.weightFrame(from: frame("A55A 0101 0009 0000025A 0001 0000 00 0000"))
            #expect(read?.isSettled == false)
        }
    }

    /// An empty pan is handed on unsettled, like the other families, so a
    /// weigh session never takes 0 g for a spool's weight.
    @Test func anEmptyPanReadsZeroButNotSettled() throws {
        var reader = TimemoreScaleReader()
        for _ in 0..<10 { _ = reader.weightFrame(from: frame("A55A 0101 0009 00000000 0000 0000 00 0000")) }
        let read = reader.weightFrame(from: frame("A55A 0101 0009 00000000 0000 0000 00 0000"))
        let weight = try #require(read)
        #expect(weight.masked == 0)
        #expect(!weight.isSettled)
    }

    /// The capture's one 34-byte notification: two frames in one packet.
    @Test func everyFrameInACoalescedPacketCounts() throws {
        var reader = TimemoreScaleReader()
        _ = reader.weightFrame(from: frame(resting + resting))
        _ = reader.weightFrame(from: frame(resting + resting))
        let read = reader.weightFrame(from: frame(resting))
        let weight = try #require(read)
        #expect(weight.masked == 60)
        #expect(weight.isSettled)
    }

    @Test func tenthsRoundToTheNearestGram() {
        var reader = TimemoreScaleReader()
        let up = reader.weightFrame(from: frame("A55A 0101 0009 0000410F 0000 0000 00 0000"))
        #expect(up?.masked == 1666)   // 1665.5
        let down = reader.weightFrame(from: frame("A55A 0101 0009 0000410E 0000 0000 00 0000"))
        #expect(down?.masked == 1665)   // 1665.4
    }

    @Test(arguments: [
        "A55A 0101 0009 FFFFFFF9 0000 0000 00 0000",   // -0.7 g: a sign is not grams
        "A55A 0101 0009 00004E21 0000 0000 01 0000",   // overload
        "A55A 0101 0009 00000259 0000 0000 00",         // truncated
        "A55A 0105 0002 04 64 0000",                    // battery
        "A55A 0102 0001 01 0000",                       // timer started
        "A502370A00F00183A10000FE01020001",             // the #28 Etekcity scale, also on FFF1
    ])
    func framesThatAreNotWeightsAreNotRead(hex: String) {
        var reader = TimemoreScaleReader()
        let read = reader.weightFrame(from: frame(hex))
        #expect(read == nil)
    }

    /// A reading the scale cannot vouch for breaks the steady run.
    @Test func anUnreadFrameRestartsTheSteadyRun() {
        var reader = TimemoreScaleReader()
        for _ in 0..<4 { _ = reader.weightFrame(from: frame(resting)) }
        _ = reader.weightFrame(from: frame("A55A 0101 0009 00004E21 0000 0000 01 0000"))
        let read = reader.weightFrame(from: frame(resting))
        #expect(read?.isSettled == false)
    }

    /// The protocol does not say what the number means in ounces, so nothing
    /// is read from the moment the scale says it switched until it switches back.
    @Test func weightsAreNotReadWhileTheScaleShowsOunces() {
        var reader = TimemoreScaleReader()
        let switched = reader.weightFrame(from: frame("A55A 0106 0001 01 0000"))
        let inOunces = reader.weightFrame(from: frame(resting))
        let afterReadReply = reader.weightFrame(from: frame("A55A 0206 0001 01 0000" + resting))   // read reply, same meaning
        let backInGrams = reader.weightFrame(from: frame("A55A 0106 0001 00 0000" + resting))
        #expect(switched == nil)
        #expect(inOunces == nil)
        #expect(afterReadReply == nil)
        #expect(backInGrams?.masked == 60)
    }

    /// The other protocols' decoders must not claim these frames.
    @Test func otherDecodersIgnoreTheFrame() {
        let data = frame(resting)
        #expect(AiLinkScaleFrame.weightFrame(from: data) == nil)
        #expect(CAScaleFrame.weightFrame(from: data) == nil)
        #expect(EtekcityScaleFrame.weightFrame(from: data) == nil)
        #expect(EtekcityFFF1ScaleFrame.weightFrame(from: data) == nil)
    }
}

@MainActor
struct TimemoreScaleServiceTests {

    /// Setting up failed in #32 because no decoder read these frames: a
    /// settled reading, with no zero to learn, is what completes it.
    @Test func restingFramesReadAsASettledWeightWithNoZeroToLearn() {
        let service = BLEScaleService()
        for _ in 0..<TimemoreScaleReader.steadyFrames { service.noteWeight(in: frame(resting)) }
        #expect(service.reading?.grams == 60)
        #expect(service.reading?.isSettled == true)
        #expect(service.knowsZero)
        #expect(service.canDecode)
    }
}
