//
//  PrinterCamera.swift
//  SpoolKid
//
//  Purpose: The pictures a printer offers the camera card: its cameras and,
//  on the extended firmware or Bespok3d, its own screen. Read from Moonraker's
//  webcam list; a stock U1 lists none, so its built-in camera is added, woken
//  with `camera.start_monitor`. Pure: `PrinterService` asks, this decides.
//

//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

import Foundation

nonisolated struct PrinterCamera: Equatable, Identifiable, Sendable {
    enum Kind: Equatable, Sendable {
        case camera
        /// The printer's touchscreen; `touchPath` takes its touches.
        case screen
    }

    /// Moonraker's uid, else its name; stable across connects.
    let id: String
    let name: String
    let kind: Kind
    /// A path on the printer's web server, or a full URL.
    let snapshotPath: String
    /// Screen only: where `down`, `move` and `up` go.
    let touchPath: String?
    /// The stock camera stops refreshing its picture unless this is re-sent.
    let needsWake: Bool
    /// A camera's live MJPEG stream, when it has one: about 6× the pictures
    /// a second of snapshots (owner, 2026-12-08: the snapshot feed was
    /// "painfully slow"). Nil: the snapshot is polled.
    let streamPath: String?

    /// The stock firmware's camera: its picture, refreshed about once a
    /// second while `camera.start_monitor` keeps it awake (SimplyPrint's
    /// guide and the Dr-Hack bridge, read 2026-12-07).
    static let stockBuiltIn = PrinterCamera(
        id: "stock-monitor", name: builtInName, kind: .camera,
        snapshotPath: "/server/files/camera/monitor.jpg", touchPath: nil, needsWake: true, streamPath: nil
    )

    static var builtInName: String {
        String(localized: "Built-in camera", comment: "Printer tab camera card, camera picker: the camera built into the Snapmaker U1.")
    }

    static var screenName: String {
        String(localized: "Screen", comment: "Printer tab camera card, camera picker: the printer's own touchscreen, shown live.")
    }

    /// What the printer lists, in its order. The extended firmware names its
    /// built-in camera `case`; its screen is an `iframe` webcam whose stream
    /// path ends in `screen/` (read from a U1 on 2.0.0-paxx12-24, 2026-12-07).
    /// Other iframes are web pages, which the card cannot poll. A printer
    /// that lists no camera, which is a stock U1, gets the built-in one.
    static func list(webcams: [[String: Any]], stack: PrinterStack) -> [PrinterCamera] {
        var cameras: [PrinterCamera] = []
        for webcam in webcams where webcam["enabled"] as? Bool ?? true {
            let name = (webcam["name"] as? String ?? "").trimmingCharacters(in: .whitespaces)
            let id = (webcam["uid"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? name
            let snapshot = (webcam["snapshot_url"] as? String ?? "").trimmingCharacters(in: .whitespaces)
            let stream = (webcam["stream_url"] as? String ?? "").trimmingCharacters(in: .whitespaces)
            guard !id.isEmpty, !snapshot.isEmpty, !cameras.contains(where: { $0.id == id }) else { continue }
            if (webcam["service"] as? String) == "iframe" {
                guard stream.hasSuffix("screen/") else { continue }
                cameras.append(PrinterCamera(
                    id: id, name: screenName, kind: .screen,
                    snapshotPath: snapshot, touchPath: stream + "touch", needsWake: false, streamPath: nil
                ))
            } else {
                cameras.append(PrinterCamera(
                    id: id, name: name == "case" ? builtInName : name, kind: .camera,
                    snapshotPath: snapshot, touchPath: nil, needsWake: false,
                    streamPath: mjpegPath(service: webcam["service"] as? String, stream: stream, snapshot: snapshot)
                ))
            }
        }
        if stack != .extendedFirmware, !cameras.contains(where: { $0.kind == .camera }) {
            cameras.insert(stockBuiltIn, at: 0)
        }
        return cameras
    }

    /// Where a camera streams MJPEG. mjpg-streamer's stream URL is one, and so
    /// is a path ending in `.mjpg` or `action=stream`. camera-streamer (the
    /// extended firmware's `webrtc-camerastreamer`) lists its WebRTC page,
    /// which the app cannot play, but serves `stream.mjpg` beside
    /// `snapshot.jpg` (read from the owner's U1, 2026-12-08: about 8.5
    /// pictures a second). Anything else, `mjpegstreamer-adaptive` included
    /// (it polls snapshots by design), has none.
    static func mjpegPath(service: String?, stream: String, snapshot: String) -> String? {
        let lower = stream.lowercased()
        if !stream.isEmpty, service == "mjpegstreamer" || lower.hasSuffix(".mjpg") || lower.contains("action=stream") {
            return stream
        }
        if service?.contains("camerastreamer") == true || service == "camera-streamer", snapshot.hasSuffix("snapshot.jpg") {
            return String(snapshot.dropLast("snapshot.jpg".count)) + "stream.mjpg"
        }
        return nil
    }

    /// The stored choice when the printer still offers it, else the first.
    static func chosen(_ id: String?, from cameras: [PrinterCamera]) -> PrinterCamera? {
        cameras.first { $0.id == id } ?? cameras.first
    }

    /// `path` on `base`, or `path` itself when it is a full URL.
    static func url(_ path: String, base: String) -> URL? {
        if path.hasPrefix("http://") || path.hasPrefix("https://") { return URL(string: path) }
        let joined = path.hasPrefix("/") ? base + path : base + "/" + path
        return URL(string: joined)
    }
}
