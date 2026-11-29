//
//  ScaleSetupView.swift
//  SpoolKid
//
//  Purpose: The one place a Bluetooth scale is set up. Choose it once here and
//  every weighing screen uses it without asking again — a household owns one
//  kitchen scale, and picking it per spool was the friction the owner reported
//  (2026-09-09).
//
//  Three states, one at a time, because a setup screen is scanned and not read:
//  CHOOSING (two numbered steps and the list), TRYING (one instruction — put a
//  weight on — and no list), and either a paired scale or a step-by-step way to
//  contribute a capture of the one SpoolKid could not read.
//
//  Setting up succeeds when SpoolKid reads a weight, not when it connects.
//

//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

import SwiftUI

struct ScaleSetupView: View {

    @EnvironmentObject private var scale: BLEScaleService
    @AppStorage(AppConfig.diagnosticsEnabledKey) private var diagnosticsEnabled = false
    @State private var confirmingForget = false
    /// The scale on the bench is not always the scale that was set up — it may
    /// have been replaced, or the system may have forgotten the peripheral. The
    /// list is hidden while a working scale is paired and one tap away when it
    /// is not working.
    @State private var choosingAnother = false
    /// The scale being tried right now. While this is set the list is gone and
    /// the screen asks for one thing only.
    @State private var trying: BLEScaleService.Discovery?
    /// How the trial ended, when it ran out of time. Only then is anything
    /// asked of the user: a scale that has not been given a weight yet is not a
    /// scale that failed.
    ///
    /// The two cases need opposite advice, so they are not one case. A scale
    /// that was never reached is probably switched off; only a scale that
    /// talked and could not be understood is worth a capture.
    private enum Failure { case unreachable, unreadable }
    @State private var failure: Failure?
    /// Whether the link was ever up during this trial. Not `scale.connected`,
    /// which is a live answer: this scale family hangs up every few seconds, so
    /// at the moment of the deadline a working scale is usually disconnected.
    @State private var everConnected = false

    /// How long a scale gets to produce a weight before SpoolKid says it
    /// cannot. Long enough to switch it back on and fetch a spool — this scale
    /// family powers itself down after a few idle seconds, so a short deadline
    /// would condemn a working scale for being asleep.
    private static let giveUpAfter: TimeInterval = 45

    var body: some View {
        Form {
            if let message = scale.availability.message {
                Section { Text(message) }
            }

            if scale.paired != nil && trying == nil {
                pairedSection
            }

            if let trying {
                tryingSection(trying)
            }

            switch failure {
            case .unreadable: unreadableSection
            case .unreachable: unreachableSection
            case nil: EmptyView()
            }

            if showsList {
                if scale.paired == nil && failure == nil { stepsSection }
                discoverySection
            }
        }
        .navigationTitle("Bluetooth Scale")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            scale.start()
            // A paired scale is reconnected, not re-chosen. Scanning is for the
            // case where there is nothing to reconnect to.
            if scale.paired == nil { scale.startScan() } else { scale.ensureConnected() }
        }
        .onDisappear { scale.stopScan() }
        // Pairing completes on a decoded weight, which arrives from the radio
        // rather than from anything the user tapped — so success is observed,
        // not returned.
        .onChange(of: scale.paired) { _, new in
            guard new != nil else { return }
            trying = nil
            failure = nil
        }
        .onChange(of: scale.connected) { _, new in
            if new != nil { everConnected = true }
        }
        .task(id: trying?.id) {
            guard trying != nil else { return }
            try? await Task.sleep(for: .seconds(Self.giveUpAfter))
            guard !Task.isCancelled, trying != nil else { return }
            trying = nil
            failure = everConnected ? .unreadable : .unreachable
            scale.startScan()
        }
        .confirmationDialog(
            Text(scale.paired.map { paired in String(localized: "Forget \(paired.name)?", comment: "Title of the confirmation dialog for forgetting the paired Bluetooth scale. %@ is the scale's name.") }
                 ?? String(localized: "Forget this scale?", comment: "Title of the confirmation dialog for forgetting the paired Bluetooth scale when it has no name.")),
            isPresented: $confirmingForget,
            titleVisibility: .visible
        ) {
            Button("Forget Scale", role: .destructive) {
                scale.unpair()
                // Straight back to a list, not to an empty screen with no way
                // forward: forgetting a scale is usually the first half of
                // setting a different one up.
                scale.startScan()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The weighing screens stop offering a scale until you set one up again. What it calls zero is remembered, so setting the same scale up again takes no relearning.", comment: "Message of the confirmation dialog for forgetting the Bluetooth scale.")
        }
    }

