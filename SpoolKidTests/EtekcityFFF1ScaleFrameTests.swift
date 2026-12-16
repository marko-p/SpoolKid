//
//  EtekcityFFF1ScaleFrameTests.swift
//  SpoolKidTests
//
//  Every frame here is a real one, from the "Etekcity Nutrition Scale"
//  (ENS-C551S-SUS) capture attached to issue #28 (2026-12-03). The settled
//  grams are the numbers on the scale's display in the tester's photos.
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

@Suite struct EtekcityFFF1ScaleFrameTests {

    @Test(arguments: [
        ("A502370A00F00183A10000FE01020001", 51),    // mark-01: display read 51 g
        ("A502520A006B0183A100005217020001", 597),    // mark-02: 597 g
        ("A502800A00FC0183A10000AA00020001", 17),    // mark-03: 17 g
        ("A502950A00730183A100001608020001", 207),    // mark-04: 207 g
    ])
    func settledFramesReadAsTheDisplayedGrams(hex: String, grams: Int) throws {
        let weight = try #require(EtekcityFFF1ScaleFrame.weightFrame(from: frame(hex)))
        #expect(Int(weight.masked) == grams)
        #expect(weight.isSettled)
    }

    /// The scale calls an empty pan settled; like the other families it is
    /// read as not settled, so a weigh session never takes 0 g for a spool.
    @Test func anEmptyPanReadsZeroButNotSettled() throws {
        let weight = try #require(EtekcityFFF1ScaleFrame.weightFrame(from: frame("A502350A00F10183A100000000020001")))
        #expect(weight.masked == 0)
        #expect(!weight.isSettled)
    }

    /// The weight is in tenths of a gram, little-endian: 0x18BA = 633.0 g.
    @Test func aMovingPanIsNotSettled() throws {
        let weight = try #require(EtekcityFFF1ScaleFrame.weightFrame(from: frame("A502480A000D0183A10000BA18020000")))
        #expect(weight.masked == 633)
        #expect(!weight.isSettled)
    }

    @Test func tenthsRoundToTheNearestGram() {
        #expect(EtekcityFFF1ScaleFrame.weightFrame(from: frame(make(tenths: 16_655)))?.masked == 1666)
        #expect(EtekcityFFF1ScaleFrame.weightFrame(from: frame(make(tenths: 16_654)))?.masked == 1665)
    }

    @Test(arguments: [
        "A502370A00F10183A10000FE01020001",   // bad checksum
        "A502360500020178A10001",             // the short frame sent as the load changes
        "FEEFC0A2D00500410A000121",           // the #25 Etekcity protocol
        "A502370B00EF0183A10000FE01020001",   // length byte disagrees with the frame
        "A502370A00F00183A10000FE0102",       // truncated
    ])
    func framesThatAreNotWeightsAreNotRead(hex: String) {
        #expect(EtekcityFFF1ScaleFrame.weightFrame(from: frame(hex)) == nil)
    }

    /// Only grams with bytes 9–10 zero were captured. A possible sign or
    /// another display unit must not be read as grams.
    @Test func aSignOrAnotherUnitIsNotRead() {
        #expect(EtekcityFFF1ScaleFrame.weightFrame(from: frame(make(tenths: 100, sign: 1))) == nil)
        #expect(EtekcityFFF1ScaleFrame.weightFrame(from: frame(make(tenths: 100, unit: 0))) == nil)
        #expect(EtekcityFFF1ScaleFrame.weightFrame(from: frame(make(tenths: 100))) != nil)
    }

    /// The other protocols' decoders must not claim these frames.
    @Test func otherDecodersIgnoreTheFrame() {
        let data = frame("A502370A00F00183A10000FE01020001")
        #expect(AiLinkScaleFrame.weightFrame(from: data) == nil)
        #expect(CAScaleFrame.weightFrame(from: data) == nil)
        #expect(EtekcityScaleFrame.weightFrame(from: data) == nil)
    }

    private func make(tenths: Int, sign: UInt8 = 0, unit: UInt8 = 2, stable: UInt8 = 1) -> String {
        var bytes: [UInt8] = [0xA5, 0x02, 0x10, 0x0A, 0x00, 0x00, 0x01, 0x83, 0xA1,
                              sign, 0x00, UInt8(tenths & 0xFF), UInt8(tenths >> 8), unit, 0x00, stable]
        bytes[5] = 0xFF &- bytes.reduce(UInt8(0)) { $0 &+ $1 }
        return bytes.map { String(format: "%02X", $0) }.joined()
    }
}

@MainActor
struct EtekcityFFF1ScaleServiceTests {

    /// Setting up failed in #28 because no decoder read these frames: a
    /// reading at once, with no zero to learn, is what completes it.
    @Test func aWeightFrameReadsAtOnceWithNoZeroToLearn() {
        let service = BLEScaleService()
        service.noteWeight(in: frame("A502520A006B0183A100005217020001"))
        #expect(service.reading?.grams == 597)
        #expect(service.reading?.isSettled == true)
        #expect(service.knowsZero)
        #expect(service.canDecode)
    }
}
