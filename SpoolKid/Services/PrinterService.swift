//
//  PrinterService.swift
//  SpoolKid
//
//  Purpose: The one connection to the printer: live toolhead state, and writes
//  that report success only once the printer's own state shows them. One shared
//  instance from `ContentView`.
//

//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

import Combine
import Foundation
import Observation
import UIKit
import os.log

enum PrinterConnection: Equatable {
    case notConfigured
    case connecting
    /// The printer answered and wants a sign-in.
    case needsSignIn
    case online
    case offline(String)
}

/// How a toolhead write ended. Only `.confirmed` means the printer shows it.
enum ToolheadWriteOutcome: Equatable {
    case confirmed
    case notConfirmed
    case failed(String)

    var message: String? {
        switch self {
        case .confirmed: nil
        case .notConfirmed: String(localized: "The printer accepted this but does not show it. Check the toolhead.", comment: "Printer tab error after changing a toolhead: the printer said OK but its state did not change.")
        case .failed(let reason): reason
        }
    }
}

/// How an ACE or feed action ended. Only `.done` means the printer's own state
/// shows it; its reply to the command never decides.
enum PrinterActionOutcome: Equatable {
    case done
    /// The user's Stop ended it before it finished: neither done nor an error.
    case stopped
    case notConfirmed(String)
    case failed(String)

    var message: String? {
        switch self {
        case .done, .stopped: nil
        case .notConfirmed(let text), .failed(let text): text
        }
    }
}

/// The numbers a printer pushes all the time: print progress and temperatures
/// four times a second, a drying ACE's climate every few seconds. Observed
/// apart from `PrinterService`: every screen that uses the printer observes
/// the service, and a redraw makes an open menu fade out and in. SwiftUI
/// tracks who reads these, so only a view showing them redraws.
@MainActor
@Observable
final class PrinterTelemetry {
    fileprivate(set) var status = PrinterLiveStatus()
    fileprivate(set) var ace = AceStatus(units: [])
}

@MainActor
final class PrinterService: ObservableObject {
    @Published private(set) var connection: PrinterConnection = .notConfigured
    @Published private(set) var toolheads: [ToolheadState] = []
    @Published private(set) var activity: PrinterActivity = .idle
    @Published private(set) var capabilities: PrinterCapabilities?
    /// What became of the app's assignments, by toolhead index.
    @Published private(set) var notes: [Int: ToolheadNote] = [:]
    /// The Spoolman the printer itself uses, when it has one.
    @Published private(set) var spoolmanServer: String?
    /// The tag store the printer's SpoolLink reads (`PrinterTagStoreMatch`).
    @Published private(set) var spoolLinkTagStore: TagStore?
    /// The FilaMan server FilaMan's Moonraker component reports to, when the
    /// printer runs it. Only `[filaman] server` is read, never its `api_key`.
    @Published private(set) var filamanServer: String?
    /// The SpoolKid RFID Writer plugin, as the printer reports it.
    @Published private(set) var tagPlugin: PrinterTagPlugin = .notInstalled
    private let telemetry = PrinterTelemetry()
    /// Extruder temperatures, the active toolhead and the running print.
    /// Redraws only the views that read it (`PrinterTelemetry`).
    private(set) var live: PrinterLiveStatus {
        get { telemetry.status }
        set { telemetry.status = newValue }
    }
    /// The printing file's slicer estimate and G-code byte range; nil until read.
    @Published private(set) var printFile: PrintFileInfo?
    /// The file whose metadata was asked for in this print, so it is asked once.
    private var metadataAskedFor: String?
    /// The ACE units with their readings. Redraws only the views that read it
    /// (`PrinterTelemetry`).
    private(set) var ace: AceStatus {
        get { telemetry.ace }
        set { telemetry.ace = newValue }
    }
    /// The pictures the camera card offers, read at connect (`PrinterCamera.list`).
    @Published private(set) var cameras: [PrinterCamera] = []
    /// One picture per source, made when first asked for and kept, so a
    /// source shown again starts from its last picture; all stop whenever
    /// the connection goes.
    private var cameraFeeds: [String: CameraFeed] = [:]
    private let makeCameraFeed: @MainActor () -> CameraFeed
    @Published private(set) var feed: [Int: FeedChannel] = [:]
    /// The printer's console, newest last, at most `Self.consoleLimit` lines.
    /// Not `@Published`: only action code reads it, and a line per print
    /// message would redraw the whole tab.
    private(set) var console: [PrinterConsoleLine] = []
    /// Toolheads with a Load or Unload in flight. Those run `AUTO_FEEDING`,
    /// which holds Klipper's G-code queue, so a Stop would wait behind them.
    @Published private(set) var runningFeed: Set<Int> = []
    /// Bays with an Eject in flight. `ACEK_EJECT` returns at once and holds
    /// no queue, so a Stop still works during one.
    @Published private(set) var ejecting: Set<EjectingBay> = []

    struct EjectingBay: Hashable {
        let unit: String
        let lane: Int
        let toolhead: Int?
    }
    /// The waiter of each Eject in flight, so a Stop can end it.
    private var ejectWaiters: [EjectingBay: UUID] = [:]
    /// ACE units (their objects) with a dryer change in flight.
    @Published private(set) var dryerBusy: Set<String> = []
    /// ACE units (their objects) whose dryer command waits in Klipper's queue:
    /// the printer is busy (bed leveling at a print's start held it 3.5 min)
    /// and runs it when it is free. Set after `queuedNoteDelay` without a reply.
    @Published private(set) var dryerQueued: Set<String> = []
    /// The batch Load or Unload in flight, or ended and shown until dismissed.
    @Published private(set) var batch: FeedBatchRun?
    /// A batch the app started lost its connection before its STOP went out;
    /// the STOP is sent on the next connect.
    private var pendingBatchStop = false
    /// Keeps the screen on while a batch runs: the app sends every step itself.
    var keepAwake: (Bool) -> Void = { UIApplication.shared.isIdleTimerDisabled = $0 }

    func beginFeed(_ toolhead: Int) { runningFeed.insert(toolhead) }
    func endFeed(_ toolhead: Int) { runningFeed.remove(toolhead) }
    func setBatchCurrent(_ toolhead: Int) { batch?.current = toolhead }
    func markBatchFinished(_ toolhead: Int) { batch?.finished.insert(toolhead) }

    private var batchRunning: Bool { batch != nil && batch?.outcome == nil }

    /// Tag reads and writes in flight; a switch would abandon them. Published
    /// so a view observing the service redraws when one starts or ends.
    @Published private var tagCallsInFlight = 0

    /// True while any operation would be abandoned by a switch.
    var isBusy: Bool {
        batchRunning || !runningFeed.isEmpty || !ejecting.isEmpty || !dryerBusy.isEmpty || tagCallsInFlight > 0 || klipperWriting
    }

    /// The saved printer this service talks to; nil when none is set up. This is the
    /// build-time copy: a rename or an ACE change is not reflected here. Views read
    /// `PrinterRegistry.selected` for the name and the ACE settings.
    let printer: SavedPrinter?
    /// What the printer is: the saved model until it connects, then what its
    /// own object list says (`KlipperObjects.model`).
    private(set) var model: PrinterModel
    /// Told the model each time a connect finds it; the registry saves a change.
    var onModelDetected: ((PrinterModel) -> Void)?
    var profile: PrinterProfile { model.profile }
    /// Tools, units and gates of a Klipper printer that isn't a U1; empty on one.
    @Published private(set) var klipper = KlipperState()
    /// The spool Moonraker books usage to, on a Klipper printer that isn't a U1.
    @Published private(set) var activeSpoolID: Int?
    /// An Assign or Clear on a Klipper printer is being sent or read back.
    @Published var klipperWriting = false

    /// Read from the object list on a Klipper printer, fixed on a U1.
    private(set) var extruderCount: Int
    /// Where the AFC lanes of a Klipper printer belong; read when it connects.
    private var lanePlaces: [String: AfcLanePlace] = [:]
    private var chamberSensor: String?