    /// The list is for choosing, and choosing is not what any of the other
    /// states are for.
    private var showsList: Bool {
        trying == nil && (scale.paired == nil || choosingAnother)
    }

    // MARK: - Choosing

    private var stepsSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 12) {
                Label(LocalizedStringResource("Turn ON the scale (empty)", comment: "Step 1 of 2 in Bluetooth scale setup. Keep ON as a word to stress; the pan must be empty."), systemImage: "1.circle.fill")
                Label(LocalizedStringResource("Choose your scale on the list below", comment: "Step 2 of 2 in Bluetooth scale setup; the list is the discovered devices below."), systemImage: "2.circle.fill")
            }
            .font(.headline)
            .padding(.vertical, 4)
        }
    }

    private var discoverySection: some View {
        Section {
            if named.isEmpty {
                Text(scale.isScanning
                     ? String(localized: "Looking…", comment: "Placeholder in the Bluetooth scale list while scanning for devices.")
                     : String(localized: "Nothing found yet.", comment: "Placeholder in the Bluetooth scale list when scanning ended and found nothing."))
                    .foregroundStyle(.secondary)
            }
            ForEach(named, id: \.discovery.id) { row($0) }

            if !unnamed.isEmpty {
                DisclosureGroup(String(localized: "Devices with no name (\(unnamed.count))", comment: "Collapsed group in the Bluetooth scale list for devices that advertise no name. %lld is how many.")) {
                    ForEach(unnamed, id: \.discovery.id) { row($0) }
                }
                .font(.subheadline)
            }
        } header: {
            Text(scale.isScanning
                 ? String(localized: "Scanning…", comment: "Header of the Bluetooth scale list while scanning.")
                 : String(localized: "Found", comment: "Header of the Bluetooth scale list once scanning ended."))
        }
    }

    private func row(_ entry: (discovery: BLEScaleService.Discovery, reason: String?)) -> some View {
        Button {
            choosingAnother = false
            failure = nil
            everConnected = false
            trying = entry.discovery
            scale.connect(entry.discovery)
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.discovery.name)
                if let reason = entry.reason {
                    Text(reason)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .buttonStyle(.borderless)
    }

    // MARK: - Trying one

    private func tryingSection(_ discovery: BLEScaleService.Discovery) -> some View {
        Section {
            VStack(alignment: .leading, spacing: 8) {
                Text("Place a weight on your scale to finalize pairing", comment: "Instruction while pairing a Bluetooth scale: it is confirmed by a weight arriving.")
                    .font(.headline)
                Text(tryingStatus(discovery))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .padding(.vertical, 4)

            Button(LocalizedStringResource("Choose a Different Scale", comment: "Button while trying a Bluetooth scale that goes back to the list of devices.")) {
                trying = nil
                scale.startScan()
            }
            .buttonStyle(.borderless)
        }
    }

    private func tryingStatus(_ discovery: BLEScaleService.Discovery) -> String {
        let name = discovery.name
        if scale.isConnecting { return String(localized: "Connecting to \(name)…", comment: "Status while pairing a Bluetooth scale. %@ is the scale's device name.") }
        if scale.isReconnecting { return String(localized: "\(name) went quiet — waiting for it to wake.", comment: "Status while pairing a Bluetooth scale that stopped answering. %@ is the scale's device name.") }
        if scale.connected != nil { return String(localized: "Connected to \(name).", comment: "Status while pairing a Bluetooth scale. %@ is the scale's device name.") }
        return String(localized: "Waiting for \(name).", comment: "Status while pairing a Bluetooth scale. %@ is the scale's device name.")
    }

    // MARK: - Paired

    @ViewBuilder
    private var pairedSection: some View {
        Section {
            HStack {
                Label(scale.paired?.name ?? String(localized: "Scale", comment: "Fallback name of the paired Bluetooth scale when it has none."), systemImage: "scalemass")
                Spacer()
                Text(statusText)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }

            if let reading = scale.reading {
                HStack {
                    Image(systemName: "checkmark.seal.fill").foregroundStyle(.green)
                    Text(SpoolWeightMath.formatGrams(Double(reading.grams)))
                        .font(.system(.title2, design: .rounded).weight(.semibold))
                        .monospacedDigit()
                    Spacer()
                    Text(reading.isSettled
                         ? String(localized: "steady", comment: "Tag next to the live scale reading: the scale reports the weight as settled.")
                         : String(localized: "moving", comment: "Tag next to the live scale reading: the weight is still changing."))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }

            // Learned by watching the scale rest, so this is a correction and
            // not a step. It is here rather than on the weighing screens for
            // the same reason the whole screen exists: setting a scale up is
            // not something to do with a spool in one hand.
            if scale.canSetZero {
                Button(LocalizedStringResource("Pan Is Empty — Zero It", comment: "Button in the paired-scale section that tells the app the pan is empty, so it learns the scale's zero.")) { scale.setZeroToCurrentReading() }
                    .buttonStyle(.borderless)
            }

            if !choosingAnother {
                Button(LocalizedStringResource("Choose a Different Scale", comment: "Button in the paired-scale section that shows the list of devices again.")) {
                    choosingAnother = true
                    scale.startScan()
                }
                .buttonStyle(.borderless)
            }

            Button(LocalizedStringResource("Forget This Scale", comment: "Destructive button in the paired-scale section that unpairs the Bluetooth scale."), role: .destructive) { confirmingForget = true }
                .buttonStyle(.borderless)
        } header: {
            Text("Your Scale")
        } footer: {
            Text(scale.knowsZero
                 ? String(localized: "Ready. Take a weight in Weigh Spools, or on any spool's Measured Weight.", comment: "Footer under the paired Bluetooth scale once it is ready. Weigh Spools and Measured Weight are names of screens and fields.")
                 : String(localized: "Take everything off the pan — SpoolKid is learning what this scale calls zero.", comment: "Shown while the app is learning the scale's zero reading; the pan must be empty."))
                .font(.subheadline)
        }
    }

    // MARK: - The one that could not be read

    /// Reached only after the trial ran out of time, and written as steps
    /// because every one of them is a thing to do somewhere else in iOS. Each
    /// step is its own row: a Form row holding text AND a control collapses
    /// into one tap target and the control never fires.
    private var unreadableSection: some View {
        Section {
            if diagnosticsEnabled {
                Label(LocalizedStringResource("Help Improve SpoolKid is on", comment: "Status row in Bluetooth scale troubleshooting: the Help Improve SpoolKid setting is already on."), systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.secondary)
            } else {
                Button { openAppSettings() } label: {
                    Label(LocalizedStringResource("Switch on Help Improve SpoolKid", comment: "Step 1 in Bluetooth scale troubleshooting; opens iOS Settings where the Help Improve SpoolKid toggle is."), systemImage: "1.circle.fill")
                }
                .buttonStyle(.borderless)
            }
            Label(LocalizedStringResource("Tap the bug button on Tags or Library, then Bluetooth Scale", comment: "Step 2 in Bluetooth scale troubleshooting. Tags and Library are tab names; the bug button is an icon."), systemImage: "2.circle.fill")
            // Points at the explorer's own steps instead of restating them.
            // This line said "record it with a weight on" for one commit, which
            // skipped the EMPTY pan — the step four of the owner's eight
            // captures missed, and the one that makes a capture decodable at
            // all. A procedure written twice drifts, so it is written once, in
            // `BLEScaleExplorerView.nextStep`.
            Label(LocalizedStringResource("Follow its steps — the empty pan comes first, and it matters most", comment: "Step 3 in Bluetooth scale troubleshooting."), systemImage: "3.circle.fill")
            Link(destination: DiagnosticsHubView.issuesURL) {
                Label(LocalizedStringResource("Send it in a GitHub issue", comment: "Step 4 in Bluetooth scale troubleshooting; a link to the GitHub issues page. GitHub stays untranslated."), systemImage: "4.circle.fill")
            }
        } header: {
            Text("Not Readable Yet", comment: "Section header in Bluetooth scale setup after a scale connected but its weight could not be read.")
        } footer: {
            Text("SpoolKid could not read a weight from that scale. A recording of it is what makes support for it possible — nothing is sent automatically, and every capture ends at a Share sheet you drive.", comment: "Footer of the Not Readable Yet section in Bluetooth scale setup.")
                .font(.subheadline)
        }
    }

    private var unreachableSection: some View {
        Section {
            // Names the control that is actually on screen. With a scale
            // already paired the list is not shown — the way back is the button
            // in the section above — and pointing at a list that is not there
            // is the same defect as a button that does nothing.
            Text(scale.paired == nil
                 ? String(localized: "SpoolKid never reached that scale. Switch it on, keep it close to the phone, and choose it again from the list below.", comment: "Shown in Bluetooth scale setup when a scale was never reached and no scale is paired.")
                 : String(localized: "SpoolKid never reached that scale. Switch it on, keep it close to the phone, and tap Choose a Different Scale above to retry.", comment: "Shown in Bluetooth scale setup when a scale was never reached and another is paired. Choose a Different Scale is the name of a button above."))
        } header: {
            Text("No Answer", comment: "Section header in Bluetooth scale setup when the scale never answered.")
        }
    }

    // MARK: - Detail

    /// Never filtered, only ranked — the scale that matters may be the one no
    /// rule recognises.
    ///
    /// Ordered by likelihood, then by signal strength — the scale being set up
    /// is the one on the bench in front of the user, so nearest-first is the
    /// right order. The strength is a three-second mean (`RollingRSSI`), not a
    /// single reading: a raw RSSI wanders several dB between advertisements and
    /// made the rows trade places under the user's thumb. First-seen breaks a
    /// remaining tie, because `sorted(by:)` is not a stable sort and two
    /// equal-strength rows would otherwise swap for no reason at all.
    private var ranked: [(discovery: BLEScaleService.Discovery, reason: String?)] {
        scale.discoveries
            .enumerated()
            .map { index, discovery -> (Int, BLEScaleService.Discovery, BLEScaleLikelihood, String?) in
                let (level, reason) = BLEScaleHeuristic.rank(name: discovery.name, advertised: discovery.advertised)
                return (index, discovery, level, reason)
            }
            .sorted { left, right in
                if left.2 != right.2 { return left.2 > right.2 }
                if left.1.rssi != right.1.rssi { return left.1.rssi > right.1.rssi }
                return left.0 < right.0
            }
            .map { (discovery: $0.1, reason: $0.3) }
    }

    /// Peripherals that have not said what they are. Kept, but folded away:
    /// a bench is surrounded by anonymous radios, and none of them is the
    /// scale — except on the day one is, which is why this collapses rather
    /// than filters.
    private var named: [(discovery: BLEScaleService.Discovery, reason: String?)] {
        ranked.filter { $0.discovery.name != BLEScaleService.Discovery.unnamed }
    }

    private var unnamed: [(discovery: BLEScaleService.Discovery, reason: String?)] {
        ranked.filter { $0.discovery.name == BLEScaleService.Discovery.unnamed }
    }

    private var statusText: String {
        if scale.isConnecting { return String(localized: "connecting…", comment: "Short status next to the paired scale's name: connecting.") }
        if scale.isReconnecting { return String(localized: "waiting for it", comment: "Short status next to the paired scale's name: the scale went quiet and the app waits for it to wake.") }
        if scale.connected != nil {
            return scale.canDecode
                ? String(localized: "reading", comment: "Short status next to the paired scale's name: weights are being read.")
                : String(localized: "connected", comment: "Short status next to the paired scale's name: connected but no weight decoded yet.")
        }
        return String(localized: "not connected", comment: "Short status next to the paired scale's name: not connected.")
    }

    private func openAppSettings() {
        guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
        UIApplication.shared.open(url)
    }
}
