//
//  BLEScaleExplorerView.swift
//  SpoolKid
//
//  Purpose: The bench screen for an unknown Bluetooth scale. Find it, connect,
//  subscribe to whatever it pushes, and record the bytes next to the weights
//  its own display is showing. What leaves this screen is a transcript.
//
//  It does not weigh anything itself, and says so: it records what an
//  unknown scale sends so its format can be decoded from the transcript.
//
//  The screen leads with what the bytes MEAN, not with the bytes. The first
//  owner session (2026-09-08) came back with "the output seemed all jibberish
//  to me" — hex is the deliverable, but it is not the interface.
//

//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

import SwiftUI

struct BLEScaleExplorerView: View {

    @EnvironmentObject private var scale: BLEScaleService
    @State private var markInput = ""
    @State private var showingCamera = false
    @State private var showingRaw = false
    @State private var commandText = ""
    @State private var commandTarget = ""
    @State private var addFraming = true
    @State private var bundleURL: URL?
    @State private var bundleError: String?
    /// The current device has had long enough to send something.
    @State private var waitedLongEnough = false
    @FocusState private var markFieldFocused: Bool

    /// Newest first. During a capture the interesting bytes are the ones that
    /// just arrived, and scrolling to the bottom of two thousand rows to see
    /// them is not something to do one-handed at a bench.
    private var recentEntries: [BLELogEntry] {
        Array(scale.log.suffix(120).reversed())
    }

    private var rankedDiscoveries: [(discovery: BLEScaleService.Discovery, reason: String?)] {
        scale.discoveries
            .map { discovery -> (BLEScaleService.Discovery, BLEScaleLikelihood, String?) in
                let (level, reason) = BLEScaleHeuristic.rank(name: discovery.name, advertised: discovery.advertised)
                return (discovery, level, reason)
            }
            .sorted { ($0.1, $0.0.rssi) > ($1.1, $1.0.rssi) }
            .map { (discovery: $0.0, reason: $0.2) }
    }

    private var hasMarks: Bool { scale.markTotal > 0 }

    var body: some View {
        Form {
            if let message = scale.availability.message {
                Section {
                    Text(message).font(.body)
                }
            }

            if let error = scale.lastError {
                Section {
                    Text(error)
                        .font(.body)
                        .foregroundStyle(.red)
                }
            }

            // Order is the owner's (2026-09-08): guidance first and visually
            // distinct so nobody hunts for it, then the two things a tester
            // touches — connect, and mark — and only then what the bytes say.
            // Marking used to sit below the analysis and needed a scroll to
            // reach, which is the wrong way round on a scale that goes quiet
            // five seconds after it starts talking.
            stepsSection
            connectionSection
            // Gated on `device`, NOT on `connected`. This scale drops the link
            // every five seconds; gating on the live link tore the section — and
            // the weight field's keyboard focus with it — out from under the
            // tester mid-word (owner, 2026-09-08). A mark needs a capture, not
            // a live radio.
            if scale.device != nil {
                recognitionSection
                captureSection
                typedMarkSection
            }
            if !scale.digests.isEmpty {
                readingSection
            }
            if scale.connected != nil {
                advancedSection
                commandSection
            }
            logSection
        }
        .navigationTitle("Bluetooth Scale")
        .navigationBarTitleDisplayMode(.inline)
        .keyboardDoneBar()
        .onAppear { scale.start() }
        .onDisappear { scale.stopScan() }
        .task(id: scale.device?.id) {
            waitedLongEnough = false
            guard scale.device != nil else { return }
            try? await Task.sleep(for: .seconds(ScaleSetupView.giveUpAfter))
            if !Task.isCancelled { waitedLongEnough = true }
        }
        .fullScreenCover(isPresented: $showingCamera) {
            CameraCaptureView { data in
                showingCamera = false
                // A cancelled camera does NOT file the mark. The tester asked
                // for a photograph; quietly filing an unverified mark instead
                // would put a number in the transcript they think is backed by
                // evidence and is not.
                if let data { scale.mark(grams: nil, photo: data) }
            }
            .ignoresSafeArea()
        }
        .sheet(isPresented: Binding(
            get: { bundleURL != nil },
            set: { if !$0 { bundleURL = nil } }
        )) {
            if let bundleURL { ActivityShareSheet(url: bundleURL) }
        }
    }

