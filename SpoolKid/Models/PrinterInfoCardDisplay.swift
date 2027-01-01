//
//  PrinterInfoCardDisplay.swift
//  SpoolKid
//
//  Purpose: What the Printer tab's info card shows about one printer: the state
//  badge, the progress and time left of a running print, the last finished
//  print until the next one starts, and the tiles for the readings the printer
//  reports. Pure: the card renders it, nothing here touches the network.
//

//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

import Foundation

nonisolated struct PrinterInfoCardDisplay: Equatable {
    nonisolated enum Badge: Equatable {
        case connecting, offline, signIn, idle, printing, paused, finished, cancelled, error, starting

        var label: String {
            switch self {
            case .connecting: String(localized: "Connecting…", comment: "Printer info card badge: the app is reaching the printer.")
            case .offline: String(localized: "Offline", comment: "Printer info card badge: the printer cannot be reached.")
            case .signIn: String(localized: "Sign In", comment: "Printer info card badge: the printer asks for a sign-in before the app can read it.")
            case .idle: PrinterActivity.idle.label
            case .printing: PrinterActivity.printing(percent: nil).label
            case .paused: PrinterActivity.paused(percent: nil).label
            case .finished: String(localized: "Finished", comment: "Printer info card badge: the last print completed.")
            case .cancelled: String(localized: "Cancelled", comment: "Printer info card badge: the last print was cancelled.")
            case .error: String(localized: "Error", comment: "Printer info card badge: Klipper or the last print reported an error.")
            case .starting: String(localized: "Starting", comment: "Printer info card badge: Klipper is starting up and cannot print yet.")
            }
        }
    }

    nonisolated struct Tile: Equatable {
        nonisolated enum Kind: Hashable {
            case nozzle, bed, chamber, active
        }

        let kind: Kind
        let value: String
    }

    /// "Snapmaker U1", verbatim.
    let model: String
    /// "Extended Firmware · 192.168.20.70"; the address alone until the firmware is known.
    let detail: String
    let badge: Badge
    /// Klipper's or the last print's error text, or the reason the printer is offline.
    let message: String?
    /// Printing or paused: the print's progress as a whole percent.
    let percent: Int?
    /// `percent` formatted for display, such as "15%".
    let percentText: String?
    /// "1h 20m in · 2h 53m left"
    let timeLine: String?
    /// The moment the print is expected to end.
    let eta: Date?
    /// "file · Layer 20 of 171" while printing; "file · 1h 28m" after a print.
    let jobLine: String?
    /// Bed, chamber and active toolhead, only those the printer reports.
    let tiles: [Tile]

    /// The address without its scheme: "http://192.168.20.70" shows as "192.168.20.70", a port stays.
    private static func shortAddress(_ address: String) -> String {
        guard case .success(let parsed) = ServerAddress.parse(address),
              let host = URLComponents(string: parsed.text)?.host else { return address }
        let port = URLComponents(string: parsed.text)?.port
        return port.map { "\(host):\($0)" } ?? host
    }

    static func make(
        connection: PrinterConnection, activity: PrinterActivity, live: PrinterLiveStatus,
        capabilities: PrinterCapabilities?, profile: PrinterProfile, address: String,
        file: PrintFileInfo?, now: Date
    ) -> PrinterInfoCardDisplay {
        let host = shortAddress(address)
        let detail = capabilities.map { "\($0.stack.label) · \(host)" } ?? host

        var badge: Badge
        var message: String?
        // A print shows its progress only while Klipper is ready and the printer is online.
        var printing = false
        switch connection {
        case .notConfigured:
            badge = .offline
            message = nil
        case .connecting:
            badge = .connecting
            message = nil
        case .needsSignIn:
            badge = .signIn
            message = nil
        case .offline(let reason):
            badge = .offline
            message = reason
        case .online:
            badge = .idle
            message = nil
            switch live.klippy {
            case .shutdown(let text), .error(let text):
                badge = .error
                message = text
            case .starting(let text):
                badge = .starting
                message = text
            case .ready:
                switch activity {
                case .printing:
                    badge = .printing
                    printing = true
                case .paused:
                    badge = .paused
                    printing = true
                case .idle:
                    if let outcome = live.lastOutcome {
                        switch outcome.outcome {
                        case .complete: badge = .finished
                        case .cancelled: badge = .cancelled
                        case .error(let text):
                            badge = .error
                            message = text
                        }
                    }
                }
            }
        }

        // Progress through the G-code body, as the U1's screen shows it; the
        // activity's whole-file percent when the job does not say where it is.
        let fraction = PrintTimeEstimate.fraction(
            filePosition: live.job?.filePosition, fileProgress: live.job?.fileProgress, file: file
        )
        var percent: Int?
        switch activity {
        case .printing(let value), .paused(let value):
            if printing { percent = fraction.map(PrintTimeEstimate.percent) ?? value }
        case .idle: break
        }

        // The time left and the job line describe a running or paused print,
        // or the last finished one when nothing is running.
        var timeLine: String?
        var eta: Date?
        var jobLine: String?
        if printing {
            let remaining = PrintTimeEstimate.remainingSeconds(
                estimated: file?.estimatedSeconds, printSeconds: live.job?.printSeconds,
                progress: fraction ?? percent.map { Double($0) / 100 }
            )
            if let remaining, let printed = live.job?.printSeconds {
                eta = now.addingTimeInterval(TimeInterval(remaining))
                timeLine = String(
                    localized: "\(duration(printed)) in · \(duration(remaining)) left",
                    comment: "Printer info card: how long the running print has been going, then how long is left. Each %@ is a duration such as 1h 20m."
                )
            }
            if let job = live.job {
                jobLine = jobText(filename: job.filename, layers: (job.currentLayer, job.totalLayer), tail: nil)
            }
        } else if let outcome = live.lastOutcome {
            jobLine = jobText(filename: outcome.filename, layers: (nil, nil), tail: outcome.minutes.map { duration($0 * 60) })
        }

        var tiles: [Tile] = []
        // The U1's toolhead cards show theirs; another Klipper printer may have one head only.
        if profile == .klipper, let head = live.extruders[live.activeToolhead ?? 0], let temperature = head.temperature {
            tiles.append(Tile(kind: .nozzle, value: temperatureText(HeaterReading(temperature: temperature, target: head.target))))
        }
        if let bed = live.bed {
            tiles.append(Tile(kind: .bed, value: temperatureText(bed)))
        }
        if let chamber = live.chamber {
            tiles.append(Tile(kind: .chamber, value: "\(chamber)°"))
        }
        if printing, let toolhead = live.activeToolhead, profile != .klipper || live.extruders.count > 1 {
            tiles.append(Tile(kind: .active, value: "T\(toolhead + profile.firstToolNumber)"))
        }

        return PrinterInfoCardDisplay(
            model: profile.name, detail: detail, badge: badge, message: message,
            percent: percent, percentText: Self.percentText(percent), timeLine: timeLine, eta: eta, jobLine: jobLine, tiles: tiles
        )
    }

    /// A Bambu printer reached through BamBuddy, on the same card as a U1. BamBuddy
    /// reports the time left itself and no print start, so the time line has no "in" part.
    static func make(
        bambuddy status: BamBuddyStatus?, connection: BamBuddyConnection,
        model: String, address: String, now: Date
    ) -> PrinterInfoCardDisplay {
        let detail = "BamBuddy · \(shortAddress(address))"

        var badge: Badge = .connecting
        var message: String?
        // What the printer reported, when BamBuddy can read it now.
        var reading: BamBuddyStatus?
        switch connection {
        case .connecting:
            break
        case .offline(let reason):
            badge = .offline
            message = reason
        case .keyRefused:
            badge = .offline
            message = BamBuddyError.keyRefused.message
        case .online:
            if let status, status.connected {
                reading = status
                badge = bambuBadge(state: status.state)
            } else if status != nil {
                badge = .offline
                // BamBuddy answers, but the printer behind it does not.
                message = String(localized: "BamBuddy can't reach the printer.",
                                 comment: "Printer info card message: BamBuddy answers, but it cannot reach the Bambu printer behind it.")
            }
        }

        let printing = badge == .printing || badge == .paused
        var percent: Int?
        if printing, let progress = reading?.progress {
            // BamBuddy's progress is already a percent, 0 to 100.
            percent = min(max(Int(progress.rounded()), 0), 100)
        }

        var timeLine: String?
        var eta: Date?
        var jobLine: String?
        if printing, let minutes = reading?.remainingMinutes {
            let remaining = minutes * 60
            eta = now.addingTimeInterval(TimeInterval(remaining))
            timeLine = String(
                localized: "Time left: \(duration(remaining))",
                comment: "Printer info card: how long the running Bambu print has left, from BamBuddy's own estimate. %@ is a duration such as 3h 18m."
            )
        }
        if printing, let reading {
            jobLine = jobText(filename: reading.jobName, layers: (reading.layer, reading.totalLayers), tail: nil)
        }

        var tiles: [Tile] = []
        if let reading {
            if let nozzle = reading.nozzle {
                tiles.append(Tile(kind: .nozzle, value: temperatureText(HeaterReading(
                    temperature: Int(nozzle.rounded()), target: reading.nozzleTarget.map { Int($0.rounded()) }
                ))))
            }
            if let bed = reading.bed {
                tiles.append(Tile(kind: .bed, value: temperatureText(HeaterReading(
                    temperature: Int(bed.rounded()), target: reading.bedTarget.map { Int($0.rounded()) }
                ))))
            }
            if let chamber = reading.chamber {
                tiles.append(Tile(kind: .chamber, value: "\(Int(chamber.rounded()))°"))
            }
        }

        return PrinterInfoCardDisplay(
            model: model, detail: detail, badge: badge, message: message,
            percent: percent, percentText: Self.percentText(percent), timeLine: timeLine, eta: eta, jobLine: jobLine, tiles: tiles
        )
    }

    /// A Prusa printer reached through Prusa Connect Local, on the same card as
    /// a U1. PCL reports the time printed and the time left, in seconds.
    static func make(
        prusa device: PCLDevice?, connection: PrusaConnection,
        model: String, address: String, now: Date
    ) -> PrinterInfoCardDisplay {
        let detail = "Prusa Connect · \(shortAddress(address))"

        var badge: Badge = .connecting
        var message: String?
        var reading: PCLDevice?
        switch connection {
        case .connecting:
            break
        case .offline(let reason):
            badge = .offline
            message = reason
        case .tokenRefused:
            badge = .signIn
            message = PrusaConnectError.tokenRefused.message
        case .printerAway:
            badge = .offline
            message = String(localized: "Prusa Connect can't reach the printer.",
                             comment: "Printer info card message: Prusa Connect Local answers, but the Prusa printer is not connected to it.")
        case .online:
            if let device {
                reading = device
                badge = prusaBadge(state: device.printerState)
            }
        }

        let state = reading?.state ?? [:]
        let printing = badge == .printing || badge == .paused
        var percent: Int?
        if printing, let progress = state["/job/progress"]?.number {
            percent = min(max(Int(progress.rounded()), 0), 100)
        }

        var timeLine: String?
        var eta: Date?
        if printing, let remaining = state["/job/time_remaining"]?.number.map({ Int($0) }), remaining > 0 {
            eta = now.addingTimeInterval(TimeInterval(remaining))
            if let printed = state["/job/time_printing"]?.number.map({ Int($0) }), printed > 0 {
                timeLine = String(
                    localized: "\(duration(printed)) in · \(duration(remaining)) left",
                    comment: "Printer info card: how long the running print has been going, then how long is left. Each %@ is a duration such as 1h 20m."
                )
            } else {
                timeLine = String(
                    localized: "Time left: \(duration(remaining))",
                    comment: "Printer info card: how long the running Bambu print has left, from BamBuddy's own estimate. %@ is a duration such as 3h 18m."
                )
            }
        }
        let jobLine = printing ? jobText(filename: state["/job/path"]?.string.map { ($0 as NSString).lastPathComponent }, layers: (nil, nil), tail: nil) : nil

        var tiles: [Tile] = []
        if let reading {
            let heads = PrusaHeads.make(device: reading)
            if let head = PrusaHeads.activeHead(heads), let temperature = head.nozzleTemp {
                tiles.append(Tile(kind: .nozzle, value: temperatureText(HeaterReading(temperature: temperature, target: head.nozzleTarget))))
            }
            if let bed = state["/temperature/bed"]?.number {
                tiles.append(Tile(kind: .bed, value: temperatureText(HeaterReading(
                    temperature: Int(bed.rounded()), target: state["/temperature/bed_target"]?.number.map { Int($0.rounded()) }
                ))))
            }
            if let chamber = state["/temperature/chamber"]?.number {
                tiles.append(Tile(kind: .chamber, value: "\(Int(chamber.rounded()))°"))
            }
            if printing, heads.count > 1, let head = PrusaHeads.activeHead(heads) {
                tiles.append(Tile(kind: .active, value: head.name))
            }
        }

        return PrinterInfoCardDisplay(
            model: model, detail: detail, badge: badge, message: message,
            percent: percent, percentText: Self.percentText(percent), timeLine: timeLine, eta: eta, jobLine: jobLine, tiles: tiles
        )
    }

    /// PCL's printer states (its device-states vocabulary): BUSY is work that is not a print, so idle here.
    static func prusaBadge(state: String?) -> Badge {
        switch state {
        case "PRINTING": .printing
        case "PAUSED": .paused
        case "FINISHED": .finished
        case "STOPPED": .cancelled
        case "ERROR", "ATTENTION": .error
        default: .idle
        }
    }

    /// BamBuddy's printer states: PREPARE, RUNNING and SLICING are printing; anything it does not name is idle.
    private static func bambuBadge(state: String?) -> Badge {
        switch state {
        case "PREPARE", "RUNNING", "SLICING": .printing
        case "PAUSE": .paused
        case "FINISH": .finished
        case "FAILED": .error
        default: .idle
        }
    }

    /// "15%", or nil when there is no progress to show.
    private static func percentText(_ percent: Int?) -> String? {
        percent.map { (Double($0) / 100).formatted(.percent) }
    }

    /// "210°", or "180° → 220°" while the heater is on its way to its target.
    private static func temperatureText(_ reading: HeaterReading) -> String {
        let heating = reading.target.map { $0 > reading.temperature + 1 } ?? false
        return heating ? "\(reading.temperature)° → \(reading.target ?? reading.temperature)°" : "\(reading.temperature)°"
    }

    /// Narrow units, whole minutes truncated: "1h 20m", "2h 53m" (the approved mockup's text).
    private static func duration(_ seconds: Int) -> String {
        Duration.seconds((seconds / 60) * 60).formatted(.units(allowed: [.hours, .minutes], width: .narrow))
    }

    /// "file · Layer 20 of 171" or "file · 1h 28m", leaving out what is not known.
    private static func jobText(filename: String?, layers: (Int?, Int?), tail: String?) -> String? {
        var parts: [String] = []
        if let filename, !filename.isEmpty {
            let name = filename.lowercased().hasSuffix(".gcode") ? String(filename.dropLast(".gcode".count)) : filename
            if !name.isEmpty { parts.append(name) }
        }
        if let current = layers.0, let total = layers.1 {
            parts.append(String(localized: "Layer \(current) of \(total)", comment: "Printer tab print summary: the layer being printed. First %lld is the current layer, second is the total, such as 10 of 26."))
        }
        if let tail { parts.append(tail) }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}
