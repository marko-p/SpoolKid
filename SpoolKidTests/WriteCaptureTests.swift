//
//  WriteCaptureTests.swift
//  SpoolKidTests
//
//  A failed write is kept so a tester can send it. What makes it worth
//  sending is the system error in full — its domain, code and underlying
//  errors — which the NFC sheet's one line of text drops.
//

import Testing
import Foundation
import CoreNFC
@testable import SpoolKid

struct WriteCaptureTests {

    private func stackError() -> NSError {
        let underlying = NSError(domain: "nfcd", code: 37, userInfo: [NSLocalizedDescriptionKey: "Tag Error"])
        return NSError(domain: "NFCError", code: 1, userInfo: [
            NSLocalizedDescriptionKey: "Stack Error",
            NSUnderlyingErrorKey: underlying,
            "extra": 5
        ])
    }

    @Test func errorTextNamesTheDomainAndCode() {
        #expect(WriteTrace.errorText(stackError()) == "Stack Error (NFCError 1)")
    }

    @Test func detailsKeepDomainCodeUserInfoAndTheUnderlyingError() {
        let details = WriteTrace.errorDetails(stackError())
        #expect(details["domain"] == "NFCError")
        #expect(details["code"] == "1")
        #expect(details["description"] == "Stack Error")
        #expect(details["userInfo.extra"] == "5")
        #expect(details["underlying.domain"] == "nfcd")
        #expect(details["underlying.code"] == "37")
        #expect(details["underlying.description"] == "Tag Error")
        // The underlying error is spelled out, not dumped again as userInfo.
        #expect(details["userInfo.NSUnderlyingError"] == nil)
    }

    @Test func aChainOfUnderlyingErrorsIsFollowed() {
        let inner = NSError(domain: "inner", code: 2)
        let middle = NSError(domain: "middle", code: 1, userInfo: [NSUnderlyingErrorKey: inner])
        let outer = NSError(domain: "outer", code: 0, userInfo: [NSUnderlyingErrorKey: middle])
        let details = WriteTrace.errorDetails(outer)
        #expect(details["underlying.underlying.domain"] == "inner")
        #expect(details["underlying.underlying.code"] == "2")
    }

    @Test func aCaptureRoundTripsThroughJSON() throws {
        let capture = WriteCapture(
            capturedAt: Date(timeIntervalSince1970: 1_000),
            appVersion: "1.0 (1)",
            systemVersion: "Version 27.2 (Build 24C1)",
            deviceModel: "iPhone19,2",
            write: "filament",
            format: "OpenPrintTag",
            tagType: "miFare",
            uid: "04A1B2C3D4E5F6",
            chip: WriteCapture.Chip(getVersion: "0004040201001103", icReference: nil, blockSize: nil, totalBlocks: nil),
            failure: "Write failed: Stack Error (NFCError 1)",
            trace: [WriteCapture.Event(at: Date(timeIntervalSince1970: 999), step: "write.ndef-error", details: ["code": "1"])]
        )
        let data = try WriteCapture.encoder.encode(capture)
        let decoded = try WriteCapture.decoder.decode(WriteCapture.self, from: data)
        #expect(decoded == capture)
    }

    @Test func theRowNamesTheFormatThenTheFailure() {
        #expect(WriteCapture.describe(format: "OpenPrintTag", failure: "Write failed: Stack Error (NFCError 1)")
                == "OpenPrintTag · Write failed: Stack Error (NFCError 1)")
        #expect(WriteCapture.describe(format: nil, failure: "Tag is not writable.") == "Tag is not writable.")
    }

    @Test func pageWritesAreTracedAsHex() {
        let pages: [(page: Int, data: Data)] = [(page: 5, data: Data([0x01, 0xAB, 0x00, 0xFF])), (page: 4, data: Data([0, 0, 0, 0]))]
        #expect(WriteTrace.pages(pages) == "5:01AB00FF 4:00000000")
    }

    /// The bytes a write attempted, record by record, so a failure can be
    /// replayed against the tag by hand.
    @Test func ndefRecordsAreTracedAsHex() {
        let record = NFCNDEFPayload(format: .media, type: Data("a/b".utf8), identifier: Data(), payload: Data([0xA0, 0x01]))
        #expect(WriteTrace.records([record]) == "2:612F62:A001")
    }
}