    // MARK: - Actions

    /// The photograph is the evidence; the typed figure is a convenience. A
    /// mark with neither is meaningless, so that one case is refused.
    private func commitMark(photo: Data?) {
        let grams = SpoolWeightMath.parseWeight(markInput)
        guard grams != nil || photo != nil else { return }
        scale.mark(grams: grams, photo: photo)
        markInput = ""
        markFieldFocused = false
    }

    private func packageAndShare() {
        bundleError = nil
        do {
            bundleURL = try scale.makeBundle()
        } catch {
            bundleError = String(localized: "Could not package the capture: \(error.localizedDescription)", comment: "Bluetooth Scale explorer error when preparing a capture to share. %@ is the system's explanation.")
        }
    }

    /// Says what the capture is worth to someone reading it later. A run of
    /// typed-only marks is not a failure, but it is worth knowing about while
    /// the scale is still on the bench and another mark costs nothing.
    nonisolated static func markSummary(verified: Int, unverified: Int, unmatchable: Int) -> String {
        let total = verified + unverified
        var summary: String
        switch (verified, unverified) {
        case (let v, 0):
            summary = String(localized: "\(v) marks, all photographed.", comment: "Bluetooth Scale explorer, under the Mark a weight section. %lld is how many weights were marked; the catalog has plural forms.")
        case (0, let u):
            summary = String(localized: "\(u) marks, none photographed \u{2014} nobody else can check these.", comment: "Bluetooth Scale explorer, under the Mark a weight section. %lld is how many weights were marked by typing only; the catalog has plural forms.")
        case (let v, let u):
            summary = String(localized: "\(v) photographed, \(u) typed only.", comment: "Bluetooth Scale explorer, under the Mark a weight section. First %lld is how many marks have a photo; second %lld how many were typed without one.")
        }
        // Said second because it is the one that decides whether the session
        // was worth doing: a mark taken while the scale was silent can never
        // be paired with a reading.
        if unmatchable > 0 {
            // A second sentence on its own line, each one a catalog entry.
            summary += "\n" + (unmatchable == total
                ? String(localized: "None of them can be matched to a reading \u{2014} every one was taken while the scale was silent.", comment: "Bluetooth Scale explorer, second line under the Mark a weight section: no mark can be matched to a reading.")
                : String(localized: "\(unmatchable) of them cannot be matched to a reading.", comment: "Bluetooth Scale explorer, second line under the Mark a weight section. %lld is how many marks cannot be matched to a reading."))
        }
        return summary
    }

