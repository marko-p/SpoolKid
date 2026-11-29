//
//  EtekcityScaleFrameTests.swift
//  SpoolKidTests
//
//  Every frame here is a real one, from the "Etekcity Nutrition Scale" capture
//  attached to issue #25 (2026-11-21). The settled grams are the numbers on the
//  scale's display in the tester's photos.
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
    Data(stride(from: 0, to: hex.count, by: 2).map { offset in
        let start = hex.index(hex.startIndex, offsetBy: offset)
        let end = hex.index(start, offsetBy: 2)
        return UInt8(hex[start..<end], radix: 16)!
    })
}

@Suite struct EtekcityScaleFrameTests {

    @Test(arguments: [
        ("FEEFC0A2D00500410A000121", 1665),   // mark-01: display read 1665 g
        ("FEEFC0A2D005004100000117", 1664),   // mark-04: 1664 g
    ])
    func settledFramesReadAsTheDisplayedGrams(hex: String, grams: Int) throws {
        let weight = try #require(EtekcityScaleFrame.weightFrame(from: frame(hex)))
        #expect(Int(weight.masked) == grams)
        #expect(weight.isSettled)
    }

    /// The scale calls an empty pan settled; like the other families it is
    /// read as not settled, so a weigh session never takes 0 g for a spool.
    @Test func anEmptyPanReadsZeroButNotSettled() throws {
        let weight = try #require(EtekcityScaleFrame.weightFrame(from: frame("FEEFC0A2D0050000000001D6")))
        #expect(weight.masked == 0)
        #expect(!weight.isSettled)
    }

    /// The weight is in tenths of a gram, big-endian: 0x40F6 = 1663.0 g.
    @Test func aMovingPanIsNotSettled() throws {
        let weight = try #require(EtekcityScaleFrame.weightFrame(from: frame("FEEFC0A2D0050040F600000B")))
        #expect(weight.masked == 1663)
        #expect(!weight.isSettled)
    }

    @Test func tenthsRoundToTheNearestGram() {
        // 0x0BEA = 3050 tenths → 305 g (a real frame); 1665.5 → 1666, 1665.4 → 1665
        #expect(EtekcityScaleFrame.weightFrame(from: frame("FEEFC0A2D005000BEA0000CA"))?.masked == 305)
        #expect(EtekcityScaleFrame.weightFrame(from: frame(make(tenths: 16_655)))?.masked == 1666)
        #expect(EtekcityScaleFrame.weightFrame(from: frame(make(tenths: 16_654)))?.masked == 1665)
    }

    @Test(arguments: [
        "FEEFC0A2D00500410A000120",   // bad checksum
        "FEEFC0A2D2012D00",           // another command
        "FEEFC0A2E40100E5",           // another command
        "BBA605FD0200CCD0",           // not this protocol
        "FEEFC0A2D00500410A00",       // truncated
    ])
    func framesThatAreNotWeightsAreNotRead(hex: String) {
        #expect(EtekcityScaleFrame.weightFrame(from: frame(hex)) == nil)
    }

    /// Only grams were captured. A negative reading or another display unit
    /// must not be read as grams.
    @Test func aSignOrAnotherUnitIsNotRead() {
        #expect(EtekcityScaleFrame.weightFrame(from: frame(make(tenths: 100, sign: 1))) == nil)
        #expect(EtekcityScaleFrame.weightFrame(from: frame(make(tenths: 100, unit: 2))) == nil)
    }

    /// The other protocols' decoders must not claim these frames.
    @Test func otherDecodersIgnoreTheFrame() {
        let data = frame("FEEFC0A2D00500410A000121")
        #expect(AiLinkScaleFrame.weightFrame(from: data) == nil)
        #expect(CAScaleFrame.weightFrame(from: data) == nil)
    }

    private func make(tenths: Int, sign: UInt8 = 0, unit: UInt8 = 0, stable: UInt8 = 1) -> String {
        let body: [UInt8] = [0xD0, 0x05, sign, UInt8(tenths >> 8), UInt8(tenths & 0xFF), unit, stable]
        let sum = UInt8(body.reduce(0) { ($0 + Int($1)) } & 0xFF)
        return ([0xFE, 0xEF, 0xC0, 0xA2] + body + [sum]).map { String(format: "%02X", $0) }.joined()
    }
}
