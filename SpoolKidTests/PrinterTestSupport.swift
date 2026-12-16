//
//  PrinterTestSupport.swift
//  SpoolKidTests
//
//  Shared fakes for the printer tests: a scripted Moonraker transport and a
//  saved-printer fixture.
//

import Foundation
@testable import SpoolKid

@MainActor
final class FakeTransport: PrinterTransport {
    var onNotification: ((String, [Any]) -> Void)?
    var onClosed: (() -> Void)?
    var replies: [String: Any] = [:]
    var failures: [String: Error] = [:]
    var scripts: [String] = []
    /// Successive answers to a query, before `replies` takes over.
    var queryReplies: [[String: Any]] = []
    /// The `objects` of the last `printer.objects.subscribe`.
    var subscribedObjects: [String: Any]?

    /// Rejects a G-code script it returns an error for; the script is still recorded.
    var rejectScript: ((String) -> Error?)?
    /// Keeps G-code scripts in Klipper's queue (a busy printer) until `releaseScripts`.
    var holdsScripts = false
    /// Methods (other than G-code) whose calls wait like held scripts do.
    var holdsMethods: Set<String> = []
    private var held: [CheckedContinuation<Void, Never>] = []
    /// Set by `close()`, so a test can see that a service let go of its socket.
    private(set) var closed = false

    /// True while a call waits on a hold.
    var heldCalls: Bool { !held.isEmpty }

    func releaseScripts() {
        holdsScripts = false
        held.forEach { $0.resume() }
        held = []
    }

    /// Every method called, in order.
    private(set) var methods: [String] = []

    func call(_ method: String, params: [String: Any]) async throws -> MoonrakerValue {
        methods.append(method)
        if let failure = failures[method] { throw failure }
        if method == "printer.gcode.script", let script = params["script"] as? String, let error = rejectScript?(script) {
            scripts.append(script)
            throw error
        }
        if method == "printer.objects.subscribe" { subscribedObjects = params["objects"] as? [String: Any] }
        if method == "printer.objects.query", !queryReplies.isEmpty {
            return MoonrakerValue(value: queryReplies.removeFirst())
        }
        if method == "printer.gcode.script" {
            scripts.append(params["script"] as? String ?? "")
            if holdsScripts { await withCheckedContinuation { held.append($0) } }
        }
        if holdsMethods.contains(method) { await withCheckedContinuation { held.append($0) } }
        return MoonrakerValue(value: replies[method] ?? [String: Any]())
    }

    func close() { closed = true }
}

extension SavedPrinter {
    static func fixture(address: String) -> SavedPrinter {
        SavedPrinter(id: UUID(), name: "U1", address: address, model: .snapmakerU1, aceFirstSide: .left, aceFillOrder: .acrossFirst)
    }
}