    /// What the tester should do next, from the state alone. The owner asked
    /// for exactly this (2026-09-08): the screen offers a dozen controls and
    /// said nothing about the order they go in.
    /// The one instruction that matters right now.
    ///
    /// The empty pan comes FIRST, before any weight. A scale at rest reads
    /// zero, so the empty reading is what every later reading has to be
    /// compared against — and in four of the owner's eight captures the pan was
    /// never empty, which is exactly why no rule could recover the scale's zero
    /// from them (2026-09-09). It costs ten seconds and it
    /// is worth more than a third weight.
    nonisolated static func nextStep(
        hasDevice: Bool, isScanning: Bool, foundAny: Bool,
        knowsZero: Bool, canDecode: Bool, packets: Int, marks: Int, staysSilent: Bool
    ) -> String {
        if !hasDevice && !isScanning {
            return String(localized: "1. Switch the scale on, then tap Scan for Scales.", comment: "Bluetooth Scale explorer, the highlighted next-step instruction. Step 1 of 7; keep the step number. 'Scan for Scales' is a button on this screen.")
        }
        if !hasDevice && !foundAny {
            return String(localized: "2. Waiting for the scale to appear. Press its button to wake it.", comment: "Bluetooth Scale explorer, the highlighted next-step instruction. Step 2 of 7; keep the step number.")
        }
        if !hasDevice {
            return String(localized: "2. Tap the scale in the list below.", comment: "Bluetooth Scale explorer, the highlighted next-step instruction. Step 2 of 7; keep the step number.")
        }
        // Says how to MAKE it talk. This scale sends nothing at all until the
        // weight changes, so a tester waiting politely on an undisturbed pan
        // waits forever (owner's device session, 2026-09-08).
        if packets == 0 && staysSilent {
            return String(localized: "3. This device has sent nothing. Check that it is your scale: switch the scale off, and if this device stays connected, tap Disconnect and choose another. If it is your scale, tap Share Capture and attach it to a GitHub issue.", comment: "Bluetooth Scale explorer, the highlighted next-step instruction when the connected device has sent nothing for 45 seconds. Step 3 of 7; keep the step number. 'Disconnect' and 'Share Capture' are buttons on this screen; GitHub is a product name.")
        }
        if packets == 0 {
            return String(localized: "3. Take everything off the pan, then press its button or tap the pan — it says nothing until something changes.", comment: "Bluetooth Scale explorer, the highlighted next-step instruction. Step 3 of 7; keep the step number.")
        }
        if !knowsZero {
            return String(localized: "4. With the pan EMPTY and the scale settled, tap Pan Is Empty. This is the important one.", comment: "Bluetooth Scale explorer, the highlighted next-step instruction. Step 4 of 7; keep the step number. 'Pan Is Empty' is a button on this screen.")
        }
        if canDecode {
            return marks == 0
                ? String(localized: "5. SpoolKid can read this scale. Put a spool on and check its figure against the display.", comment: "Bluetooth Scale explorer, the highlighted next-step instruction. Step 5 of 7; keep the step number.")
                : String(localized: "6. Tap Share Capture and attach it to a GitHub issue.", comment: "Bluetooth Scale explorer, the highlighted next-step instruction. Step 6 of 7; keep the step number. 'Share Capture' is a button on this screen; GitHub is a product name.")
        }
        if marks == 0 {
            return String(localized: "5. Put a weight on and, once the display settles, tap Photograph the Display.", comment: "Bluetooth Scale explorer, the highlighted next-step instruction. Step 5 of 7; keep the step number. 'Photograph the Display' is a button on this screen.")
        }
        if marks < 3 {
            return String(localized: "6. Change the weight and photograph again. Three different weights is the target.", comment: "Bluetooth Scale explorer, the highlighted next-step instruction. Step 6 of 7; keep the step number.")
        }
        return String(localized: "7. Tap Share Capture and attach it to a GitHub issue.", comment: "Bluetooth Scale explorer, the highlighted next-step instruction. Step 7 of 7; keep the step number. 'Share Capture' is a button on this screen; GitHub is a product name.")
    }

    /// Shown when a capture has bytes but SpoolKid cannot read them. Listening
    /// harder is not the next step — the owner's scale took four sessions of it
    /// and was settled in one trace of the vendor app.
    nonisolated static var unreadableAdvice: String {
        String(localized: "SpoolKid cannot read this scale's weight. More capturing will not change that on its own — the next step is a trace of the manufacturer's own app talking to it, which shows what SpoolKid is missing. Share this capture on GitHub and say so, and you will be sent the procedure.", comment: "Bluetooth Scale explorer: shown when the scale sends data SpoolKid cannot decode. GitHub is a product name.")
    }

    // MARK: - Connection

