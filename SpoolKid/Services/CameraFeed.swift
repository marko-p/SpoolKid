//
//  CameraFeed.swift
//  SpoolKid
//
//  Purpose: One camera's or screen's picture for the camera card: a camera's
//  live MJPEG stream when it has one, else its snapshot polled as fast as
//  the printer answers; and the screen's touches, sent in order. One per
//  source, kept by `PrinterService`, so a printer switch ends them all.
//  Owner, 2026-12-08: the snapshot feed (about 1.5 pictures a second) was
//  "painfully slow"; the stream gives the U1's camera about 8.5.
//

//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

import Combine
import Foundation
import UIKit
import os.log

@MainActor
final class CameraFeed: ObservableObject {
    /// The latest picture; kept while a later poll fails.
    @Published private(set) var image: UIImage?
    /// When the picture last changed.
    @Published private(set) var changedAt: Date?
    /// Several polls in a row got no picture.
    @Published private(set) var failing = false
    /// The printer did not take the last touch.
    @Published private(set) var touchFailed = false
    /// What is showing; nil while stopped.
    @Published private(set) var camera: PrinterCamera?

    /// A request for a path on the printer, with its sign-in; nil when not connected.
    typealias RequestBuilder = (String) -> URLRequest?

    /// One poll's answer; nil from `fetch` when nothing answered.
    struct Reply: Sendable {
        let status: Int
        let data: Data
        let etag: String?
    }

    /// The camera the picture came from; kept after `stop()`, so coming back
    /// to the same camera shows its last picture until a new one arrives.
    private var pictureOf: String?
    private var loop: Task<Void, Never>?
    private let stream: (URLRequest) -> AsyncThrowingStream<Data, Error>
    private let decode: (Data) async -> UIImage?
    private var touches: Task<Void, Never>?
    /// When the printer took the last down; its up waits for `shortestPress`.
    private var downAt: Date?
    private var request: RequestBuilder?
    private let fetch: (URLRequest) async -> Reply?
    private let send: (URLRequest) async -> Int?
    private let hold: (Duration) async -> Void
    private let sleep: (Duration) async -> Void
    private let now: () -> Date
    private let logger = Logger(subsystem: "com.spoolkid", category: "CameraFeed")

    /// Failed polls in a row before the card says so.
    static let failuresShown = 3
    /// The stock camera idles unless woken this often (SimplyPrint's guide: 10 s).
    static let wakeInterval: TimeInterval = 10
    /// The shortest press the screen is sent. A quick tap's down and up leave
    /// together, and the U1's screen misses a press that short (found at the
    /// printer, 2026-12-07; 150 ms worked there).
    static let shortestPress: Duration = .milliseconds(100)

    /// A stream that dropped after showing pictures is reopened after this.
    static let reconnectDelay: Duration = .seconds(1)

    /// From one poll's start to the next: as often as the screen's own web
    /// page polls (100 ms), and the stock camera at the 1 a second it makes.
    static func interval(for camera: PrinterCamera) -> Duration {
        camera.needsWake ? .seconds(1) : .milliseconds(100)
    }

    init(
        fetch: @escaping (URLRequest) async -> Reply? = CameraFeed.fetchOverHTTP,
        stream: @escaping (URLRequest) -> AsyncThrowingStream<Data, Error> = CameraFeed.streamOverHTTP,
        send: @escaping (URLRequest) async -> Int? = CameraFeed.sendOverHTTP,
        decode: @escaping (Data) async -> UIImage? = CameraFeed.decodeOffMain,
        hold: @escaping (Duration) async -> Void = { try? await Task.sleep(for: $0) },
        sleep: @escaping (Duration) async -> Void = { try? await Task.sleep(for: $0) },
        now: @escaping () -> Date = Date.init
    ) {
        self.fetch = fetch
        self.stream = stream
        self.decode = decode
        self.send = send
        self.hold = hold
        self.sleep = sleep
        self.now = now
    }

    /// Starts polling `camera`; a different camera clears the old picture.
    func show(_ camera: PrinterCamera, request: @escaping RequestBuilder, wake: @escaping () async -> Void) {
        if camera.id != pictureOf {
            image = nil
            changedAt = nil
            pictureOf = camera.id
        }
        loop?.cancel()
        self.camera = camera
        self.request = request
        failing = false
        touchFailed = false
        loop = Task { [weak self] in await self?.run(camera, wake: wake) }
    }

    func stop() {
        loop?.cancel()
        loop = nil
        camera = nil
        request = nil
    }

    /// The stream while it brings pictures, then the snapshot.
    private func run(_ camera: PrinterCamera, wake: @escaping () async -> Void) async {
        if let path = camera.streamPath {
            await watchStream(camera, path: path)
            guard !Task.isCancelled else { return }
            logger.notice("No pictures from \(path, privacy: .public); polling the snapshot")
        }
        await poll(camera, wake: wake)
    }

    /// Shows the stream's pictures, reopening it after a drop; returns when
    /// a connection brings none, so the snapshot takes over.
    private func watchStream(_ camera: PrinterCamera, path: String) async {
        while !Task.isCancelled {
            guard var request = request?(path) else { return }
            // Between bytes: a stream that stalls this long is dropped.
            request.timeoutInterval = 5
            request.cachePolicy = .reloadIgnoringLocalCacheData
            var pictures = 0
            do {
                for try await frame in stream(request) {
                    guard !Task.isCancelled else { break }
                    if let picture = await decode(frame), !Task.isCancelled {
                        image = picture
                        changedAt = now()
                        if failing { failing = false }
                        pictures += 1
                    }
                }
            } catch {
                logger.notice("Stream \(path, privacy: .public) ended: \(error.localizedDescription, privacy: .public)")
            }
            guard pictures > 0, !Task.isCancelled else { return }
            await sleep(Self.reconnectDelay)
        }
    }

