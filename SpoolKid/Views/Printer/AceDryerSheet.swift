//
//  AceDryerSheet.swift
//  SpoolKid
//
//  Purpose: The ACE 2 Pro dryer sheet: live readings, then the one thing to do
//  for the dryer's state (Start Drying, Stop Drying, Clear Fault), and the
//  dryer's mode. A change counts only once the unit reports it, so the button
//  waits ("Starting…") until it does. A dryer change is never blocked by a
//  print, but a busy printer holds it in its queue; the sheet says so.
//

//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

import SwiftUI

/// Reads the unit live from the printer and sends the dryer commands.
struct AceDryerSheet: View {
    /// `AceUnit.id`; the unit itself is read on every render so the sheet follows the printer.
    let unitID: String
    @EnvironmentObject private var printer: PrinterService

    var body: some View {
        let units = printer.ace.units
        let unit = units.first { $0.id == unitID }
        AceDryerContent(
            unit: unit,
            title: unit.map { AceText.title($0, unitCount: units.count) } ?? "ACE 2 Pro",
            isOnline: printer.connection == .online,
            isBusy: printer.dryerBusy.contains(unitID),
            isQueued: printer.dryerQueued.contains(unitID),
            start: { unit, temp, minutes in await printer.startDrying(unit, tempC: temp, minutes: minutes) },
            stop: { await printer.stopDrying($0) },
            clearFault: { await printer.clearDryerFault($0) },
            setMode: { unit, mode in await printer.setDryerMode(unit, mode) }
        )
    }
}

/// The sheet without a printer, so previews need no connection.
struct AceDryerContent: View {
    let unit: AceUnit?
    let title: String
    let isOnline: Bool
    let isBusy: Bool
    /// The printer holds the dryer command in its queue (it is busy) and runs it when free.
    let isQueued: Bool
    let start: (AceUnit, Int, Int) async -> PrinterActionOutcome
    let stop: (AceUnit) async -> PrinterActionOutcome
    let clearFault: (AceUnit) async -> PrinterActionOutcome
    let setMode: (AceUnit, AceDryerMode) async -> PrinterActionOutcome

    @Environment(\.dismiss) private var dismiss
    @State private var tempC: Int
    @State private var minutes: Int
    @State private var working: Work?
    @State private var unconfirmed: String?
    @State private var failure: String?
    @State private var confirmsHumidity = false

    private enum Work { case starting, stopping, clearing, mode }

    private static let tempStep = 5
    private static let minuteSteps = [0, 15, 30, 45]

    init(
        unit: AceUnit?, title: String, isOnline: Bool, isBusy: Bool, isQueued: Bool = false,
        start: @escaping (AceUnit, Int, Int) async -> PrinterActionOutcome,
        stop: @escaping (AceUnit) async -> PrinterActionOutcome,
        clearFault: @escaping (AceUnit) async -> PrinterActionOutcome,
        setMode: @escaping (AceUnit, AceDryerMode) async -> PrinterActionOutcome
    ) {
        self.unit = unit
        self.title = title
        self.isOnline = isOnline
        self.isBusy = isBusy
        self.isQueued = isQueued
        self.start = start
        self.stop = stop
        self.clearFault = clearFault
        self.setMode = setMode
        // The last profile the dryer ran, on the pickers' grid; 45 °C and 6 h without one.
        let range = PrinterCommands.dryTempRange
        let temp = unit?.dryer.lastTempC ?? 45
        let snapped = (Double(temp) / Double(Self.tempStep)).rounded() * Double(Self.tempStep)
        _tempC = State(initialValue: min(max(Int(snapped), range.lowerBound), range.upperBound))
        let last = unit?.dryer.lastMinutes ?? 360
        _minutes = State(initialValue: Self.clamp(minutes: last))
    }

    /// What the wheels can show: a multiple of 15 minutes, at least 15, at most 24 h,
    /// so the screen and the command always agree.
    private static func clamp(minutes: Int) -> Int {
        let snapped = Int((Double(minutes) / 15).rounded()) * 15
        return min(max(snapped, 15), PrinterCommands.dryMinutesRange.upperBound)
    }

    // MARK: - State

