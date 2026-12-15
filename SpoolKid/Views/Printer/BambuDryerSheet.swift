//
//  BambuDryerSheet.swift
//  SpoolKid
//
//  Purpose: The dryer sheet of a Bambu AMS unit, reached through BamBuddy: live readings, then Start Drying (a temperature and hours) for an idle dryer, or Stop Drying while it runs. Commands go to the service; their outcomes are shown here, in the sheet, which outlives the command.
//

//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

import SwiftUI

/// The dryer's plan: the temperatures on offer, the default profile and the hours BamBuddy accepts.
nonisolated struct BambuDryerPlan: Equatable {
    /// 45 to 85 °C in steps of 5.
    static let temps = Array(stride(from: 45, through: 85, by: 5))
    static let defaultTemp = 45
    static let defaultHours = 4
    /// The hours the drying start accepts (controller ruling).
    static let hours: ClosedRange<Int> = 1...24

    /// Why Start Drying is refused now: the printer is printing and does not dry while printing.
    static func startBlockedReason(status: BamBuddyStatus) -> String? {
        guard status.isPrinting, !status.supportsDryingWhilePrinting else { return nil }
        return String(localized: "Drying can't start while the printer is printing.",
                      comment: "Why starting a Bambu AMS dryer is refused: the printer is printing and BamBuddy says it does not dry during a print.")
    }
}

struct BambuDryerSheet: View {
    let unitID: Int
    @ObservedObject var service: BamBuddyPrinterService

    @Environment(\.dismiss) private var dismiss
    @State private var tempC = BambuDryerPlan.defaultTemp
    @State private var hours = BambuDryerPlan.defaultHours
    @State private var working: Work?
    @State private var outcome: BambuCommandOutcome?

    private enum Work { case starting, stopping }

    private var status: BamBuddyStatus? { service.status }
    private var unit: BamBuddyAmsUnit? { status?.units.first { $0.id == unitID } }
    private var isOnline: Bool { service.connection == .online && status?.connected == true }
    /// A command of this sheet runs now; another's never locks it.
    private var isWorking: Bool { working != nil }
    /// Nothing else may start while this sheet's own command runs.
    private var canCommand: Bool { isOnline && !isWorking }
    /// This unit's card says it can dry (the printer supports it and the unit is not a plain AMS).
    private var canDry: Bool { cardDisplay?.canDry == true }
    private var cardDisplay: BambuAmsCardDisplay? {
        guard let status else { return nil }
        return BambuAmsCardDisplay.cards(status: status, serial: service.printer.bambuddy?.serial ?? "", assignments: [], spools: [])
            .first { $0.unitID == unitID }
    }
    private var isDrying: Bool { unit?.dryer?.isDrying == true }
    private var blockedReason: String? { status.flatMap(BambuDryerPlan.startBlockedReason) }

    private var title: String {
        cardDisplay?.title ?? ""
    }

    var body: some View {
        NavigationStack {
            Form {
                statusSection
                if unit != nil {
                    if isDrying {
                        stopSection
                    } else if blockedReason == nil, canDry {
                        startSection
                    }
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    if isWorking { ProgressView() } else { Button("Done") { dismiss() } }
                }
            }
            .alert(outcome?.alertTitle ?? "", isPresented: Binding(get: { outcome != nil }, set: { if !$0 { outcome = nil } }), presenting: outcome) { _ in
                Button("OK", role: .cancel) {}
            } message: { shown in
                if let message = shown.alertMessage { Text(verbatim: message) }
            }
        }
        .presentationDetents([.medium, .large])
        // A swipe-away mid-command would lose the outcome alert, which lives in this sheet.
        .interactiveDismissDisabled(isWorking)
    }

    // MARK: - Status