    private func poll(_ camera: PrinterCamera, wake: @escaping () async -> Void) async {
        var etag: String?
        var lastData: Data?
        var failures = 0
        var wokeAt: Date?
        while !Task.isCancelled {
            if camera.needsWake, wokeAt.map({ now().timeIntervalSince($0) >= Self.wakeInterval }) ?? true {
                wokeAt = now()
                await wake()
            }
            guard var request = request?(camera.snapshotPath) else { return }
            request.timeoutInterval = 5
            request.cachePolicy = .reloadIgnoringLocalCacheData
            if let etag { request.setValue(etag, forHTTPHeaderField: "If-None-Match") }
            let started = now()
            let reply = await fetch(request)
            guard !Task.isCancelled else { return }
            let picture = reply.flatMap { $0.status == 200 && $0.data != lastData ? $0.data : nil }
            let decoded = if let picture { await decode(picture) } else { UIImage?.none }
            guard !Task.isCancelled else { return }
            if reply?.status == 304 {
                failures = 0
            } else if let reply, reply.status == 200, reply.data == lastData {
                failures = 0 // The same picture again.
            } else if let reply, let decoded {
                lastData = reply.data
                etag = reply.etag
                image = decoded
                changedAt = now()
                failures = 0
            } else {
                failures += 1
                if failures == Self.failuresShown {
                    logger.warning("No picture from \(camera.snapshotPath, privacy: .public) after \(failures) tries")
                }
            }
            if failing != (failures >= Self.failuresShown) { failing = failures >= Self.failuresShown }
            let spent = Duration.seconds(now().timeIntervalSince(started))
            await sleep(max(.zero, Self.interval(for: camera) - spent))
        }
    }

    /// Sends a touch to the screen showing now, after the ones before it.
    /// `x` and `y` are the screen's pixels.
    func touch(_ action: ScreenTouchRouter.Action, x: Int, y: Int) {
        guard let path = camera?.touchPath,
              var request = request?("\(path)?a=\(action.rawValue)&x=\(x)&y=\(y)") else { return }
        request.httpMethod = "POST"
        request.timeoutInterval = 3
        let previous = touches
        touches = Task { [weak self, send, hold, now] in
            await previous?.value
            if action == .up, let down = self?.downAt {
                let left = Self.shortestPress - .seconds(now().timeIntervalSince(down))
                if left > .zero { await hold(left) }
            }
            let status = await send(request)
            if action == .down { self?.downAt = now() }
            let failed = !(200..<300).contains(status ?? 0)
            guard let self, self.touchFailed != failed else { return }
            self.touchFailed = failed
        }
    }

    nonisolated static func fetchOverHTTP(_ request: URLRequest) async -> Reply? {
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              let http = response as? HTTPURLResponse else { return nil }
        return Reply(status: http.statusCode, data: data, etag: http.value(forHTTPHeaderField: "ETag"))
    }

    /// A JPEG decoded off the main actor, ready to draw, so a stream's
    /// pictures never hold up the app.
    nonisolated static func decodeOffMain(_ data: Data) async -> UIImage? {
        await Task.detached(priority: .userInitiated) {
            let image = UIImage(data: data)
            return image?.preparingForDisplay() ?? image
        }.value
    }

    /// The pictures of the MJPEG stream at `request`, newest first: one not
    /// yet taken is dropped for the next. Ends when the connection does.
    nonisolated static func streamOverHTTP(_ request: URLRequest) -> AsyncThrowingStream<Data, Error> {
        AsyncThrowingStream(bufferingPolicy: .bufferingNewest(1)) { continuation in
            let reader = MJPEGReader(continuation: continuation)
            let session = URLSession(configuration: .ephemeral, delegate: reader, delegateQueue: nil)
            let task = session.dataTask(with: request)
            continuation.onTermination = { _ in session.invalidateAndCancel() }
            task.resume()
        }
    }

    nonisolated static func sendOverHTTP(_ request: URLRequest) async -> Int? {
        guard let (_, response) = try? await URLSession.shared.data(for: request) else { return nil }
        return (response as? HTTPURLResponse)?.statusCode
    }
}

/// Hands an MJPEG response's pictures to a stream as its bytes arrive.
/// URLSession calls it on one serial queue, so its parser is never shared.
private nonisolated final class MJPEGReader: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private let continuation: AsyncThrowingStream<Data, Error>.Continuation
    private var parser = MJPEGParser()
    /// The stream's own response has come; the rest are its pictures.
    private var started = false

    init(continuation: AsyncThrowingStream<Data, Error>.Continuation) {
        self.continuation = continuation
    }

    func urlSession(
        _ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
        completionHandler: @escaping (URLSession.ResponseDisposition) -> Void
    ) {
        let http = response as? HTTPURLResponse
        let isStream = MJPEGParser.accepts(
            status: http?.statusCode ?? 0,
            contentType: http?.value(forHTTPHeaderField: "Content-Type"),
            isFirst: !started
        )
        started = true
        completionHandler(isStream ? .allow : .cancel)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        if let picture = parser.append(data) { continuation.yield(picture) }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error { continuation.finish(throwing: error) } else { continuation.finish() }
        session.finishTasksAndInvalidate()
    }
}
