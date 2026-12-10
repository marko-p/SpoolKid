//
//  PrintTimeEstimate.swift
//  SpoolKid
//
//  Purpose: A running print's progress and time left, computed the way the U1's
//  own screen shows them: progress through the file's G-code body (header and
//  thumbnails excluded), rounded down; time left as the slicer's estimate times
//  the share still to print. The estimate and the body's byte range come from
//  the file's metadata (`/server/files/metadata`); without them, progress is
//  `virtual_sdcard.progress` and the time left is extrapolated.
//

//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

import Foundation

/// What is read once per printing file from `/server/files/metadata`.
nonisolated struct PrintFileInfo: Equatable, Sendable {
    /// The slicer's estimate for the whole print, in seconds.
    var estimatedSeconds: Int?
    /// Where the G-code body starts and ends in the file, in bytes.
    var gcodeStart: Int?
    var gcodeEnd: Int?
}

nonisolated enum PrintTimeEstimate {
    /// The share of the print done, 0...1: the read position within the G-code
    /// body when the file's byte range is known, else `virtual_sdcard.progress`.
    static func fraction(filePosition: Int?, fileProgress: Double?, file: PrintFileInfo?) -> Double? {
        if let filePosition, let start = file?.gcodeStart, let end = file?.gcodeEnd, end > start {
            return min(1, max(0, Double(filePosition - start) / Double(end - start)))
        }
        return fileProgress
    }

    /// A fraction as a whole percent, rounded down as the U1's screen does.
    static func percent(_ fraction: Double) -> Int {
        min(100, max(0, Int((fraction * 100).rounded(.down))))
    }

    /// Seconds left: the slicer estimate times the share still to print; with
    /// no progress, the estimate minus time printed; with no estimate,
    /// extrapolated from progress; else nil.
    static func remainingSeconds(estimated: Int?, printSeconds: Int?, progress: Double?) -> Int? {
        if let estimated, let progress {
            return max(0, Int((Double(estimated) * (1 - progress)).rounded()))
        }
        if let estimated, let printSeconds {
            return max(0, estimated - printSeconds)
        }
        if let printSeconds, let progress, progress > 0.01 {
            return Int(Double(printSeconds) / progress) - printSeconds
        }
        return nil
    }

    /// The estimate and G-code byte range of a `/server/files/metadata` reply;
    /// nil when the reply is not one.
    static func parseFileInfo(metadataJSON: String) -> PrintFileInfo? {
        guard let data = metadataJSON.data(using: .utf8),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let result = root["result"] as? [String: Any] else { return nil }
        return PrintFileInfo(
            estimatedSeconds: positive(result["estimated_time"]),
            gcodeStart: positive(result["gcode_start_byte"], allowZero: true),
            gcodeEnd: positive(result["gcode_end_byte"])
        )
    }

    /// A JSON number rounded to an Int; nil for booleans, non-numbers and
    /// values below zero (or at zero unless allowed: a zero estimate means
    /// the slicer wrote none).
    private static func positive(_ value: Any?, allowZero: Bool = false) -> Int? {
        guard let number = value as? NSNumber,
              // JSON true/false bridge to NSNumber too; a boolean is not a number here.
              CFGetTypeID(number) != CFBooleanGetTypeID() else { return nil }
        let double = number.doubleValue
        guard double.isFinite, allowZero ? double >= 0 : double > 0 else { return nil }
        return Int(double.rounded())
    }
}
