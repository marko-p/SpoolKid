//
//  PrinterInfoCard.swift
//  SpoolKid
//
//  Purpose: The Printer tab's info card: model and firmware, the state badge,
//  a running print's progress, time left and job, and the bed, chamber and
//  active-toolhead tiles. Render-only; `PrinterInfoCardDisplay` decides what
//  each line says. Not a button: settings live in the title menu.
//

//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

import SwiftUI

struct PrinterInfoCard: View {
    let display: PrinterInfoCardDisplay
    /// The side layout's arrangement: tighter spacing and single-line tiles, so a
    /// printing card stays short.
    var compact = false

    var body: some View {
        VStack(alignment: .leading, spacing: compact ? 8 : 12) {
            header
            if let message = display.message {
                Text(verbatim: message)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            // The times sit beside the percent, right-aligned, so the card stays
            // short; where they do not fit beside it they stack under it.
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .lastTextBaseline, spacing: 16) {
                    percentText
                    Spacer(minLength: 0)
                    VStack(alignment: .trailing, spacing: 0) {
                        etaRow
                        timeLine
                    }
                }
                VStack(alignment: .leading, spacing: 4) {
                    percentText
                    etaRow
                    timeLine
                }
            }
            if let percent = display.percent {
                ProgressView(value: Double(percent), total: 100)
            }
            if let jobLine = display.jobLine {
                Text(verbatim: jobLine)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            if !display.tiles.isEmpty {
                HStack(spacing: 8) {
                    ForEach(display.tiles, id: \.kind) { tile in
                        TileView(tile: tile, compact: compact)
                    }
                }
            }
        }
        .padding(compact ? 12 : 14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var percentText: some View {
        if let text = display.percentText {
            Text(verbatim: text)
                .font(.largeTitle.bold().monospacedDigit())
        }
    }

    @ViewBuilder
    private var etaRow: some View {
        if let eta = display.eta {
            HStack(spacing: 4) {
                Text(verbatim: String(localized: "ETA", comment: "Printer info card: label before the time the running print is expected to finish."))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Text(eta, style: .time)
                    .font(.subheadline.bold().monospacedDigit())
            }
        }
    }

    @ViewBuilder
    private var timeLine: some View {
        if let line = display.timeLine {
            Text(verbatim: line)
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: display.model)
                    .font(.headline)
                Text(verbatim: display.detail)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            StatusBadge(label: display.badge.label, tint: display.badge.tint)
        }
    }
}

private struct TileView: View {
    let tile: PrinterInfoCardDisplay.Tile
    var compact = false

    var body: some View {
        let layout = compact ? AnyLayout(HStackLayout(spacing: 6)) : AnyLayout(VStackLayout(spacing: 4))
        layout {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(verbatim: tile.value)
                .font(.headline.monospacedDigit())
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, compact ? 6 : 10)
        .background(Color(.tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private var title: String {
        switch tile.kind {
        case .nozzle: String(localized: "Nozzle", comment: "Printer info card tile: the hotend's temperature, on a Bambu printer reached through BamBuddy.")
        case .bed: String(localized: "Bed", comment: "Printer info card tile: the heated bed's temperature.")
        case .chamber: String(localized: "Chamber", comment: "Printer info card tile: the enclosure's temperature.")
        case .active: String(localized: "Active", comment: "Printer info card tile: the toolhead the printer is using now, such as T2.")
        }
    }
}

private extension PrinterInfoCardDisplay.Badge {
    var tint: Color {
        switch self {
        case .error, .cancelled: .red
        case .finished: .green
        case .printing, .paused, .starting, .connecting: .accentColor
        case .idle, .offline, .signIn: .secondary
        }
    }
}

private enum PrinterInfoCardPreview {
    static let now = Date(timeIntervalSince1970: 1_800_000_000)

    static func printing() -> PrinterInfoCardDisplay {
        PrinterInfoCardDisplay.make(
            connection: .online, activity: .printing(percent: 15),
            live: PrinterLiveStatus(
                activeToolhead: 1,
                job: PrintJob(filename: "small-part-storage-drawer-4x4_PETG_4h14m.gcode", currentLayer: 20, totalLayer: 171, printSeconds: 4800),
                bed: HeaterReading(temperature: 60, target: 60), chamber: 34
            ),
            capabilities: PrinterCapabilities.of(.extendedFirmware, readerMode: .builtIn, hasSpoolman: false),
            profile: .snapmakerU1, address: "192.168.20.70", file: PrintFileInfo(estimatedSeconds: 15225, gcodeStart: nil, gcodeEnd: nil), now: now
        )
    }

    static func idle() -> PrinterInfoCardDisplay {
        PrinterInfoCardDisplay.make(
            connection: .online, activity: .idle,
            live: PrinterLiveStatus(
                bed: HeaterReading(temperature: 25, target: nil), chamber: 24,
                lastOutcome: FinishedPrint(outcome: .complete, filename: "benchy.gcode", minutes: 88)
            ),
            capabilities: PrinterCapabilities.of(.extendedFirmware, readerMode: .builtIn, hasSpoolman: false),
            profile: .snapmakerU1, address: "192.168.20.70", file: nil, now: now
        )
    }
}

#Preview("Printing") {
    PrinterInfoCard(display: PrinterInfoCardPreview.printing())
        .padding()
        .background(Color(.systemGroupedBackground))
}

#Preview("Idle, last print finished") {
    PrinterInfoCard(display: PrinterInfoCardPreview.idle())
        .padding()
        .background(Color(.systemGroupedBackground))
}