    nonisolated static var busyMessage: String {
        String(localized: "The printer is busy with a print.", comment: "Printer error: a toolhead can't be changed while a print runs.")
    }

    private static var lostConnectionMessage: String {
        String(localized: "Lost the connection to the printer.", comment: "Printer tab error: the connection to the printer dropped.")
    }

    private struct ActionWaiter {
        /// How long a failure waits before it settles, so the console line
        /// that says why can arrive first.
        let failureGrace: Duration
        let evaluate: () -> PrinterActionOutcome?
        let cleanup: () -> Void
        let timer: Task<Void, Never>
        let continuation: CheckedContinuation<PrinterActionOutcome, Never>
    }

    /// Actions waiting for the printer's state to show their result. An entry
    /// leaves through `settle` only, so each is resumed once.
    private var waiters: [UUID: ActionWaiter] = [:]
    /// Waiters whose command the printer has answered (it ran).
    private var replied: Set<UUID> = []
    /// How long a dryer command may go unanswered before it counts as queued.
    private static let queuedNoteDelay: Duration = .seconds(2)
    /// Waiters whose failure is waiting out its grace.
    private var graceWaiting: Set<UUID> = []
    private let sleep: (Duration) async -> Void

    private(set) var transport: PrinterTransport?
    /// Set by `close()`: this service was replaced or its printer removed, so
    /// nothing it has in flight may write credentials or go online.
    private var isClosed = false
    /// Counts connect attempts; an attempt that finds it changed was superseded.
    private var connectGeneration = 0
    private struct Superseded: Error {}
    private var status: [String: [String: Any]] = [:]
    /// The printer's object list from connect, which says whether the plugin is there.
    private var objects: [String] = []
    private var watch = ToolheadAssignmentWatch(address: "")
    private let makeTransport: @MainActor (URL) -> PrinterTransport
    private let fetchText: (URL, [String: String]) async -> String?
    /// A POST's HTTP status, nil when nothing answered.
    private let post: (URL, [String: String]) async -> Int?
    /// The base the socket connected on; HTTP calls go to the same place.
    private var base: String?
    private let readCredentials: () -> String?
    private let writeCredentials: (String?) -> Bool
    private let pause: () async -> Void
    private let defaults: UserDefaults
    private let logger = Logger(subsystem: "com.spoolkid", category: "PrinterService")

    private static let consoleLimit = 50
    private static let subscribed = ["print_task_config", "filament_detect", "print_stats", "virtual_sdcard"]

    init(
        printer: SavedPrinter? = nil,
        defaults: UserDefaults = .standard,
        makeTransport: @escaping @MainActor (URL) -> PrinterTransport = { MoonrakerSocket(url: $0) },
        fetchText: @escaping (URL, [String: String]) async -> String? = PrinterService.fetchTextOverHTTP,
        post: @escaping (URL, [String: String]) async -> Int? = PrinterService.postOverHTTP,
        readCredentials: (() -> String?)? = nil,
        writeCredentials: ((String?) -> Bool)? = nil,
        pause: @escaping () async -> Void = { try? await Task.sleep(for: .milliseconds(300)) },
        sleep: @escaping (Duration) async -> Void = { try? await Task.sleep(for: $0) },
        makeCameraFeed: @escaping @MainActor () -> CameraFeed = { CameraFeed() }
    ) {
        self.makeCameraFeed = makeCameraFeed
        // Nil printer: no account, so nothing is read and nothing is written.
        let account = printer.map { KeychainStore.printerCredentialsAccount(for: $0.id) }
        self.printer = printer
        let model = printer?.model ?? .snapmakerU1
        self.model = model
        extruderCount = model.profile.toolheadCount
        chamberSensor = model.profile.chamberSensor
        self.defaults = defaults
        self.makeTransport = makeTransport
        self.fetchText = fetchText
        self.post = post
        self.readCredentials = readCredentials ?? { account.flatMap { KeychainStore.read(account: $0) } }
        self.writeCredentials = writeCredentials ?? { json in
            guard let account else { return false }
            return json.map { KeychainStore.save($0, account: account) } ?? KeychainStore.delete(account: account)
        }
        self.pause = pause
        self.sleep = sleep
        if !address.isEmpty { connection = .connecting }
    }

    var address: String { printer?.address ?? "" }

    /// The web server first, where the extended firmware and Bespok3D serve
    /// Moonraker, then Moonraker's own port, which stock uses. A typed port is
    /// used as it is.
    nonisolated static func candidateBases(for typed: String) -> [String] {
        guard case .success(let address) = ServerAddress.parse(typed),
              let components = URLComponents(string: address.text) else { return [] }
        if components.port != nil { return [address.text] }
        return [address.text, "\(address.text):7125"]
    }

    nonisolated static func socketURL(base: String) -> URL? {
        guard var components = URLComponents(string: base) else { return nil }
        components.scheme = components.scheme == "https" ? "wss" : "ws"
        components.path = "/websocket"
        return components.url
    }

    /// A spool id means something only to the Spoolman that issued it.
    nonisolated static func sharesSpoolman(printerServer: String?, connectionTarget: String) -> Bool {
        guard let printerServer, let separator = connectionTarget.firstIndex(of: "|") else { return false }
        return connectionTarget[connectionTarget.index(after: separator)...] == ServerAddress.identity(of: printerServer)
    }

    func usageRoute(connectionTarget: String) -> PrinterUsageRoute? {
        PrinterUsageRoute.route(connectionTarget: connectionTarget, spoolmanServer: spoolmanServer, filamanServer: filamanServer)
    }

    func connect() async {
        disconnect()
        guard !isClosed else { return }
        connectGeneration += 1
        let generation = connectGeneration
        let bases = Self.candidateBases(for: address)
        guard !bases.isEmpty else {
            connection = .notConfigured
            return
        }
        connection = .connecting
        for base in bases {
            guard let url = Self.socketURL(base: base) else { continue }
            let candidate = makeTransport(url)
            do {
                try await start(on: candidate, base: base, generation: generation)
                return
            } catch is Superseded {
                candidate.close()
                return
            } catch MoonrakerError.unauthorized {
                candidate.close()
                guard generation == connectGeneration else { return }
                connection = .needsSignIn
                return
            } catch {
                candidate.close()
                guard generation == connectGeneration else { return }
                logger.warning("Printer connection failed at \(base, privacy: .public): \(error.localizedDescription, privacy: .public)")
            }
        }
        guard generation == connectGeneration else { return }
        connection = .offline(String(localized: "Can't reach the printer at \(address).", comment: "Printer tab error: the connection failed. %@ is the printer's address as the user typed it."))
    }

    /// Ends this service for good: the registry replaced it, or its printer was
    /// removed. In-flight connects and sign-ins stop at their next step.
    func close() {
        isClosed = true
        connectGeneration += 1
        disconnect()
    }

    /// Credential writes go through here so a closed service never writes.
    private func saveCredentials(_ json: String?) -> Bool {
        guard !isClosed else { return false }
        return writeCredentials(json)
    }

    func disconnect() {
        stopCameras()
        settleAll(.notConfirmed(Self.lostConnectionMessage))
        transport?.onClosed = nil
        transport?.onNotification = nil
        transport?.close()
        transport = nil
        objects = []
        tagPlugin = .notInstalled
        live = PrinterLiveStatus()
        ace = AceStatus(units: [])
        feed = [:]
        console = []
        clearEstimate()
    }

    // MARK: - Sign-in

    private var credentials: PrinterCredentials? {
        PrinterCredentials.decode(readCredentials(), address: address)
    }

    var isSignedIn: Bool { credentials != nil }