    private var isReachable: Bool { isOnline && (unit?.isLinked ?? false) }
    private var isLocked: Bool { !isReachable || isBusy || working != nil }

    var body: some View {
        NavigationStack {
            Form {
                statusSection
                if let unit, unit.isLinked {
                    actionSection(unit)
                    if unit.dryer.mode != nil { modeSection(unit) }
                }
            }
            .disabled(!isReachable)
            // The unit has shown a change, so "not reported yet" no longer holds.
            .onChange(of: unit?.dryer.state) { unconfirmed = nil }
            .onChange(of: unit?.dryer.mode) { unconfirmed = nil }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } }
            }
            .alert(Text("Dryer", comment: "Dryer sheet alert title: a dryer change failed."), isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(failure ?? "")
            }
            .confirmationDialog(
                Text("Turn on Humidity mode?", comment: "Dryer sheet: title of the confirmation before switching the ACE to Humidity mode."),
                isPresented: $confirmsHumidity, titleVisibility: .visible
            ) {
                Button(String(localized: "Turn On", comment: "Dryer sheet: confirms switching the ACE to Humidity mode.")) {
                    if let unit { run(.mode, unit) { await setMode(unit, .humidity) } }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("The ACE will heat by itself whenever it gets humid, even with the printer off. Turn on Humidity mode?", comment: "Dryer sheet: explains what Humidity mode does before it is switched on.")
            }
        }
        .presentationDetents([.medium, .large])
    }

    // MARK: - Status

    private var statusSection: some View {
        Section {
            if let unit, unit.isLinked {
                if let readings = AceText.readings(unit) {
                    LabeledContent(
                        String(localized: "Chamber", comment: "Dryer sheet: label of the ACE chamber's temperature and humidity."),
                        value: readings
                    )
                }
                LabeledContent(
                    String(localized: "Dryer", comment: "Dryer sheet: label of the dryer's state, such as Idle or Drying at 45 °C."),
                    value: AceText.dryerLine(unit.dryer)
                )
            } else {
                Label(String(localized: "Not connected", comment: "Dryer sheet: the ACE unit cannot be reached or is not linked."), systemImage: "bolt.slash")
                    .foregroundStyle(.secondary)
            }
        } footer: {
            if !isOnline {
                Text("The printer is offline.", comment: "Dryer sheet footer: the printer cannot be reached, so the dryer cannot be changed.")
            } else if isQueued {
                Text("The printer is busy, for example leveling the bed. It runs this as soon as it's free.", comment: "Dryer sheet footer: a dryer command is waiting in the printer's queue because the printer is busy (such as leveling the bed at a print's start); it runs when the printer is free.")
            }
        }
    }

    // MARK: - Action

    @ViewBuilder
    private func actionSection(_ unit: AceUnit) -> some View {
        switch unit.dryer.state {
        case .idle:
            Section {
                Picker(selection: $tempC) {
                    ForEach(Array(stride(from: PrinterCommands.dryTempRange.lowerBound, through: PrinterCommands.dryTempRange.upperBound, by: Self.tempStep)), id: \.self) { value in
                        Text(AceText.celsius(Double(value), locale: .current)).tag(value)
                    }
                } label: {
                    Text("Temperature", comment: "Dryer sheet: picker for the drying temperature.")
                }
                .frame(minHeight: 44)
                durationWheels
                presetRow
            }
            Section {
                primaryButton(
                    title: String(localized: "Start Drying", comment: "Dryer sheet: the one button that starts the dryer."),
                    busyTitle: String(localized: "Starting…", comment: "Dryer sheet: shown on the button while the dryer is starting."),
                    isBusy: working == .starting
                ) { run(.starting, unit) { await start(unit, tempC, minutes) } }
            }
        case .starting, .heating, .drying, .other:
            // An unknown state still gets Stop: stopping is always safe.
            Section {
                primaryButton(
                    title: String(localized: "Stop Drying", comment: "Dryer sheet: the one button that stops the dryer."),
                    busyTitle: String(localized: "Stopping…", comment: "Dryer sheet: shown on the button while the dryer is stopping."),
                    isBusy: working == .stopping, role: .destructive
                ) { run(.stopping, unit) { await stop(unit) } }
            }
        case .cooldown:
            Section {
                Label(AceText.dryerLine(unit.dryer), systemImage: "snowflake")
                    .foregroundStyle(.secondary)
            }
        case .fault:
            Section {
                primaryButton(
                    title: String(localized: "Clear Fault", comment: "Dryer sheet: the one button that clears a dryer fault."),
                    busyTitle: String(localized: "Clearing…", comment: "Dryer sheet: shown on the button while a dryer fault is being cleared."),
                    isBusy: working == .clearing
                ) { run(.clearing, unit) { await clearFault(unit) } }
            }
        }
    }

    private func primaryButton(title: String, busyTitle: String, isBusy: Bool, role: ButtonRole? = nil, action: @escaping () -> Void) -> some View {
        Button(role: role, action: action) {
            HStack(spacing: 8) {
                if isBusy { ProgressView() }
                Text(isBusy ? busyTitle : title).fontWeight(.semibold)
            }
            .frame(maxWidth: .infinity, minHeight: 36)
        }
        .buttonStyle(.borderedProminent)
        .controlSize(.large)
        .disabled(isLocked)
        .listRowInsets(EdgeInsets())
        .listRowBackground(Color.clear)
    }

    // MARK: - Duration

    private var durationWheels: some View {
        let hours = Binding(
            get: { minutes / 60 },
            set: { minutes = Self.clamp(minutes: $0 * 60 + minutes % 60) }
        )
        let quarter = Binding(
            get: { (minutes % 60) / 15 * 15 },
            set: { minutes = Self.clamp(minutes: minutes / 60 * 60 + $0) }
        )
        return VStack(alignment: .leading, spacing: 0) {
            Text("Duration", comment: "Dryer sheet: label of the drying time picker.")
            HStack(spacing: 0) {
                Picker(selection: hours) {
                    ForEach(0...24, id: \.self) { value in
                        Text(Measurement(value: Double(value), unit: UnitDuration.hours).formatted(.measurement(width: .abbreviated, usage: .asProvided))).tag(value)
                    }
                } label: { Text("Hours", comment: "Dryer sheet: accessibility label of the drying hours wheel.") }
                Picker(selection: quarter) {
                    ForEach(Self.minuteSteps, id: \.self) { value in
                        Text(Measurement(value: Double(value), unit: UnitDuration.minutes).formatted(.measurement(width: .abbreviated, usage: .asProvided))).tag(value)
                    }
                } label: { Text("Minutes", comment: "Dryer sheet: accessibility label of the drying minutes wheel.") }
            }
            .pickerStyle(.wheel)
            .labelsHidden()
            .frame(height: 110)
            .clipped()
        }
        .padding(.vertical, 4)
    }

    // MARK: - Presets

    private var presetRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(AceDryingPreset.all) { preset in
                    let temp = min(max(preset.tempC, PrinterCommands.dryTempRange.lowerBound), PrinterCommands.dryTempRange.upperBound)
                    let selected = temp == tempC && preset.hours * 60 == minutes
                    Button {
                        tempC = temp
                        minutes = Self.clamp(minutes: preset.hours * 60)
                    } label: {
                        Text(presetLabel(preset, temp: temp))
                            .font(.subheadline.weight(.medium))
                            .padding(.horizontal, 14)
                            .frame(minHeight: 44)
                            .foregroundStyle(selected ? Color.white : Color.accentColor)
                            .background(selected ? Color.accentColor : Color.accentColor.opacity(0.12), in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.vertical, 2)
        }
        .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 4, trailing: 16))
    }

    private func presetLabel(_ preset: AceDryingPreset, temp: Int) -> String {
        let temperature = AceText.celsius(Double(temp), locale: .current)
        let duration = AceText.timeLeft(minutes: preset.hours * 60)
        let material = preset.material
        return String(localized: "\(material) \(temperature) · \(duration)", comment: "Dryer sheet: a drying preset button. Placeholders in order: the material code such as PLA (not translated), the temperature such as 45 °C, and the time such as 6 hr.")
    }

    // MARK: - Mode

    private func modeSection(_ unit: AceUnit) -> some View {
        let mode = Binding<AceDryerMode>(
            get: { unit.dryer.mode ?? .manual },
            set: { new in
                guard new != unit.dryer.mode else { return }
                if new == .humidity {
                    guard unit.dryer.humidityAllowed else { return }
                    confirmsHumidity = true
                } else {
                    run(.mode, unit) { await setMode(unit, new) }
                }
            }
        )
        return Section {
            Picker(selection: mode) {
                Text("Manual", comment: "Dryer sheet: dryer mode where the dryer runs only when started by hand.").tag(AceDryerMode.manual)
                Text("During Print", comment: "Dryer sheet: dryer mode where the dryer runs while a print runs.").tag(AceDryerMode.print)
                // A segmented picker cannot grey out one segment, so Humidity is
                // left out until the printer allows it (unless it is already on).
                if unit.dryer.humidityAllowed || unit.dryer.mode == .humidity {
                    Text("Humidity", comment: "Dryer sheet: dryer mode where the dryer runs by itself when the chamber gets humid.")
                        .tag(AceDryerMode.humidity)
                }
            } label: {
                Text("Mode", comment: "Dryer sheet: label of the dryer mode picker.")
            }
            .pickerStyle(.segmented)
            .disabled(isLocked)
        } header: {
            Text("Mode", comment: "Dryer sheet: header of the dryer mode section.")
        } footer: {
            // Whatever the dryer's state, a change the unit has not shown is said here.
            VStack(alignment: .leading, spacing: 4) {
                if let unconfirmed { Text(unconfirmed) }
                if !unit.dryer.humidityAllowed {
                    Text("Turn on Humidity mode in the printer's configuration (unattended_drying).", comment: "Dryer sheet footer: how to make Humidity mode available, since it cannot be picked here. unattended_drying is a setting name in the printer's configuration and stays as is.")
                }
            }
        }
    }

    // MARK: - Running an action

    private func run(_ work: Work, _ unit: AceUnit, _ action: @escaping () async -> PrinterActionOutcome) {
        guard working == nil else { return }
        working = work
        unconfirmed = nil
        Task {
            let outcome = await action()
            working = nil
            switch outcome {
            case .done, .stopped: break
            case .notConfirmed(let message): unconfirmed = message
            case .failed(let message): failure = message
            }
        }
    }
}