    private var statusSection: some View {
        Section {
            if let unit {
                if let humidity = unit.humidity {
                    LabeledContent(String(localized: "Humidity", comment: "Dryer sheet: label of the AMS unit's humidity."), value: "\(humidity) %")
                }
                if let temperature = unit.temperature {
                    LabeledContent(String(localized: "Temperature", comment: "Dryer sheet: label of the AMS unit's temperature."),
                                   value: AceText.celsius(temperature, locale: .current))
                }
                LabeledContent(String(localized: "Dryer", comment: "Dryer sheet: label of the dryer's state, such as Idle or Drying."),
                               value: isDrying ? String(localized: "Drying", comment: "Dryer sheet: the dryer is running.") : String(localized: "Idle", comment: "Dryer sheet: the dryer is not running."))
                if isDrying, let target = unit.dryer?.targetC {
                    LabeledContent(String(localized: "Drying Target", comment: "Dryer sheet of a Bambu AMS unit: label of the drying target temperature."),
                                   value: AceText.celsius(Double(target), locale: .current))
                }
                if let blockedReason {
                    Label(blockedReason, systemImage: "info.circle")
                        .foregroundStyle(.secondary)
                }
                if isDrying, let minutes = unit.dryer?.minutesLeft {
                    LabeledContent(String(localized: "Time Left", comment: "Dryer sheet: label of the drying time still to run."),
                                   value: Duration.seconds(minutes * 60).formatted(.units(allowed: [.hours, .minutes], width: .narrow)))
                }
            } else {
                Label(String(localized: "Not connected", comment: "Dryer sheet: the AMS unit cannot be reached."), systemImage: "bolt.slash")
                    .foregroundStyle(.secondary)
            }
        } footer: {
            if !isOnline {
                Text("The printer is offline.", comment: "Dryer sheet footer: the printer cannot be reached, so the dryer cannot be changed.")
            }
        }
    }

    // MARK: - Actions

    private var startSection: some View {
        Section {
            Picker(selection: $tempC) {
                ForEach(BambuDryerPlan.temps, id: \.self) { value in
                    Text(AceText.celsius(Double(value), locale: .current)).tag(value)
                }
            } label: {
                Text("Temperature", comment: "Dryer sheet: picker for the drying temperature.")
            }
            .frame(minHeight: 44)
            Picker(selection: $hours) {
                ForEach(Array(BambuDryerPlan.hours), id: \.self) { value in
                    Text(Measurement(value: Double(value), unit: UnitDuration.hours).formatted(.measurement(width: .abbreviated, usage: .asProvided))).tag(value)
                }
            } label: {
                Text("Duration", comment: "Dryer sheet: label of the drying time picker.")
            }
            .frame(minHeight: 44)
            Button {
                run(.starting) { await service.startDrying(unitID: unitID, tempC: tempC, hours: hours) }
            } label: {
                commandLabel(
                    Text("Start Drying", comment: "Dryer sheet: the one button that starts the dryer."),
                    busy: Text("Starting…", comment: "Dryer sheet: shown on the button while the dryer is starting."),
                    isBusy: working == .starting
                )
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .disabled(!canCommand)
            .listRowInsets(EdgeInsets())
            .listRowBackground(Color.clear)
        }
    }

    private var stopSection: some View {
        Section {
            Button(role: .destructive) {
                run(.stopping) { await service.stopDrying(unitID: unitID) }
            } label: {
                commandLabel(
                    Text("Stop Drying", comment: "Dryer sheet: the one button that stops the dryer."),
                    busy: Text("Stopping…", comment: "Dryer sheet: shown on the button while the dryer is stopping."),
                    isBusy: working == .stopping
                )
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .disabled(!canCommand)
            .listRowInsets(EdgeInsets())
            .listRowBackground(Color.clear)
        }
    }

    private func commandLabel(_ text: Text, busy: Text, isBusy: Bool) -> some View {
        HStack(spacing: 8) {
            if isBusy { ProgressView() }
            (isBusy ? busy : text).fontWeight(.semibold)
        }
        .frame(maxWidth: .infinity, minHeight: 36)
    }

    /// Runs a command; its outcome is shown once, here. A confirmed command needs no alert: the readings show it.
    private func run(_ work: Work, _ command: @escaping () async -> BambuCommandOutcome) {
        guard canCommand else { return }
        working = work
        Task {
            let result = await command()
            working = nil
            if result != .confirmed { outcome = result }
        }
    }
}