    /// Nil on success, else what to tell the user. The password goes to the
    /// printer once and is not kept; it holds the tokens instead.
    func signIn(username: String, password: String) async -> String? {
        for base in Self.candidateBases(for: address) {
            guard let url = Self.socketURL(base: base) else { continue }
            let candidate = makeTransport(url)
            defer { candidate.close() }
            do {
                let reply = try await candidate.call("access.login", params: ["username": username, "password": password])
                let fields = reply.value as? [String: Any]
                guard let token = fields?["token"] as? String else { return String(localized: "The printer did not sign you in.", comment: "Printer sign-in error: the printer's reply held no sign-in token.") }
                let signedIn = PrinterCredentials(
                    address: address, token: token, refreshToken: fields?["refresh_token"] as? String
                )
                guard saveCredentials(signedIn.encoded) else { return String(localized: "Couldn't save the sign-in on this phone.", comment: "Printer sign-in error: the Keychain refused to store the sign-in.") }
                await connect()
                return connection == .online ? nil : String(localized: "The printer did not accept the sign-in.", comment: "Printer sign-in error: the printer accepted the password but then refused the connection.")
            } catch MoonrakerError.unauthorized(let reason) {
                return reason
            } catch {
                continue
            }
        }
        return String(localized: "Can't reach the printer at \(address).", comment: "Printer tab error: the connection failed. %@ is the printer's address as the user typed it.")
    }

    func signIn(apiKey: String) async -> String? {
        let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard saveCredentials(PrinterCredentials(address: address, apiKey: key).encoded) else {
            return String(localized: "Couldn't save the key on this phone.", comment: "Printer sign-in error: the Keychain refused to store the API key.")
        }
        await connect()
        if connection == .online { return nil }
        // A refused key must not stay behind to fail every later connect.
        _ = saveCredentials(nil)
        return connection == .needsSignIn
            ? String(localized: "The printer refused this key.", comment: "Printer sign-in error: the API key was wrong.")
            : String(localized: "Can't reach the printer at \(address).", comment: "Printer tab error: the connection failed. %@ is the printer's address as the user typed it.")
    }

    func signOut() async {
        _ = saveCredentials(nil)
        await connect()
    }

    /// Identifies with what is stored. An expired token is refreshed once on
    /// the same socket: a failed identify leaves the connection unidentified.
    private func identify(on candidate: PrinterTransport) async throws {
        let fixed: [String: Any] = [
            "client_name": "SpoolKid", "version": Bundle.main.appVersion ?? "0",
            "type": "mobile", "url": "https://github.com/marko-p/SpoolKid"
        ]
        var stored = credentials
        func params() -> [String: Any] {
            fixed.merging(stored?.identifyFields ?? [:]) { _, new in new }
        }
        do {
            _ = try await candidate.call("server.connection.identify", params: params())
        } catch MoonrakerError.unauthorized(let reason) {
            guard let refreshToken = stored?.refreshToken else { throw MoonrakerError.unauthorized(reason) }
            let reply = try await candidate.call("access.refresh_jwt", params: ["refresh_token": refreshToken])
            guard let token = (reply.value as? [String: Any])?["token"] as? String else {
                throw MoonrakerError.unauthorized(reason)
            }
            stored?.token = token
            guard !isClosed else { throw Superseded() }
            _ = saveCredentials(stored?.encoded)
            _ = try await candidate.call("server.connection.identify", params: params())
        }
    }

    private func start(on candidate: PrinterTransport, base: String, generation: Int) async throws {
        try await identify(on: candidate)
        let info = try await candidate.call("printer.info", params: [:]).value as? [String: Any]
        let listed = try await candidate.call("printer.objects.list", params: [:]).value as? [String: Any]
        let config = try? await candidate.call("server.config", params: [:]).value as? [String: Any]
        let objects = listed?["objects"] as? [String] ?? []
        let configFiles = (config?["files"] as? [[String: Any]] ?? []).compactMap { $0["filename"] as? String }
        let webcamList = try? await candidate.call("server.webcams.list", params: [:]).value as? [String: Any]
        let webcams = webcamList?["webcams"] as? [[String: Any]] ?? []
        let stack = PrinterStack.detect(
            softwareVersion: info?["software_version"] as? String ?? "", objects: objects, configFiles: configFiles
        )
        let sections = config?["config"] as? [String: Any]
        let spoolman = KlipperObjects.spoolmanServer((sections?["spoolman"] as? [String: Any])?["server"] as? String, base: base)
        let filaman = (sections?["filaman"] as? [String: Any])?["server"] as? String

        let detected = KlipperObjects.model(objects: objects, state: info?["state"] as? String)
        let model = detected ?? self.model
        let extruders = model == .klipper ? KlipperObjects.extruderCount(objects) : model.profile.toolheadCount
        let chamber = model == .klipper ? KlipperObjects.chamberSensor(objects) : model.profile.chamberSensor

        var readerMode = PrinterReaderMode.unknown
        if stack == .extendedFirmware, let url = URL(string: "\(base)/server/files/config/extended/extended2.cfg"),
           let text = await fetchText(url, credentials?.httpHeaders ?? [:]) {
            readerMode = PrinterReaderMode.parse(extendedConfig: text)
        }

        let watched = Self.subscribed + (objects.contains(PrinterTagPlugin.objectName) ? [PrinterTagPlugin.objectName] : [])
        var subscription = Dictionary(uniqueKeysWithValues: watched.map { ($0, NSNull() as Any) })
        let liveObjects = PrinterLiveStatus.liveSubscription(toolheadCount: extruders, chamberSensor: chamber, available: objects)
        subscription.merge(liveObjects.mapValues { $0 as Any }) { _, new in new }
        for object in AceStatus.subscription(objects: objects) + FeedChannels.objects.filter(objects.contains) {
            subscription[object] = NSNull()
        }
        if model == .klipper { subscription.merge(KlipperState.subscription(objects: objects)) { _, new in new } }
        if stack == .bespok3d {
            for macro in toolMacros where objects.contains(macro) { subscription[macro] = NSNull() }
        }
        var places: [String: AfcLanePlace] = [:]
        if model == .klipper, !AfcLanes.objects(objects).isEmpty {
            // Once per connection: the whole configuration can be 100 KB.
            let answer = try? await candidate.call("printer.objects.query", params: ["objects": ["configfile": ["config"]]]).value as? [String: Any]
            let file = (answer?["status"] as? [String: Any])?["configfile"] as? [String: Any]
            places = AfcLanes.places(config: file?["config"] as? [String: Any] ?? [:])
        }
        let reply = try await candidate.call("printer.objects.subscribe", params: ["objects": subscription])
        // The status first, so a printer that has no `[spoolman]` still connects.
        let activeSpool = model == .klipper && spoolman != nil
            ? try? await candidate.call("server.spoolman.get_spool_id", params: [:]).value as? [String: Any] : nil
        guard generation == connectGeneration else { throw Superseded() }
        self.objects = objects
        self.model = model
        extruderCount = extruders
        lanePlaces = places
        chamberSensor = chamber
        status = [:]
        live = PrinterLiveStatus()
        metadataAskedFor = nil
        printFile = nil
        self.base = base
        watch = printer.map { .load(printerID: $0.id, address: $0.address, defaults: defaults) } ?? ToolheadAssignmentWatch(address: "")
        klipper = KlipperState()
        activeSpoolID = activeSpool?["spool_id"] as? Int
        merge((reply.value as? [String: Any])?["status"] as? [String: Any] ?? [:])

        candidate.onNotification = { [weak self] method, params in
            if method == "notify_gcode_response", let line = params.first as? String {
                self?.record(consoleLine: line)
                return
            }
            if method == "notify_active_spool_set", self?.model == .klipper {
                self?.activeSpoolID = (params.first as? [String: Any])?["spool_id"] as? Int
                return
            }
            guard method == "notify_status_update", let update = params.first as? [String: Any] else { return }
            self?.merge(update)
        }
        candidate.onClosed = { [weak self] in
            guard let self else { return }
            self.settleAll(.notConfirmed(Self.lostConnectionMessage))
            self.stopCameras()
            self.transport = nil
            self.live = PrinterLiveStatus()
            self.ace = AceStatus(units: [])
            self.feed = [:]
            self.console = []
            self.clearEstimate()
            self.connection = .offline(Self.lostConnectionMessage)
        }
        transport = candidate
        spoolmanServer = spoolman
        spoolLinkTagStore = PrinterTagStoreMatch.printerStore(stack: stack, spoollink: sections?["spoollink"] as? [String: Any])
        filamanServer = filaman
        // The stacks and what they can do are the U1's.
        capabilities = model == .klipper ? nil : .of(stack, readerMode: readerMode, hasSpoolman: spoolman != nil,
                           toolsHoldSpoolID: toolMacros.allSatisfy { status[$0]?["spool_id"] != nil })
        cameras = PrinterCamera.list(webcams: webcams, stack: stack, hasBuiltIn: model != .klipper)
        connection = .online
        if let detected { onModelDetected?(detected) }
        if pendingBatchStop {
            pendingBatchStop = await send(PrinterCommands.batchStop) != nil
        }
    }