// MARK: - Previews

private enum DryerPreview {
    static func unit(_ state: AceDryerState, target: Int? = nil, left: Int? = nil, fault: String? = nil, mode: AceDryerMode = .manual, humidityAllowed: Bool = true) -> AceUnit {
        AceUnit(
            object: "ace2k a", name: "a", isLinked: true, chamberC: 25.8, humidity: 17,
            dryer: AceDryer(state: state, targetC: target, remainingMinutes: left, durationMinutes: nil, fault: fault, mode: mode, humidityAllowed: humidityAllowed, lastTempC: 45, lastMinutes: 360),
            bays: []
        )
    }

    static func sheet(_ unit: AceUnit?, online: Bool = true, queued: Bool = false) -> some View {
        Color.clear.sheet(isPresented: .constant(true)) {
            AceDryerContent(
                unit: unit, title: "ACE 2 Pro", isOnline: online, isBusy: queued, isQueued: queued,
                start: { _, _, _ in .done }, stop: { _ in .done }, clearFault: { _ in .done }, setMode: { _, _ in .done }
            )
        }
    }
}

#Preview("Idle") { DryerPreview.sheet(DryerPreview.unit(.idle)) }
#Preview("Heating") { DryerPreview.sheet(DryerPreview.unit(.heating, target: 55, left: 134)) }
#Preview("Cooldown") { DryerPreview.sheet(DryerPreview.unit(.cooldown)) }
#Preview("Fault") { DryerPreview.sheet(DryerPreview.unit(.fault, fault: "Heater overheated")) }
#Preview("Humidity not allowed") { DryerPreview.sheet(DryerPreview.unit(.idle, humidityAllowed: false)) }
#Preview("Waiting for the printer") { DryerPreview.sheet(DryerPreview.unit(.idle), queued: true) }
#Preview("Unit gone") { DryerPreview.sheet(nil) }
