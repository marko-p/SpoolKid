//
//  PrintTimeEstimateTests.swift
//  SpoolKidTests
//
//  A print's progress and time left, as the U1's own screen shows them:
//  progress through the file's G-code body (header excluded), rounded down;
//  time left as the slicer estimate times the share still to print.
//

import Testing
@testable import SpoolKid

struct PrintTimeEstimateTests {
    /// A `/server/files/metadata` reply from a U1, trimmed to the fields read.
    static let metadataFixture = #"{"result": {"estimated_time": 11096, "gcode_start_byte": 15698, "gcode_end_byte": 8438067, "layer_count": 171}}"#

    /// Read from the owner's U1 mid-print (2026-12-05): its screen showed 2%
    /// and about 3h left while `virtual_sdcard.progress` said 3.1%.
    static let liveFile = PrintFileInfo(estimatedSeconds: 11096, gcodeStart: 15698, gcodeEnd: 8438067)

    @Test func progressThroughTheGcodeBody() {
        let fraction = PrintTimeEstimate.fraction(filePosition: 264413, fileProgress: 0.0312347, file: Self.liveFile)
        #expect(fraction.map { abs($0 - 0.029530) < 0.000001 } == true)
        #expect(fraction.map(PrintTimeEstimate.percent) == 2)
    }

    @Test func progressFallsBackToTheWholeFile() {
        #expect(PrintTimeEstimate.fraction(filePosition: 264413, fileProgress: 0.0312, file: nil) == 0.0312)
        let noRange = PrintFileInfo(estimatedSeconds: 11096, gcodeStart: nil, gcodeEnd: nil)
        #expect(PrintTimeEstimate.fraction(filePosition: 264413, fileProgress: 0.0312, file: noRange) == 0.0312)
        let badRange = PrintFileInfo(estimatedSeconds: nil, gcodeStart: 500, gcodeEnd: 500)
        #expect(PrintTimeEstimate.fraction(filePosition: 264413, fileProgress: 0.0312, file: badRange) == 0.0312)
        #expect(PrintTimeEstimate.fraction(filePosition: nil, fileProgress: nil, file: Self.liveFile) == nil)
    }

    @Test func progressStaysWithinTheBody() {
        #expect(PrintTimeEstimate.fraction(filePosition: 100, fileProgress: 0.0, file: Self.liveFile) == 0)
        #expect(PrintTimeEstimate.fraction(filePosition: 8465353, fileProgress: 1.0, file: Self.liveFile) == 1)
    }

    @Test func percentRoundsDown() {
        #expect(PrintTimeEstimate.percent(0.0295) == 2)
        #expect(PrintTimeEstimate.percent(0.999) == 99)
        #expect(PrintTimeEstimate.percent(1.0) == 100)
        #expect(PrintTimeEstimate.percent(-0.1) == 0)
    }

    @Test func estimateTimesShareLeft() {
        // 11096 × (1 − 0.02953) = 10768 s: "2h 59m", against the U1's "3h0m".
        #expect(PrintTimeEstimate.remainingSeconds(estimated: 11096, printSeconds: 2239, progress: 0.02953) == 10768)
    }

    @Test func estimateMinusPrintedWithoutProgress() {
        #expect(PrintTimeEstimate.remainingSeconds(estimated: 15225, printSeconds: 4800, progress: nil) == 10425)
    }

    @Test func neverNegative() {
        #expect(PrintTimeEstimate.remainingSeconds(estimated: 100, printSeconds: 200, progress: nil) == 0)
        #expect(PrintTimeEstimate.remainingSeconds(estimated: 100, printSeconds: 200, progress: 1.2) == 0)
    }

    @Test func extrapolatesWithoutEstimate() {
        #expect(PrintTimeEstimate.remainingSeconds(estimated: nil, printSeconds: 4800, progress: 0.25) == 14400)
    }

    @Test func nilWithoutEnough() {
        #expect(PrintTimeEstimate.remainingSeconds(estimated: nil, printSeconds: nil, progress: 0.3) == nil)
        #expect(PrintTimeEstimate.remainingSeconds(estimated: nil, printSeconds: 4800, progress: 0.0) == nil)
    }

    @Test func parsesFileInfo() {
        #expect(PrintTimeEstimate.parseFileInfo(metadataJSON: Self.metadataFixture) == Self.liveFile)
        #expect(PrintTimeEstimate.parseFileInfo(metadataJSON: #"{"result":{}}"#) == PrintFileInfo(estimatedSeconds: nil, gcodeStart: nil, gcodeEnd: nil))
        #expect(PrintTimeEstimate.parseFileInfo(metadataJSON: "<html>not json</html>") == nil)
        #expect(PrintTimeEstimate.parseFileInfo(metadataJSON: #"{"result":{"estimated_time":0}}"#)?.estimatedSeconds == nil)
        #expect(PrintTimeEstimate.parseFileInfo(metadataJSON: #"{"result":{"estimated_time":-5}}"#)?.estimatedSeconds == nil)
        #expect(PrintTimeEstimate.parseFileInfo(metadataJSON: #"{"result":{"estimated_time":true}}"#)?.estimatedSeconds == nil)
        #expect(PrintTimeEstimate.parseFileInfo(metadataJSON: #"{"result":{"gcode_start_byte":true,"gcode_end_byte":-1}}"#) == PrintFileInfo(estimatedSeconds: nil, gcodeStart: nil, gcodeEnd: nil))
    }
}