    /// Moonraker pushes only the fields that changed.
    private func merge(_ update: [String: Any]) {
        for (object, fields) in update {
            guard let fields = fields as? [String: Any] else { continue }
            status[object, default: [:]].merge(fields) { _, new in new }
        }
        // Assigned only on a change: a print pushes progress constantly, and
        // every assignment redraws the tab.
        let parsed = (0..<profile.toolheadCount).compactMap { ToolheadState.parse(index: $0, status: status) }
        if parsed != toolheads { toolheads = parsed }
        let current = PrinterActivity.parse(status: status)
        if current != activity { activity = current }
        let plugin = PrinterTagPlugin.parse(objects: objects, status: status[PrinterTagPlugin.objectName])
        if plugin != tagPlugin { tagPlugin = plugin }
        let liveNow = PrinterLiveStatus.parse(status: status, toolheadCount: extruderCount, chamberSensor: chamberSensor)
            .carryingOutcome(from: live)
        if liveNow != live { live = liveNow }
        syncEstimate()
        let aceNow = AceStatus.parse(status: status)
        if aceNow != ace { ace = aceNow }
        let feedNow = FeedChannels.resolve(FeedChannels.parse(status: status, toolheadCount: profile.toolheadCount), ace: aceNow)
        if feedNow != feed { feed = feedNow }
        if model == .klipper {
            let klipperNow = KlipperState.parse(status: status, objects: objects, lanePlaces: lanePlaces)
            if klipperNow != klipper { klipper = klipperNow }
        }
        refreshNotes()
        for (id, waiter) in waiters {
            guard let outcome = waiter.evaluate() else { continue }
            if case .failed = outcome, waiter.failureGrace > .zero {
                settleAfterGrace(id, waiter, failure: outcome)
            } else {
                settle(id, outcome)
            }
        }
    }

    /// Reads the file's estimate and G-code byte range once per printing file. Both
    /// clear when the job ends or the file changes; a failed read stays nil
    /// rather than being asked again.
    private func syncEstimate() {
        guard let filename = live.job?.filename, let base else {
            if metadataAskedFor != nil { clearEstimate() }
            return
        }
        guard filename != metadataAskedFor else { return }
        metadataAskedFor = filename
        printFile = nil
        guard let url = Self.metadataURL(base: base, filename: filename) else { return }
        Task { [weak self] in
            guard let self else { return }
            let text = await self.fetchText(url, self.credentials?.httpHeaders ?? [:])
            // A reply for a file that is no longer printing is dropped.
            guard self.metadataAskedFor == filename else { return }
            self.printFile = text.flatMap(PrintTimeEstimate.parseFileInfo(metadataJSON:))
        }
    }

    /// Forgets the estimate and the file it was read for; a reply still in
    /// flight then finds no matching file and is dropped.
    private func clearEstimate() {
        metadataAskedFor = nil
        printFile = nil
    }