    @ViewBuilder
    private var connectionSection: some View {
        if let connected = scale.connected {
            Section("Connected") {
                VStack(alignment: .leading, spacing: 2) {
                    Text(connected.name).font(.headline)
                    Text(connected.id.uuidString)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                Button("Disconnect") { scale.disconnect() }
            }
        } else if scale.isReconnecting, let device = scale.device {
            Section {
                HStack(spacing: 10) {
                    ProgressView()
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Waiting for \(device.name)").font(.body)
                        Text("Everything captured so far is kept.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }
                Button("Stop Waiting") { scale.disconnect() }
            } header: {
                Text("Reconnecting")
            } footer: {
                // The honest framing: the app cannot stop a scale powering
                // down, but it can be already attached when it wakes.
                Text("Most kitchen scales power down after a few idle seconds. SpoolKid will reattach on its own — press the scale's button, or put something on it, and the capture continues.")
                    .font(.subheadline)
            }
        } else {
            Section {
                Button(scale.isScanning
                    ? String(localized: "Stop Scanning", comment: "Bluetooth Scale explorer button: stop looking for Bluetooth devices.")
                    : String(localized: "Scan for Scales", comment: "Bluetooth Scale explorer button: start looking for Bluetooth scales.")) {
                    if scale.isScanning { scale.stopScan() } else { scale.startScan() }
                }
                .disabled(scale.availability != .ready || scale.isConnecting)

                // Likely scales first, strongest signal within each band.
                // Nothing is hidden: the device worth finding is the one no
                // rule knows about yet.
                ForEach(rankedDiscoveries, id: \.discovery.id) { row in
                    Button {
                        scale.connect(row.discovery)
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(row.discovery.name).font(.body)
                                if let reason = row.reason {
                                    Label(reason, systemImage: "scalemass")
                                        .font(.subheadline)
                                        .foregroundStyle(.tint)
                                } else if !row.discovery.advertised.isEmpty {
                                    Text(row.discovery.advertised.joined(separator: ", "))
                                        .font(.subheadline)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            Spacer()
                            Text("\(row.discovery.rssi) dBm")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .foregroundStyle(.primary)
                }
            } header: {
                Text("Nearby")
            } footer: {
                // Strongest signal first, because the scale being set up is the
                // one on the bench in front of the user — not the neighbour's.
                Text(scale.isScanning
                     ? String(localized: "Strongest signal first. Put the scale in pairing mode if it has one, and turn it on. SpoolKid subscribes to everything the scale offers as soon as it connects — there is nothing to switch on.", comment: "Bluetooth Scale explorer, footer under the device list while scanning.")
                     : String(localized: "SpoolKid cannot read a weight from a scale yet. This screen finds one and records what it sends, so the format can be worked out.", comment: "Bluetooth Scale explorer, footer under the device list when not scanning."))
                    .font(.subheadline)
            }
        }
    }

    /// First on the screen and deliberately unlike everything under it. A
    /// tester should never have to look for the instruction — it is the one
    /// element on this page that is neither a control nor a number.
    /// Says outright when the exploration is already over. Most testers who
    /// reach this screen have a scale from a family SpoolKid decodes; making
    /// them work through a byte capture to discover that would be a waste of
    /// their bench time.
    @ViewBuilder
    private var recognitionSection: some View {
        Section {
            if let reading = scale.reading {
                VStack(alignment: .leading, spacing: 6) {
                    Label("SpoolKid can read this scale", systemImage: "checkmark.seal.fill")
                        .font(.headline)
                        .foregroundStyle(.green)
                    HStack(alignment: .firstTextBaseline) {
                        Text("\(reading.grams) g")
                            .font(.system(.largeTitle, design: .rounded).weight(.semibold))
                            .monospacedDigit()
                        Text(reading.isSettled
                             ? String(localized: "steady", comment: "Bluetooth Scale explorer, next to the live weight: the reading is not changing.")
                             : String(localized: "still moving", comment: "Bluetooth Scale explorer, next to the live weight: the reading is still changing."))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    Text("Check that against the scale's own display. If they differ, tap Pan Is Empty with nothing on it.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            } else if scale.packetCount > 0 {
                VStack(alignment: .leading, spacing: 6) {
                    Label("Not a scale SpoolKid knows", systemImage: "questionmark.circle")
                        .font(.headline)
                    Text(Self.unreadableAdvice)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
            Button {
                scale.markPanEmpty()
            } label: {
                Label("Pan Is Empty", systemImage: "circle.dashed")
            }
            .disabled(!scale.canSetZero)
        }
    }

    private var stepsSection: some View {
        Section {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "arrow.right.circle.fill")
                    .font(.title2)
                    .foregroundStyle(.tint)
                Text(Self.nextStep(
                    hasDevice: scale.device != nil,
                    isScanning: scale.isScanning,
                    foundAny: !scale.discoveries.isEmpty,
                    knowsZero: scale.knowsZero,
                    canDecode: scale.canDecode,
                    packets: scale.packetCount,
                    marks: scale.markTotal,
                    staysSilent: waitedLongEnough
                ))
                .font(.headline)
            }
            .padding(.vertical, 4)
            .listRowBackground(Color.accentColor.opacity(0.12))
        }
    }

    // MARK: - What the bytes amount to

    /// The answer to "is this the right device, and is anything happening?" —
    /// which is the question a tester actually has in front of a scale, and
    /// the one a hex dump does not answer.
    private var readingSection: some View {
        Section {
            ForEach(scale.digests) { digest in
                VStack(alignment: .leading, spacing: 6) {
                    Text(digest.characteristic)
                        .font(.system(.subheadline, design: .monospaced))
                        .foregroundStyle(.secondary)
                    Text(digest.headline).font(.body)
                    if let latest = digest.latest {
                        HStack(alignment: .firstTextBaseline) {
                            Text("Now")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                            Spacer()
                            Text("\(latest)")
                                .font(.system(.largeTitle, design: .monospaced))
                                .monospacedDigit()
                                .foregroundStyle(.tint)
                        }
                    }
                    ForEach(digest.detail, id: \.self) { line in
                        Text(line)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.vertical, 2)
            }
        } header: {
            Text("What the scale is sending")
        } footer: {
            Text(hasMarks
                 ? String(localized: "Keep going: marks at two or three different weights are what fix the scaling factor.", comment: "Bluetooth Scale explorer, footer under 'What the scale is sending' once a weight was marked.")
                 : String(localized: "Press down on the scale and watch that number. If it moves, it is the reading — now put a known weight on and mark it below. Without at least two marked weights these bytes cannot be turned into grams.", comment: "Bluetooth Scale explorer, footer under 'What the scale is sending' before any weight was marked."))
                .font(.subheadline)
        }
    }

    // MARK: - Known weights

    private var captureSection: some View {
        Section {
            freshnessRow

            // The photograph IS the mark. Nothing typed is attached to it —
            // the owner's third capture proved why: a tester photographs the
            // display and types the number AFTERWARDS, so whatever sat in the
            // field at shutter time belonged to the PREVIOUS weight. Three
            // photographs reading 1254, 1377 and 267 were filed as nothing,
            // 1254 and 1377 (2026-09-08). A number that disagrees with the
            // photograph beside it is worse than no number at all.
            Button {
                markFieldFocused = false
                showingCamera = true
            } label: {
                Label("Photograph the Display", systemImage: "camera.fill")
                    .font(.headline)
            }
            .disabled(!CameraCaptureView.isAvailable)

            let counts = scale.markCounts
            if counts.verified + counts.unverified > 0 {
                Text(Self.markSummary(
                    verified: counts.verified,
                    unverified: counts.unverified,
                    unmatchable: counts.unmatchable
                ))
                .font(.subheadline)
                .foregroundStyle(counts.unmatchable > 0 ? .red : .secondary)
            }
        } header: {
            Text("Mark a weight")
        } footer: {
            Text("Wait for the scale's own display to stop changing, then photograph it. The photograph is the whole record — there is nothing to type.")
                .font(.subheadline)
        }
    }

    /// The keyboard path, for a tester with no camera. Kept apart from the
    /// photograph so a typed figure can never end up attached to a picture of
    /// a different number.
    private var typedMarkSection: some View {
        Section {
            DisclosureGroup("No camera? Type the weight instead") {
                HStack {
                    Text("Scale reads")
                    Spacer()
                    TextField("0", text: $markInput)
                        .keyboardType(.decimalPad)
                        .multilineTextAlignment(.trailing)
                        .focused($markFieldFocused)
                    Text("g").foregroundStyle(.secondary)
                }
                Button("Mark Without a Photo") {
                    commitMark(photo: nil)
                }
                .disabled(SpoolWeightMath.parseWeight(markInput) == nil)
            }
        } footer: {
            Text("A typed weight is a claim; a photograph is evidence. Typed marks are filed as UNVERIFIED.")
                .font(.subheadline)
        }
    }

    /// Live, and the reason the capture succeeds or fails. Wrapped in a
    /// TimelineView because when the scale goes quiet there is no packet to
    /// redraw the row — and a silence that does not visibly grow is a silence
    /// nobody notices.
    private var freshnessRow: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let since = scale.lastReadingAt.map { context.date.timeIntervalSince($0) }
            let spread = BLETranscript.principalStream(of: scale.log)?.spreadFraction(
                around: context.date, in: scale.log, window: BLETranscript.matchableWindow
            )
            let ready = (since ?? .greatestFiniteMagnitude) <= BLETranscript.matchableWindow
                && (spread ?? 0) <= BLEStreamDigest.steadyFraction
            HStack(spacing: 8) {
                Image(systemName: ready ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                Text(freshnessText(since: since, spread: spread))
            }
            .font(.body)
            .foregroundStyle(ready ? Color.green : Color.red)
        }
    }

    private func freshnessText(since: TimeInterval?, spread: Double?) -> String {
        guard let since else {
            return String(localized: "The scale has sent nothing yet — a mark now matches nothing.", comment: "Bluetooth Scale explorer, live status above the Photograph button.")
        }
        guard since <= BLETranscript.matchableWindow else {
            return String(localized: "Silent for \(Int(since.rounded()))s — wait for it to talk before marking.", comment: "Bluetooth Scale explorer, live status above the Photograph button. %lld is how many seconds the scale has been silent; s is the unit for seconds.")
        }
        // Near a packet is not enough. Both of the owner's close marks were
        // taken while the load was still being set down, and a reading in
        // motion pairs with nothing.
        if let spread, spread > BLEStreamDigest.steadyFraction {
            return String(localized: "Reading is still moving — wait for it to settle.", comment: "Bluetooth Scale explorer, live status above the Photograph button.")
        }
        return String(localized: "Steady and talking — mark now.", comment: "Bluetooth Scale explorer, live status above the Photograph button.")
    }

    // MARK: - Services

    /// Collapsed by default. SpoolKid subscribes to everything on connect, so
    /// these switches exist only to turn a chatty characteristic back off —
    /// which is a rare thing to want and a bad thing to lead with.
    private var advancedSection: some View {
        Section {
            DisclosureGroup("Services and subscriptions") {
                if scale.profile.isEmpty {
                    Text("Discovering services…")
                        .font(.body)
                        .foregroundStyle(.secondary)
                }
                ForEach(scale.profile) { service in
                    VStack(alignment: .leading, spacing: 6) {
                        Text(service.uuid).font(.headline)
                        ForEach(service.characteristics) { characteristic in
                            characteristicRow(characteristic)
                        }
                    }
                    .padding(.vertical, 2)
                }
            }
        } footer: {
            // Said explicitly because the opposite used to be true: every
            // reconnect re-subscribed to everything, so a tester switching
            // one off watched it come back on seconds later (owner,
            // 2026-09-08).
            Text(scale.hasOptOuts
                 ? String(localized: "Switched-off characteristics stay off, including after the scale hangs up and reconnects.", comment: "Bluetooth Scale explorer, footer under Services and subscriptions when some were switched off. A characteristic is a Bluetooth data channel.")
                 : String(localized: "SpoolKid subscribes to everything on connect. Switch one off to silence it — the choice survives every reconnect.", comment: "Bluetooth Scale explorer, footer under Services and subscriptions."))
                .font(.subheadline)
        }
    }

    /// Asking, rather than only listening. Four captures established that this
    /// scale's stream does not carry the displayed weight; the remaining
    /// hypothesis is that it answers a request, and that cannot be tested
    /// without a way to send one.
    private var commandSection: some View {
        Section {
            DisclosureGroup("Send bytes to the scale") {
                Picker("To", selection: $commandTarget) {
                    Text("Choose…").tag("")
                    ForEach(writableCharacteristics, id: \.self) { uuid in
                        Text(String(uuid.prefix(8))).tag(uuid)
                    }
                }
                HStack {
                    Text("Hex")
                    Spacer()
                    TextField("A6 04 00", text: $commandText)
                        .font(.system(.body, design: .monospaced))
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.characters)
                        .multilineTextAlignment(.trailing)
                }
                Toggle("Add header, checksum and trailer", isOn: $addFraming)
                if let preview = commandBytes {
                    Text(BLETranscript.hex(preview))
                        .font(.system(.subheadline, design: .monospaced))
                        .foregroundStyle(.secondary)
                }
                Button("Send") {
                    if let bytes = commandBytes, !commandTarget.isEmpty {
                        scale.write(bytes, characteristicUUID: commandTarget)
                    }
                }
                .disabled(commandBytes == nil || commandTarget.isEmpty || scale.connected == nil)
            }
        } footer: {
            Text("This scale frames its own messages as A6 … 6A and A7 … 7A, with the second-to-last byte the sum of everything between. The toggle wraps what you type the same way. Whether it answers a request at all is the open question — everything sent and everything that comes back lands in the capture.")
                .font(.subheadline)
        }
    }

    private var writableCharacteristics: [String] {
        scale.profile.flatMap(\.characteristics).filter(\.canWrite).map(\.uuid)
    }

    /// What pressing Send would actually transmit, shown before it is pressed.
    private var commandBytes: Data? {
        guard let payload = BLECommand.parse(commandText) else { return nil }
        guard addFraming else { return payload }
        return BLECommand.framed(payload: payload, header: 0xA6, trailer: 0x6A)
    }

    private func characteristicRow(_ characteristic: BLECharacteristicProfile) -> some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text(characteristic.uuid).font(.subheadline)
                Text(characteristic.properties)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if characteristic.canRead {
                Button("Read") { scale.read(characteristicUUID: characteristic.uuid) }
                    .buttonStyle(.bordered)
                    .font(.subheadline)
            }
            if characteristic.canNotify {
                Toggle("", isOn: Binding(
                    get: { characteristic.isNotifying },
                    set: { scale.setNotifying($0, characteristicUUID: characteristic.uuid) }
                ))
                .labelsHidden()
            }
        }
    }

    // MARK: - Capture

    private var logSection: some View {
        Section {
            if scale.log.isEmpty {
                Text("Nothing captured yet.")
                    .font(.body)
                    .foregroundStyle(.secondary)
            } else {
                Button {
                    packageAndShare()
                } label: {
                    Label("Share Capture", systemImage: "square.and.arrow.up")
                }
                if let bundleError {
                    Text(bundleError)
                        .font(.body)
                        .foregroundStyle(.red)
                }
                Button("Clear Capture", role: .destructive) { scale.clearLog() }

                // Behind a disclosure: the hex is what gets shared and worked
                // out elsewhere, not what a tester reads at the bench.
                DisclosureGroup("Raw packets", isExpanded: $showingRaw) {
                    ForEach(recentEntries) { entry in
                        entryRow(entry)
                    }
                }
            }
        } header: {
            Text("Capture (\(scale.log.count))")
        } footer: {
            if scale.log.count >= BLEScaleService.logCapacity {
                Text("Holding the most recent \(BLEScaleService.logCapacity) entries; older ones have been dropped.")
                    .font(.subheadline)
            }
        }
    }

    @ViewBuilder
    private func entryRow(_ entry: BLELogEntry) -> some View {
        switch entry.content {
        case .packet(let characteristic, let data):
            VStack(alignment: .leading, spacing: 2) {
                Text(BLETranscript.hex(data))
                    .font(.system(.subheadline, design: .monospaced))
                Text("\(characteristic) · \(data.count) B · |\(BLETranscript.ascii(data))|")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        case .mark(let grams, let photo):
            let principal = BLETranscript.principalStream(of: scale.log)
            let gap = BLETranscript.nearestPacketGap(
                to: entry.at, in: scale.log, on: principal?.characteristic
            )
            let spread = principal?.spreadFraction(
                around: entry.at, in: scale.log, window: BLETranscript.matchableWindow
            )
            let settled = BLETranscript.settledWeight(before: entry.at, in: scale.log)
            let matchable = settled != nil
                || ((gap ?? .greatestFiniteMagnitude) <= BLETranscript.matchableWindow
                    && (spread ?? 0) <= BLEStreamDigest.steadyFraction)
            HStack(spacing: 6) {
                Image(systemName: photo == nil ? "square.and.pencil" : "camera.fill")
                Text(grams.map { String(localized: "Display read \(SpoolWeightMath.formatWeight($0)) g", comment: "Bluetooth Scale explorer, a row in the capture log. %@ is the weight the tester typed, in grams.") }
                    ?? String(localized: "Display photographed", comment: "Bluetooth Scale explorer, a row in the capture log: the tester photographed the scale's display."))
                if !matchable {
                    Text("no reading to match")
                        .font(.subheadline)
                        .foregroundStyle(.red)
                }
            }
            .font(.body)
            .foregroundStyle(.tint)
        case .decoded(let grams):
            // Green, not tinted: this is SpoolKid's own reading, and it must
            // not look like the tester's. Where they disagree, that disagreement
            // is the most valuable line in the capture.
            HStack(spacing: 6) {
                Image(systemName: "checkmark.seal.fill")
                Text("SpoolKid reads \(grams) g")
            }
            .font(.body)
            .foregroundStyle(.green)
        case .panEmpty:
            HStack(spacing: 6) {
                Image(systemName: "circle.dashed")
                Text("Pan empty — this is the scale's zero")
            }
            .font(.body)
            .foregroundStyle(.tint)
        case .note(let text):
            Text(text)
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
    }
}