    /// `/server/files/metadata` for one file; the name is percent-encoded as a query value.
    nonisolated static func metadataURL(base: String, filename: String) -> URL? {
        guard var components = URLComponents(string: "\(base)/server/files/metadata") else { return nil }
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))
        guard let encoded = filename.addingPercentEncoding(withAllowedCharacters: allowed) else { return nil }
        components.percentEncodedQueryItems = [URLQueryItem(name: "filename", value: encoded)]
        return components.url
    }

    /// Settles a failure once its grace has passed, judged again then so the
    /// console line that arrived meanwhile is the one reported.
    private func settleAfterGrace(_ id: UUID, _ waiter: ActionWaiter, failure: PrinterActionOutcome) {
        guard graceWaiting.insert(id).inserted else { return }
        Task { [weak self] in
            guard let self else { return }
            await self.sleep(waiter.failureGrace)
            self.graceWaiting.remove(id)
            if let latest = waiter.evaluate(), case .failed = latest {
                self.settle(id, latest)
            } else {
                self.settle(id, failure)
            }
        }
    }

    private func settle(_ id: UUID, _ outcome: PrinterActionOutcome) {
        replied.remove(id)
        guard let waiter = waiters.removeValue(forKey: id) else { return }
        waiter.timer.cancel()
        waiter.cleanup()
        waiter.continuation.resume(returning: outcome)
    }

    private func settleAll(_ outcome: PrinterActionOutcome) {
        for id in Array(waiters.keys) { settle(id, outcome) }
    }

    /// Sends `gcode` and waits until `evaluate`, run on every state update,
    /// gives an outcome, or `timeout` passes. The reply to the command never
    /// decides: a refusal fails it (after `rejectionGrace`, if given, unless the
    /// state then shows the action done), anything else is left to the state.
    /// With no `gcode` it only waits: for a step the printer started itself.
    func run(
        _ gcode: String?, timeout: Duration, notConfirmed: String, failureGrace: Duration = .zero, rejectionGrace: Duration? = nil, id: UUID = UUID(),
        queue: ((Bool) -> Void)? = nil,
        begin: () -> Void, cleanup: @escaping () -> Void, evaluate: @escaping () -> PrinterActionOutcome?
    ) async -> PrinterActionOutcome {
        guard let transport else { return .failed(MoonrakerError.notConnected.localizedDescription) }
        begin()
        return await withCheckedContinuation { continuation in
            let sent = gcode.map { gcode in
                Task { [weak self] in
                    do {
                        _ = try await transport.call("printer.gcode.script", params: ["script": gcode], timeout: .seconds(600))
                    } catch MoonrakerError.rejected(let reason) {
                        if let rejectionGrace, let self {
                            // The reply can outrun the state push that says it worked: weigh it after a grace.
                            await self.sleep(rejectionGrace)
                            if let waiter = self.waiters[id], case .done? = waiter.evaluate() {
                                self.settle(id, .done)
                                return
                            }
                        }
                        self?.settle(id, .failed(reason))
                    } catch {
                        self?.logger.info("Printer action ended without a reply: \(error.localizedDescription, privacy: .public)")
                    }
                }
            }
            if let queue, let sent {
                // Shown only when the reply is late, so a quick one doesn't flash it.
                Task { [weak self] in
                    guard let self else { return }
                    await self.sleep(Self.queuedNoteDelay)
                    if self.waiters[id] != nil, !self.replied.contains(id) { queue(true) }
                }
                Task { [weak self] in
                    await sent.value
                    guard let self, self.waiters[id] != nil else { return }
                    self.replied.insert(id)
                    queue(false)
                }
            }
            let timer = Task { [weak self] in
                // With `queue`, the time runs from the printer's reply: until then
                // the command waits in Klipper's queue and has not run.
                if queue != nil { await sent?.value }
                guard let self, !Task.isCancelled else { return }
                await self.sleep(timeout)
                guard !Task.isCancelled else { return }
                self.settle(id, .notConfirmed(notConfirmed))
            }
            waiters[id] = ActionWaiter(failureGrace: failureGrace, evaluate: evaluate, cleanup: cleanup, timer: timer, continuation: continuation)
        }
    }

    /// Keeps one console line, without Klipper's "// " or "!! " marker.
    /// Temperature reports are skipped: they arrive constantly and say nothing.
    private func record(consoleLine raw: String) {
        guard !raw.hasPrefix("B:"), !raw.hasPrefix("T0:") else { return }
        var text = raw
        for marker in ["// ", "!! "] where text.hasPrefix(marker) {
            text.removeFirst(marker.count)
            break
        }
        console.append(PrinterConsoleLine(date: Date(), text: text, isError: raw.hasPrefix("!! ")))
        if console.count > Self.consoleLimit { console.removeFirst(console.count - Self.consoleLimit) }
    }

    /// The newest console line at or after `since` that `matching` accepts.
    func latestConsoleLine(matching: (String) -> Bool, since: Date) -> String? {
        console.last { $0.date >= since && matching($0.text) }?.text
    }

    // MARK: - Writes

    private var toolMacros: [String] { (0..<profile.toolheadCount).map(ToolheadState.toolMacro) }

    func assign(_ assignment: ToolheadAssignment, toolhead: Int, force: Bool) async -> ToolheadWriteOutcome {
        if capabilities?.linksSpoolByTool == true {
            return await assignLinkingTool(assignment, toolhead: toolhead, force: force)
        }
        if let refused = await send(PrinterCommands.assign(assignment, toolhead: toolhead, force: force)) { return refused }
        let outcome = await readBack(toolhead) { PrinterCommands.confirms(assignment, state: $0) }
        if outcome == .confirmed { setWatched(assignment, toolhead: toolhead) }
        return outcome
    }

    /// Bespok3d: the tool's link first, then the filament, which leaves
    /// `FILAMENT_SPOOL_ID` out because stock firmware has no such parameter.
    /// An assignment without a spool id removes the link: another spool is in the
    /// toolhead now, and the old one must not be charged for it.
    private func assignLinkingTool(_ assignment: ToolheadAssignment, toolhead: Int, force: Bool) async -> ToolheadWriteOutcome {
        var linked = assignment
        linked.spoolID = assignment.spoolID ?? 0
        var filament = assignment
        filament.spoolID = nil
        let (outcome, changed) = await linkTool(linked.spoolID.flatMap { $0 > 0 ? $0 : nil }, toolhead: toolhead)
        guard outcome == .confirmed else { return outcome }
        let written = await writeUntilKept(
            PrinterCommands.assign(filament, toolhead: toolhead, force: force), toolhead: toolhead, rewritten: changed
        ) { PrinterCommands.confirms(linked, state: $0) && $0.alpha == linked.alpha }
        if written == .confirmed { setWatched(linked, toolhead: toolhead) }
        return written
    }

    /// Links the tool to a spool, or removes its link; `changed` is false when it already was so.
    private func linkTool(_ id: Int?, toolhead: Int) async -> (outcome: ToolheadWriteOutcome, changed: Bool) {
        guard toolheads.first(where: { $0.index == toolhead })?.spoolID != id else { return (.confirmed, false) }
        if let refused = await send(PrinterCommands.linkSpool(id, toolhead: toolhead)) { return (refused, false) }
        return (await readBack(toolhead) { $0.spoolID == id }, true)
    }

    /// After a link changes, the printer's add-ons (seen with Bespok3d and
    /// multiACE together, U1, 2026-12-23) fill in the toolhead themselves about
    /// half a second later, opaque. So a write next to a link change
    /// (`rewritten`) only counts once it has stayed, and is sent again when it
    /// was replaced. multiACE keeps refilling a cleared head from its bay.
    private func writeUntilKept(_ gcode: String, toolhead: Int, rewritten: Bool,
                                shown: (ToolheadState) -> Bool) async -> ToolheadWriteOutcome {
        for _ in 0..<(rewritten ? 3 : 1) {
            if let refused = await send(gcode) { return refused }
            guard await readBack(toolhead, until: shown) == .confirmed else { continue }
            guard rewritten else { return .confirmed }
            if await stays(toolhead, shown: shown) { return .confirmed }
        }
        return .notConfirmed
    }

    /// Whether the toolhead still shows it after about two seconds.
    private func stays(_ toolhead: Int, shown: (ToolheadState) -> Bool) async -> Bool {
        for _ in 0..<7 {
            await pause()
            await refreshConfig()
            guard let state = toolheads.first(where: { $0.index == toolhead }), shown(state) else { return false }
        }
        return true
    }

    /// The tab's Refresh. Asks each toolhead that has a tag to read it again,
    /// so a tag rewritten in place shows up without a reload. No
    /// `FILAMENT_DT_CLEAR` first, as paxx12's page has: that would wipe
    /// assignments, and a toolhead without a tag is left alone for the same
    /// reason. Nil when all were sent, else why not.
    func refresh() async -> String? {
        guard connection == .online else {
            await connect()
            return nil
        }
        // A batch's steps hold the G-code queue; re-reads would wait between them.
        guard !activity.blocksWrites, !batchRunning else { return nil }
        for toolhead in toolheads where toolhead.tagUID != nil {
            if let refused = await send(PrinterCommands.reRead(toolhead: toolhead.index)) { return refused.message }
        }
        return nil
    }

    /// Tells FilaMan's Moonraker component which spool a toolhead holds, so it
    /// counts that toolhead's use against it. Confirmed by its reply alone:
    /// the component offers no read-back here.
    func assignFilaManSpool(_ spoolID: Int, toolhead: Int) async -> ToolheadWriteOutcome {
        guard !activity.blocksWrites else { return .failed(Self.busyMessage) }
        guard transport != nil, let base,
              let url = URL(string: base + PrinterCommands.filamanSpoolPath(toolhead: toolhead, spoolID: spoolID)) else {
            return .failed(MoonrakerError.notConnected.localizedDescription)
        }
        switch await post(url, credentials?.httpHeaders ?? [:]) {
        case 200?: return .confirmed
        case let status?:
            logger.error("FilaMan spool assignment refused: HTTP \(status, privacy: .public)")
            return .failed(String(localized: "The printer's FilaMan component refused it (HTTP \(status)).", comment: "Printer error when telling FilaMan's printer component which spool a toolhead holds. %lld is the HTTP status code, such as 500. FilaMan is a product name."))
        case nil: return .failed(String(localized: "The printer's FilaMan component didn't answer.", comment: "Printer error when telling FilaMan's printer component which spool a toolhead holds: no answer. FilaMan is a product name."))
        }
    }

    func reRead(toolhead: Int) async -> ToolheadWriteOutcome {
        await send(PrinterCommands.reRead(toolhead: toolhead)) ?? .confirmed
    }

    func clear(toolhead: Int) async -> ToolheadWriteOutcome {
        if capabilities?.linksSpoolByTool == true {
            let outcome = await linkTool(nil, toolhead: toolhead).outcome
            guard outcome == .confirmed else { return outcome }
            // Forgotten first, as below.
            setWatched(nil, toolhead: toolhead)
            return await writeUntilKept(PrinterCommands.clear(toolhead: toolhead), toolhead: toolhead, rewritten: true) { !$0.hasData }
        }
        if let refused = await send(PrinterCommands.clear(toolhead: toolhead)) { return refused }
        // Forgotten first: this clear is the user's own, not news to report.
        setWatched(nil, toolhead: toolhead)
        return await readBack(toolhead) { !$0.hasData }
    }

    /// The note has been seen: stop watching this toolhead.
    func acknowledgeNote(toolhead: Int) {
        guard notes[toolhead] != nil else { return }
        setWatched(nil, toolhead: toolhead)
    }

    private func setWatched(_ assignment: ToolheadAssignment?, toolhead: Int) {
        watch.assignments[toolhead] = assignment
        if let printer, !watch.save(printerID: printer.id, to: defaults) {
            logger.error("Couldn't save the toolhead watch for printer \(printer.id.uuidString, privacy: .public)")
        }
        refreshNotes()
    }

    private func refreshNotes() {
        let current = watch.notes(for: toolheads)
        if current != notes { notes = current }
    }

    /// The printer can answer a command before its state shows the result
    /// (`FILAMENT_DT_CLEAR` did, on a U1 2026-11-07), so one early read would
    /// call a done write undone. Asks for about three seconds.
    private func readBack(_ toolhead: Int, until shown: (ToolheadState) -> Bool) async -> ToolheadWriteOutcome {
        for attempt in 0..<10 {
            if attempt > 0 { await pause() }
            await refreshConfig()
            if let state = toolheads.first(where: { $0.index == toolhead }), shown(state) { return .confirmed }
        }
        return .notConfirmed
    }

    // MARK: - ACE and feed actions

    /// `bay` is the ACE bay the user loads from (the bay sheet), when it names one.
    func load(toolhead: Int, from bay: AceBayKey? = nil) async -> PrinterActionOutcome {
        if multiAceFeeds(toolhead) || (bay != nil && ace.multiAce != nil) { return await multiAceLoad(toolhead: toolhead, from: bay) }
        return await feedAction(toolhead: toolhead, gcode: PrinterCommands.load(toolhead: toolhead), active: .loading, finished: .loaded)
    }

    func unload(toolhead: Int) async -> PrinterActionOutcome {
        if multiAceFeeds(toolhead) { return await multiAceUnload(toolhead: toolhead) }
        return await feedAction(toolhead: toolhead, gcode: PrinterCommands.unload(toolhead: toolhead), active: .unloading, finished: .unloaded)
    }

    private func feedAction(toolhead: Int, gcode: String, active: FeedPhase, finished: FeedPhase) async -> PrinterActionOutcome {
        if let refused = feedRefusal(toolhead: toolhead) { return refused }
        let tapped = Date()
        let baseline = feed[toolhead]?.phase
        var sawActive = false
        return await run(
            gcode, timeout: .seconds(300),
            notConfirmed: String(localized: "The printer hasn't reported the end of this yet. Check the toolhead.", comment: "Printer error: a toolhead Load or Unload was sent but the printer's state did not show it finishing in time."),
            failureGrace: Self.consoleGrace,
            begin: { runningFeed.insert(toolhead) },
            cleanup: { [weak self] in self?.runningFeed.remove(toolhead) },
            evaluate: { [weak self] in
                guard let self, let phase = self.feed[toolhead]?.phase else { return nil }
                if phase == active { sawActive = true }
                if phase == finished, sawActive { return .done }
                if case .failed(let code) = phase, sawActive || phase != baseline {
                    return .failed(self.feedFailureReason(toolhead: toolhead, code: code, since: tapped))
                }
                return nil
            }
        )
    }

    /// The console line that says why a feed on this toolhead failed, else its code.
    func feedFailureReason(toolhead: Int, code: String, since: Date) -> String {
        if multiAceFeeds(toolhead) {
            return multiAceFailureLine(toolhead: toolhead, since: since) ?? multiAceFailureLine(toolhead: toolhead, since: since, errorsOnly: false) ?? code
        }
        let lanes = ace.units.flatMap(\.bays).filter { $0.toolhead == toolhead }.map(\.lane)
        return latestConsoleLine(matching: { Self.consoleLine($0, concerns: toolhead, lanes: lanes) }, since: since) ?? code
    }

    // MARK: - Batch Load and Unload

    /// Loads or unloads several toolheads as one `AUTO_FEEDING_BATCH`, the
    /// way the U1 screen does: START, each step sent when the channel shows
    /// the previous one ended, then STOP. Every chosen toolhead counts as
    /// running from START to STOP. Cancel (`cancelBatch`) starts no further
    /// toolhead; the one under way finishes, both unload stages included.
    func runBatch(_ kind: FeedBatchKind, toolheads: [Int]) async -> FeedBatchOutcome {
        let chosen = Array(Set(toolheads)).sorted()
        guard batch?.outcome != nil || batch == nil else {
            return .failed(toolhead: nil, reason: String(localized: "A batch is already running.", comment: "Printer error: Load or Unload of several toolheads was started while one runs."))
        }
        guard !chosen.isEmpty else {
            return .failed(toolhead: nil, reason: String(localized: "No toolhead was chosen.", comment: "Printer error: a batch Load or Unload was started with no toolhead ticked."))
        }
        for toolhead in chosen {
            // Nothing ran yet, so the refusal names no toolhead.
            if case .failed(let reason)? = feedRefusal(toolhead: toolhead) { return .failed(toolhead: nil, reason: reason) }
        }
        batch = FeedBatchRun(kind: kind, toolheads: chosen)
        runningFeed.formUnion(chosen)
        keepAwake(true)
        let outcome = ace.multiAce != nil
            ? await walkMixedBatch(kind, toolheads: chosen)
            : await walkBatch(FeedBatch.steps(kind, toolheads: chosen))
        keepAwake(false)
        runningFeed.subtract(chosen)
        batch?.current = nil
        batch?.outcome = outcome
        return outcome
    }

    /// Ends the batch after the toolhead under way.
    func cancelBatch() {
        guard batch != nil, batch?.outcome == nil else { return }
        batch?.stopping = true
    }

    /// Forgets an ended batch.
    func dismissBatch() {
        if batch?.outcome != nil { batch = nil }
    }

    func walkBatch(_ steps: [FeedBatchStep]) async -> FeedBatchOutcome {
        if case .failed(let reason)? = await send(PrinterCommands.batchStart) {
            return .failed(toolhead: nil, reason: reason)
        }
        var outcome = FeedBatchOutcome.done
        var lastFinished: Int?
        var startsToolhead = true
        for step in steps {
            if startsToolhead, batch?.stopping == true {
                outcome = .stopped(after: lastFinished)
                break
            }
            // A print started from elsewhere: no further step may heat or move a toolhead.
            if activity.blocksWrites {
                outcome = .failed(toolhead: nil, reason: Self.busyMessage)
                break
            }
            batch?.current = step.toolhead
            // After the first step the U1 screen may send the next one itself
            // (it does an unload's doing stage): sending it again fails the head.
            var printerStarted = false
            if step != steps.first { printerStarted = await printerStarts(step) }
            let result = await runBatchStep(step, send: !printerStarted)
            if transport == nil {
                pendingBatchStop = true
                return .interrupted
            }
            if case .notConfirmed(let reason) = result {
                outcome = .failed(toolhead: step.toolhead, reason: reason)
                break
            }
            if case .failed(let reason) = result {
                outcome = .failed(toolhead: step.toolhead, reason: reason)
                break
            }
            if step.endsToolhead {
                batch?.finished.insert(step.toolhead)
                lastFinished = step.toolhead
            }
            startsToolhead = step.endsToolhead
        }
        if await send(PrinterCommands.batchStop) != nil { pendingBatchStop = true }
        return outcome
    }

    /// Sends one step and waits for its channel to reach the step's finish.
    /// A finish only counts after the channel moved off the state it had when
    /// the step was sent, so a state left from earlier never ends a step.
    private func runBatchStep(_ step: FeedBatchStep, send: Bool) async -> PrinterActionOutcome {
        let toolhead = step.toolhead
        let sent = Date()
        let baseline = feed[toolhead]?.action
        var sawActive = baseline.map(step.isStarted(by:)) ?? false
        return await run(
            send ? step.gcode : nil, timeout: .seconds(300),
            notConfirmed: String(localized: "The printer hasn't reported the end of this yet. Check the toolhead.", comment: "Printer error: a toolhead Load or Unload was sent but the printer's state did not show it finishing in time."),
            failureGrace: Self.consoleGrace,
            begin: {}, cleanup: {},
            evaluate: { [weak self] in
                guard let self, let channel = self.feed[toolhead] else { return nil }
                if channel.action != baseline, channel.action.hasPrefix(step.activePrefix) { sawActive = true }
                if case .failed(let code) = channel.phase, sawActive || channel.action != baseline {
                    return .failed(self.feedFailureReason(toolhead: toolhead, code: code, since: sent))
                }
                return sawActive && channel.action == step.finish ? .done : nil
            }
        )
    }

    /// Whether the printer starts `step` on its own within `batchStepGrace`.
    private func printerStarts(_ step: FeedBatchStep) async -> Bool {
        let toolhead = step.toolhead
        // Its start may already have arrived before this wait began.
        if let action = feed[toolhead]?.action, step.isStarted(by: action) { return true }
        let outcome = await run(
            nil, timeout: Self.batchStepGrace, notConfirmed: "", begin: {}, cleanup: {},
            evaluate: { [weak self] in
                guard let action = self?.feed[toolhead]?.action else { return nil }
                return step.isStarted(by: action) ? .done : nil
            }
        )
        return outcome == .done
    }

    /// How long the app waits to see whether the printer sends a batch step itself.
    /// The printer showed the doing stage 0.24 s after heat_finish (2026-12-03).
    private static let batchStepGrace: Duration = .milliseconds(900)

    /// How long a failed Load or Unload waits for the console line that says why.
    private static let consoleGrace: Duration = .milliseconds(500)

    /// Whether a console line is about this toolhead: an `extruder[n]` error, or
    /// an ace2k line naming its head (`head n`, 1-based), one of its lanes
    /// (`lane n`) or `en`. A line about another toolhead or lane never matches.
    nonisolated static func consoleLine(_ text: String, concerns toolhead: Int, lanes: [Int]) -> Bool {
        guard text.hasPrefix("extruder[") || text.hasPrefix("ace2k") else { return false }
        var forms = ["extruder\\[\(toolhead)\\]", "(?<![A-Za-z0-9])head \(toolhead + 1)(?![0-9])", "(?<![A-Za-z0-9])e\(toolhead)(?![0-9])"]
        forms += lanes.map { "(?<![A-Za-z0-9])lane \($0)(?![0-9])" }
        return text.range(of: forms.joined(separator: "|"), options: .regularExpression) != nil
    }

    /// Why a Load, Unload or Eject on this toolhead can't start; nil when it can.
    func feedRefusal(toolhead: Int?) -> PrinterActionOutcome? {
        if activity.blocksWrites { return .failed(Self.busyMessage) }
        let busy = String(localized: "This toolhead is already loading or unloading.", comment: "Printer error: a second Load/Unload was tapped while one runs.")
        if let multi = ace.multiAce, multi.swapInProgress || multi.unloadAllActive
            || (toolhead.map(multi.headLoading.contains) ?? false) {
            return .failed(busy)
        }
        if let toolhead, runningFeed.contains(toolhead) || Self.isMoving(feed[toolhead]?.phase)
            || ejecting.contains(where: { $0.toolhead == toolhead }) {
            return .failed(busy)
        }
        return nil
    }

    private static func isMoving(_ phase: FeedPhase?) -> Bool {
        phase == .loading || phase == .unloading
    }

    /// Where this bay's filament is; nil when the printer doesn't say.
    func position(of bay: AceBay) -> FilamentPosition? {
        FilamentPosition.of(
            bay, channel: bay.toolhead.flatMap { feed[$0] },
            isInUse: bay.toolhead.map { ace.bay(feeding: $0) == bay } ?? false
        )
    }

    func eject(_ bay: AceBay, of unit: AceUnit) async -> PrinterActionOutcome {
        if let refused = feedRefusal(toolhead: bay.toolhead) { return refused }
        let key = EjectingBay(unit: unit.object, lane: bay.lane, toolhead: bay.toolhead)
        if ejecting.contains(where: { $0.unit == key.unit && $0.lane == key.lane }) {
            return .failed(String(localized: "This bay is already ejecting.", comment: "Printer error: a second Eject was tapped on an ACE bay while one runs."))
        }
        // Done is a change from filament to none, so a bay with none can't show it.
        let present = ace.units.first { $0.object == unit.object }?.bays.first { $0.lane == bay.lane }
        guard let present, present.hasFilament else {
            return .failed(String(localized: "This bay is already empty.", comment: "Printer error: Eject tapped on an ACE bay with no filament."))
        }
        if let toolhead = present.toolhead, FeedControlsPlan.feedsLoadedHead(
            bay: present, channel: feed[toolhead], sensorLoaded: toolheads.first { $0.index == toolhead }?.isLoaded == true,
            sharesHead: ace.sharesHead(present)
        ) {
            let name = "T\(toolhead + 1)"
            return .failed(String(localized: "Unload \(name) first. Ejecting now could snap the filament in the toolhead.", comment: "Printer error: Eject tapped on an ACE bay whose filament is loaded in a toolhead. The placeholder is the toolhead such as T4."))
        }
        // A multiACE command names the slot the status reported: never guessed from the lane.
        var gcode = PrinterCommands.eject(unit: unit.name, lane: bay.lane)
        if let multi = unit.multiAce {
            guard let slot = bay.slot else {
                return .failed(String(localized: "SpoolKid can't tell which slot of the ACE this bay is, so it didn't eject.", comment: "Printer error: an Eject was tapped on a multiACE bay whose slot number the printer did not report."))
            }
            gcode = PrinterCommands.multiAceEject(ace: multi.index, slot: slot)
        }
        let id = UUID()
        return await run(
            gcode, timeout: .seconds(90),
            notConfirmed: String(localized: "The ACE hasn't reported the bay as empty yet.", comment: "Printer error: an ACE bay Eject was sent but the unit still reports filament in it."),
            id: id,
            begin: { ejecting.insert(key); ejectWaiters[key] = id },
            cleanup: { [weak self] in self?.ejecting.remove(key); self?.ejectWaiters[key] = nil },
            evaluate: { [weak self] in
                // A dropped link zeroes the bays, which is not an eject: the unit must be linked.
                guard let current = self?.ace.units.first(where: { $0.object == unit.object }), current.isLinked else { return nil }
                return current.bays.first { $0.lane == bay.lane }?.hasFilament == false ? .done : nil
            }
        )
    }

    /// The safety stop: done once the printer accepts it, with no state to wait
    /// for. An Eject in flight on the bay then ends as stopped: the bay keeps
    /// its filament, so waiting for it to empty would only time out.
    func stopLane(_ bay: AceBay, of unit: AceUnit) async -> PrinterActionOutcome {
        guard let transport else { return .failed(MoonrakerError.notConnected.localizedDescription) }
        do {
            _ = try await transport.call("printer.gcode.script", params: ["script": PrinterCommands.stopLane(unit: unit.name, lane: bay.lane)])
            if let key = ejecting.first(where: { $0.unit == unit.object && $0.lane == bay.lane }), let id = ejectWaiters[key] {
                settle(id, .stopped)
            }
            return .done
        } catch MoonrakerError.rejected(let reason) {
            return .failed(reason)
        } catch {
            return .failed(error.localizedDescription)
        }
    }

    func startDrying(_ unit: AceUnit, tempC: Int, minutes: Int) async -> PrinterActionOutcome {
        let gcode = unit.multiAce.map {
            PrinterCommands.multiAceDry(ace: $0.index, tempC: tempC, minutes: minutes, tempRange: unit.dryTempRange)
        } ?? PrinterCommands.dry(unit: unit.name, tempC: tempC, minutes: minutes)
        return await dryerAction(unit, gcode: gcode) {
            [.starting, .heating, .drying].contains($0.state)
        }
    }

    func stopDrying(_ unit: AceUnit) async -> PrinterActionOutcome {
        let gcode = unit.multiAce.map { PrinterCommands.multiAceDryStop(ace: $0.index) } ?? PrinterCommands.dryStop(unit: unit.name)
        return await dryerAction(unit, gcode: gcode) {
            [.cooldown, .idle].contains($0.state)
        }
    }

    func clearDryerFault(_ unit: AceUnit) async -> PrinterActionOutcome {
        await dryerAction(unit, gcode: PrinterCommands.dryClear(unit: unit.name)) { $0.state != .fault }
    }

    func setDryerMode(_ unit: AceUnit, _ mode: AceDryerMode) async -> PrinterActionOutcome {
        await dryerAction(unit, gcode: PrinterCommands.dryMode(unit: unit.name, mode: mode)) { $0.mode == mode }
    }

    /// Done once a status update shows the dryer in the state `reached` accepts.
    /// Even if it already holds at the tap, the next update must show it. The
    /// time limit runs from the printer's reply: a busy printer (bed leveling,
    /// a heat-up) holds the command in Klipper's queue, and the unit stays
    /// busy, so no second command is queued behind it.
    private func dryerAction(_ unit: AceUnit, gcode: String, reached: @escaping (AceDryer) -> Bool) async -> PrinterActionOutcome {
        await unitAction(unit, gcode: gcode, reached: { reached($0.dryer) })
    }

    /// As above, for a change the unit shows outside its dryer (auto-dry settings).
    func unitAction(_ unit: AceUnit, gcode: String, reached unitReached: @escaping (AceUnit) -> Bool) async -> PrinterActionOutcome {
        guard ace.units.contains(where: { $0.object == unit.object }) else {
            return .failed(String(localized: "This ACE isn't connected.", comment: "Printer error: a dryer action for an ACE unit the printer no longer reports."))
        }
        if dryerBusy.contains(unit.object) {
            return .failed(String(localized: "This ACE is already changing its dryer.", comment: "Printer error: a second dryer change was tapped while one is waiting for the ACE."))
        }
        return await run(
            gcode, timeout: .seconds(15),
            notConfirmed: String(localized: "The ACE hasn't reported the change yet.", comment: "Printer error: a dryer change was sent but the ACE's state did not show it in time."),
            queue: { [weak self] queued in
                if queued { self?.dryerQueued.insert(unit.object) } else { self?.dryerQueued.remove(unit.object) }
            },
            begin: { dryerBusy.insert(unit.object) },
            cleanup: { [weak self] in
                self?.dryerBusy.remove(unit.object)
                self?.dryerQueued.remove(unit.object)
            },
            evaluate: { [weak self] in
                // A dropped link resets the state, which is not a change the unit made.
                guard let current = self?.ace.units.first(where: { $0.object == unit.object }), current.isLinked else { return nil }
                return unitReached(current) ? .done : nil
            }
        )
    }

    /// Nil once the printer ran the command.
    func send(_ gcode: String) async -> ToolheadWriteOutcome? {
        guard !activity.blocksWrites else { return .failed(Self.busyMessage) }
        guard let transport else { return .failed(MoonrakerError.notConnected.localizedDescription) }
        do {
            _ = try await transport.call("printer.gcode.script", params: ["script": gcode])
            return nil
        } catch {
            return .failed(error.localizedDescription)
        }
    }

    // MARK: - Klipper printers (`PrinterService+Klipper`)

    /// Sets Moonraker's active spool; nil when no spool is in use. Its reply
    /// names the spool it now tracks, so a change it didn't take shows.
    func setActiveSpool(_ id: Int?) async throws {
        guard let transport else { throw MoonrakerError.notConnected }
        let reply = try await transport.call("server.spoolman.post_spool_id", params: ["spool_id": id ?? NSNull()])
        activeSpoolID = (reply.value as? [String: Any])?["spool_id"] as? Int
    }

    /// Reads tools and gates again, a moment later: a command can be answered before its result shows.
    func rereadKlipper() async {
        await pause()
        guard let transport,
              let reply = try? await transport.call("printer.objects.query", params: ["objects": KlipperState.subscription(objects: objects)]) else { return }
        merge((reply.value as? [String: Any])?["status"] as? [String: Any] ?? [:])
    }

    // MARK: - Camera

    /// `camera`'s picture, the same one each time it is asked for.
    func cameraFeed(for camera: PrinterCamera) -> CameraFeed {
        if let feed = cameraFeeds[camera.id] { return feed }
        let feed = makeCameraFeed()
        cameraFeeds[camera.id] = feed
        return feed
    }

    /// Shows exactly `shown` (the card's one source, or every source in
    /// portrait fullscreen), stopping the rest, until the connection goes.
    func showCameras(_ shown: [PrinterCamera]) {
        guard transport != nil else { return stopCameras() }
        let ids = Set(shown.map(\.id))
        for (id, feed) in cameraFeeds where !ids.contains(id) { feed.stop() }
        for camera in shown where cameraFeed(for: camera).camera != camera {
            cameraFeed(for: camera).show(
                camera,
                request: { [weak self] path in self?.cameraRequest(path) },
                wake: { [weak self] in await self?.wakeStockCamera() }
            )
        }
    }

    func stopCameras() {
        for feed in cameraFeeds.values { feed.stop() }
    }

    /// `path` on the printer's web server, with the sign-in the socket uses.
    func cameraRequest(_ path: String) -> URLRequest? {
        guard transport != nil, let base, let url = PrinterCamera.url(path, base: base) else { return nil }
        var request = URLRequest(url: url)
        for (field, value) in credentials?.httpHeaders ?? [:] { request.setValue(value, forHTTPHeaderField: field) }
        return request
    }

    /// Keeps the stock camera refreshing its picture. Snapmaker's own method,
    /// as SimplyPrint's guide sends it; its reply is not needed.
    private func wakeStockCamera() async {
        guard let transport else { return }
        do {
            _ = try await transport.call("camera.start_monitor", params: ["domain": "lan", "interval": 0])
        } catch {
            logger.warning("camera.start_monitor failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    private func refreshConfig() async {
        guard let transport else { return }
        var query = ["print_task_config": NSNull() as Any, "filament_detect": NSNull() as Any]
        if capabilities?.linksSpoolByTool == true {
            for macro in toolMacros { query[macro] = NSNull() }
        }
        guard let reply = try? await transport.call("printer.objects.query", params: ["objects": query]) else { return }
        merge((reply.value as? [String: Any])?["status"] as? [String: Any] ?? [:])
    }

    nonisolated private static func postOverHTTP(_ url: URL, headers: [String: String]) async -> Int? {
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        for (field, value) in headers { request.setValue(value, forHTTPHeaderField: field) }
        guard let (_, response) = try? await URLSession.shared.data(for: request) else { return nil }
        return (response as? HTTPURLResponse)?.statusCode
    }

    nonisolated private static func fetchTextOverHTTP(_ url: URL, headers: [String: String]) async -> String? {
        var request = URLRequest(url: url)
        for (field, value) in headers { request.setValue(value, forHTTPHeaderField: field) }
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return String(data: data, encoding: .utf8)
    }
}

extension PrinterService: PrinterTagGateway {
    func readTag(toolhead: Int, expectedUID: String?) async -> Result<PrinterTagRead, PrinterTagError> {
        tagCallsInFlight += 1
        defer { tagCallsInFlight -= 1 }
        return await PrinterTagClient.read(transport: transport, toolhead: toolhead, expectedUID: expectedUID)
    }

    func writeTag(toolhead: Int, expectedUID: String, pages: [(page: Int, data: Data)],
                  password: Data?, allowConfig: Bool) async -> Result<Int, PrinterTagError> {
        tagCallsInFlight += 1
        defer { tagCallsInFlight -= 1 }
        return await PrinterTagClient.write(transport: transport, toolhead: toolhead, expectedUID: expectedUID,
                                            pages: pages, password: password, allowConfig: allowConfig)
    }
}

/// One line the printer wrote to its console.
nonisolated struct PrinterConsoleLine: Equatable, Sendable {
    let date: Date
    let text: String
    /// Klipper marked it "!! ", its error prefix.
    var isError = false
}
