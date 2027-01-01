//
//  PrinterCameraTests.swift
//  SpoolKidTests
//
//  The camera card: which pictures a printer offers, the poller, the screen's
//  touches and the Printer tab's card visibility.
//

import Foundation
import Testing
import UIKit
@testable import SpoolKid

/// The owner's U1 on 2.0.0-paxx12-24, as `server.webcams.list` answered on 2026-12-07.
private let paxxWebcams: [[String: Any]] = [
    ["name": "case", "enabled": true, "service": "webrtc-camerastreamer", "stream_url": "/webcam/webrtc",
     "snapshot_url": "/webcam/snapshot.jpg", "uid": "5492a40a-bf24-50b4-90f3-7347713f41ff"],
    ["name": "gui", "enabled": true, "service": "iframe", "stream_url": "/screen/",
     "snapshot_url": "/screen/snapshot", "uid": "7debc55a-da40-52d7-b70a-ba87c2866c59"]
]

@Suite struct PrinterCameraListTests {
    @Test func theExtendedFirmwareOffersItsCameraAndScreen() {
        let cameras = PrinterCamera.list(webcams: paxxWebcams, stack: .extendedFirmware)
        #expect(cameras.map(\.kind) == [.camera, .screen])
        #expect(cameras[0].name == PrinterCamera.builtInName)
        #expect(cameras[0].snapshotPath == "/webcam/snapshot.jpg")
        #expect(cameras[0].needsWake == false)
        #expect(cameras[1].name == PrinterCamera.screenName)
        #expect(cameras[1].snapshotPath == "/screen/snapshot")
        #expect(cameras[1].touchPath == "/screen/touch")
        #expect(cameras[1].id == "7debc55a-da40-52d7-b70a-ba87c2866c59")
    }

    @Test func aUSBCameraKeepsItsMoonrakerName() {
        let usb: [String: Any] = ["name": "usb", "service": "mjpegstreamer", "stream_url": "/webcam2/stream.mjpg", "snapshot_url": "/webcam2/snapshot.jpg"]
        let cameras = PrinterCamera.list(webcams: paxxWebcams + [usb], stack: .extendedFirmware)
        #expect(cameras.map(\.name) == [PrinterCamera.builtInName, PrinterCamera.screenName, "usb"])
        #expect(cameras[2].id == "usb")
    }

    @Test func aStockU1GetsItsBuiltInCamera() {
        #expect(PrinterCamera.list(webcams: [], stack: .stock) == [.stockBuiltIn])
        #expect(PrinterCamera.stockBuiltIn.needsWake)
        #expect(PrinterCamera.stockBuiltIn.snapshotPath == "/server/files/camera/monitor.jpg")
    }

    @Test func bespok3dWithOnlyTheScreenListedGetsTheBuiltInCameraFirst() {
        let cameras = PrinterCamera.list(webcams: [paxxWebcams[1]], stack: .bespok3d)
        #expect(cameras.map(\.id) == ["stock-monitor", "7debc55a-da40-52d7-b70a-ba87c2866c59"])
    }

    @Test func listedCamerasReplaceTheStockOne() {
        let cameras = PrinterCamera.list(webcams: paxxWebcams, stack: .bespok3d)
        #expect(!cameras.contains(.stockBuiltIn))
    }

    @Test func cameraStreamerCamerasStreamMJPEGBesideTheirSnapshot() {
        let cameras = PrinterCamera.list(webcams: paxxWebcams, stack: .extendedFirmware)
        #expect(cameras[0].streamPath == "/webcam/stream.mjpg")
        #expect(cameras[1].streamPath == nil)
        #expect(PrinterCamera.stockBuiltIn.streamPath == nil)
    }

    @Test func whichWebcamsHaveAnMJPEGStream() {
        #expect(PrinterCamera.mjpegPath(service: "mjpegstreamer", stream: "/webcam2/?action=stream", snapshot: "/webcam2/?action=snapshot") == "/webcam2/?action=stream")
        #expect(PrinterCamera.mjpegPath(service: nil, stream: "http://cam.local/stream.mjpg", snapshot: "/s.jpg") == "http://cam.local/stream.mjpg")
        #expect(PrinterCamera.mjpegPath(service: "camera-streamer", stream: "/webcam/", snapshot: "/webcam/snapshot.jpg") == "/webcam/stream.mjpg")
        // Adaptive mjpg-streamer polls snapshots by design; WebRTC alone can't be played.
        #expect(PrinterCamera.mjpegPath(service: "mjpegstreamer-adaptive", stream: "/webcam/", snapshot: "/webcam/?action=snapshot") == nil)
        #expect(PrinterCamera.mjpegPath(service: "webrtc-go2rtc", stream: "/webrtc", snapshot: "/api/frame.jpeg") == nil)
    }

    @Test func theExtendedFirmwareWithNoCameraOffersNone() {
        #expect(PrinterCamera.list(webcams: [], stack: .extendedFirmware).isEmpty)
    }

    @Test func disabledWebPagesAndSnapshotlessEntriesAreLeftOut() {
        let webcams: [[String: Any]] = [
            ["name": "off", "enabled": false, "service": "mjpegstreamer", "snapshot_url": "/a.jpg"],
            ["name": "page", "service": "iframe", "stream_url": "/fluidd/", "snapshot_url": "/b.jpg"],
            ["name": "nosnap", "service": "mjpegstreamer", "stream_url": "/c.mjpg"]
        ]
        #expect(PrinterCamera.list(webcams: webcams, stack: .extendedFirmware).isEmpty)
    }

    /// The owner's U1 on 2026-12-23: multiACE's "Add as a camera in Fluidd"
    /// stores no snapshot, and Fluidd over HTTPS needs a longer query.
    private func multiACE(_ stream: String, name: String = "multiACE") -> [String: Any] {
        ["name": name, "service": "iframe", "stream_url": stream, "snapshot_url": "", "uid": "4a6d76f1"]
    }

    @Test(arguments: ["/multiace/?panel=1", "/multiace/?panel=1&sw=/api/"])
    func theMultiACEPanelIsAPage(stream: String) {
        let cameras = PrinterCamera.list(webcams: paxxWebcams + [multiACE(stream)], stack: .bespok3d)
        #expect(cameras.map(\.kind) == [.camera, .screen, .page(path: stream)])
        #expect(cameras.last?.name == "multiACE")
        #expect(cameras.last?.id == "4a6d76f1")
    }

    @Test(arguments: ["/multiace/", "/fluidd/?panel=1", "http://elsewhere.example/multiace/?panel=1", "//elsewhere.example/multiace/?panel=1"])
    func otherPagesAreNotThePanel(stream: String) {
        #expect(PrinterCamera.list(webcams: [multiACE(stream)], stack: .extendedFirmware).isEmpty)
    }

    @Test func aStockPrinterWithThePanelKeepsItsBuiltInCamera() {
        let cameras = PrinterCamera.list(webcams: [multiACE("/multiace/?panel=1")], stack: .stock)
        #expect(cameras.map(\.kind) == [.camera, .page(path: "/multiace/?panel=1")])
    }

    @Test func aPageHasNoPictureToFeed() {
        let cameras = PrinterCamera.list(webcams: paxxWebcams + [multiACE("/multiace/?panel=1")], stack: .bespok3d)
        #expect(PrinterCamera.withPictures(cameras).map(\.kind) == [.camera, .screen])
    }

    @Test func theStoredChoiceWinsWhileTheCameraIsThere() {
        let cameras = PrinterCamera.list(webcams: paxxWebcams, stack: .extendedFirmware)
        #expect(PrinterCamera.chosen(cameras[1].id, from: cameras) == cameras[1])
        #expect(PrinterCamera.chosen("gone", from: cameras) == cameras[0])
        #expect(PrinterCamera.chosen(nil, from: []) == nil)
    }

    @Test func pathsJoinTheBaseAndFullURLsStand() {
        #expect(PrinterCamera.url("/webcam/snapshot.jpg", base: "http://10.0.0.5")?.absoluteString == "http://10.0.0.5/webcam/snapshot.jpg")
        #expect(PrinterCamera.url("screen/snapshot", base: "http://10.0.0.5:7125")?.absoluteString == "http://10.0.0.5:7125/screen/snapshot")
        #expect(PrinterCamera.url("http://cam.local/a.jpg", base: "http://10.0.0.5")?.absoluteString == "http://cam.local/a.jpg")
    }
}

@Suite struct ScreenTouchRouterTests {
    private let a = CGPoint(x: 10, y: 20)
    private let b = CGPoint(x: 12, y: 22)
    private let far = CGPoint(x: 60, y: 20)

    @Test func aQuickTapIsSentWhenTheFingerLifts() {
        var router = ScreenTouchRouter()
        #expect(router.fingerDown(at: a, fingers: 1).isEmpty)
        #expect(router.fingerLifted(at: b, remaining: 0) == [.init(action: .down, point: a), .init(action: .up, point: b)])
    }

    @Test func aHeldFingerIsSentWhenTheHoldEnds() {
        var router = ScreenTouchRouter()
        _ = router.fingerDown(at: a, fingers: 1)
        _ = router.fingerMoved(to: b)
        #expect(router.holdElapsed() == [.init(action: .down, point: a), .init(action: .move, point: b)])
        #expect(router.fingerMoved(to: far) == [.init(action: .move, point: far)])
        #expect(router.fingerLifted(at: far, remaining: 0) == [.init(action: .up, point: far)])
    }

    @Test func aDragDuringTheHoldIsSentAtOnce() {
        var router = ScreenTouchRouter()
        _ = router.fingerDown(at: a, fingers: 1)
        #expect(router.fingerMoved(to: far) == [.init(action: .down, point: a), .init(action: .move, point: far)])
        #expect(router.holdElapsed().isEmpty)
    }

    @Test func aSecondFingerInsideTheHoldSendsNothing() {
        var router = ScreenTouchRouter()
        _ = router.fingerDown(at: a, fingers: 1)
        #expect(router.fingerDown(at: far, fingers: 2).isEmpty)
        #expect(router.fingerMoved(to: b).isEmpty)
        #expect(router.holdElapsed().isEmpty)
        #expect(router.fingerLifted(at: b, remaining: 1).isEmpty)
        #expect(router.fingerLifted(at: far, remaining: 0).isEmpty)
        // Every finger up: the next one is a touch again.
        _ = router.fingerDown(at: a, fingers: 1)
        #expect(router.holdElapsed() == [.init(action: .down, point: a)])
    }

    @Test func aSecondFingerAfterTheHoldLiftsTheTouchFirst() {
        var router = ScreenTouchRouter()
        _ = router.fingerDown(at: a, fingers: 1)
        _ = router.holdElapsed()
        #expect(router.fingerDown(at: far, fingers: 2) == [.init(action: .up, point: a)])
        #expect(router.fingerLifted(at: a, remaining: 1).isEmpty)
    }

    @Test func cancellingLiftsATouchThatWasSent() {
        var router = ScreenTouchRouter()
        _ = router.fingerDown(at: a, fingers: 1)
        #expect(router.cancelled().isEmpty)
        _ = router.fingerDown(at: a, fingers: 1)
        _ = router.holdElapsed()
        #expect(router.cancelled() == [.init(action: .up, point: a)])
    }

    @Test func pointsMapToTheScreensPixelsClamped() {
        let surface = CGSize(width: 240, height: 160)
        let screen = CGSize(width: 480, height: 320)
        let middle = ScreenTouchRouter.pixel(CGPoint(x: 120, y: 80), surface: surface, image: screen)
        #expect(middle.x == 240 && middle.y == 160)
        let outside = ScreenTouchRouter.pixel(CGPoint(x: -5, y: 500), surface: surface, image: screen)
        #expect(outside.x == 0 && outside.y == 319)
        let empty = ScreenTouchRouter.pixel(.zero, surface: .zero, image: screen)
        #expect(empty.x == 0 && empty.y == 0)
    }

    @Test func pinchesToggleFullscreenPastTheirThresholds() {
        #expect(CameraPinch.toggles(scale: 1.3, isFullscreen: false))
        #expect(!CameraPinch.toggles(scale: 1.1, isFullscreen: false))
        #expect(!CameraPinch.toggles(scale: 0.5, isFullscreen: false))
        #expect(CameraPinch.toggles(scale: 0.7, isFullscreen: true))
        #expect(!CameraPinch.toggles(scale: 1.5, isFullscreen: true))
    }
}

@MainActor
@Suite struct CameraFeedTests {
    private static func png(_ color: UIColor) -> Data {
        UIGraphicsImageRenderer(size: CGSize(width: 4, height: 3)).pngData { context in
            color.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 4, height: 3))
        }
    }

    /// Records requests; answers with `replies` in turn, then the last one forever.
    final class Server {
        var requests: [URLRequest] = []
        var replies: [CameraFeed.Reply?] = []
        var sent: [URLRequest] = []
        var sendStatus: Int? = 200
        /// What each wait before a touch's lift asked for.
        var holds: [Duration] = []
        /// What one stream connection sends before it ends; empty ends at once.
        var frames: [Data] = []
        var streamed: [URLRequest] = []

        func stream(_ request: URLRequest) -> AsyncThrowingStream<Data, Error> {
            streamed.append(request)
            let frames = frames
            return AsyncThrowingStream { continuation in
                for frame in frames { continuation.yield(frame) }
                continuation.finish()
            }
        }

        func fetch(_ request: URLRequest) -> CameraFeed.Reply? {
            requests.append(request)
            return replies.count > 1 ? replies.removeFirst() : replies.first ?? nil
        }
    }

    private func feed(_ server: Server, polls: Int) -> (CameraFeed, () async -> Void) {
        var remaining = polls
        var done: CheckedContinuation<Void, Never>?
        let feed = CameraFeed(
            fetch: { server.fetch($0) },
            stream: { server.stream($0) },
            send: { request in server.sent.append(request); return server.sendStatus },
            hold: { server.holds.append($0) },
            sleep: { _ in
                remaining -= 1
                if remaining <= 0 {
                    done?.resume()
                    done = nil
                    try? await Task.sleep(for: .seconds(3600))
                }
            }
        )
        return (feed, { await withCheckedContinuation { done = $0 } })
    }

    private func request(_ path: String) -> URLRequest? {
        URLRequest(url: URL(string: "http://10.0.0.5\(path)")!)
    }

    @Test func aPictureIsShownAndAnUnchangedOneKeepsItsTime() async {
        let server = Server()
        server.replies = [
            .init(status: 200, data: Self.png(.red), etag: "\"a\""),
            .init(status: 304, data: Data(), etag: nil)
        ]
        let (feed, polled) = feed(server, polls: 3)
        let camera = PrinterCamera.list(webcams: paxxWebcams, stack: .extendedFirmware)[1]
        feed.show(camera, request: request, wake: {})
        await polled()
        #expect(feed.image != nil)
        #expect(feed.failing == false)
        #expect(server.requests.first?.url?.absoluteString == "http://10.0.0.5/screen/snapshot")
        #expect(server.requests.last?.value(forHTTPHeaderField: "If-None-Match") == "\"a\"")
        feed.stop()
        #expect(feed.camera == nil)
        #expect(feed.image != nil)
    }

    @Test func noPictureForThreePollsSaysSo() async {
        let server = Server()
        server.replies = [nil]
        let (feed, polled) = feed(server, polls: CameraFeed.failuresShown)
        feed.show(.stockBuiltIn, request: request, wake: {})
        await polled()
        #expect(feed.failing)
        feed.stop()
    }

    @Test func theStockCameraIsWokenBeforeItsFirstPicture() async {
        let server = Server()
        server.replies = [.init(status: 200, data: Self.png(.blue), etag: nil)]
        let (feed, polled) = feed(server, polls: 2)
        var wakes = 0
        feed.show(.stockBuiltIn, request: request, wake: { wakes += 1 })
        await polled()
        // Two polls inside ten seconds: one wake.
        #expect(wakes == 1)
        feed.stop()
    }

    @Test func aDifferentCameraClearsTheOldPicture() async {
        let server = Server()
        server.replies = [.init(status: 200, data: Self.png(.red), etag: nil)]
        let (feed, polled) = feed(server, polls: 1)
        let cameras = PrinterCamera.list(webcams: paxxWebcams, stack: .extendedFirmware)
        feed.show(cameras[0], request: request, wake: {})
        await polled()
        #expect(feed.image != nil)
        server.replies = [nil]
        feed.show(cameras[1], request: request, wake: {})
        #expect(feed.image == nil)
        feed.stop()
    }

    @Test func aStreamingCameraShowsTheStreamsPictures() async throws {
        let server = Server()
        server.frames = [Self.png(.red), Self.png(.green)]
        server.replies = [nil]
        let (feed, _) = feed(server, polls: 1)
        let camera = PrinterCamera.list(webcams: paxxWebcams, stack: .extendedFirmware)[0]
        feed.show(camera, request: request, wake: {})
        try await waitUntil { feed.image != nil }
        #expect(server.streamed.first?.url?.absoluteString == "http://10.0.0.5/webcam/stream.mjpg")
        #expect(feed.changedAt != nil)
        feed.stop()
    }

    @Test func aStreamWithNoPicturesFallsBackToTheSnapshot() async {
        let server = Server()
        server.replies = [.init(status: 200, data: Self.png(.red), etag: nil)]
        let (feed, polled) = feed(server, polls: 1)
        let camera = PrinterCamera.list(webcams: paxxWebcams, stack: .extendedFirmware)[0]
        feed.show(camera, request: request, wake: {})
        await polled()
        #expect(server.streamed.count == 1)
        #expect(server.requests.first?.url?.absoluteString == "http://10.0.0.5/webcam/snapshot.jpg")
        #expect(feed.image != nil)
        feed.stop()
    }

    @Test func comingBackToTheSameCameraKeepsItsLastPicture() async {
        let server = Server()
        server.replies = [.init(status: 200, data: Self.png(.red), etag: nil)]
        let (feed, polled) = feed(server, polls: 1)
        feed.show(.stockBuiltIn, request: request, wake: {})
        await polled()
        feed.stop()
        server.replies = [nil]
        feed.show(.stockBuiltIn, request: request, wake: {})
        #expect(feed.image != nil)
        feed.stop()
    }

    @Test func touchesArePostedInOrderToTheScreen() async throws {
        let server = Server()
        server.replies = [nil]
        let (feed, _) = feed(server, polls: 1)
        let screen = PrinterCamera.list(webcams: paxxWebcams, stack: .extendedFirmware)[1]
        feed.show(screen, request: request, wake: {})
        feed.touch(.down, x: 240, y: 160)
        feed.touch(.up, x: 241, y: 161)
        try await waitUntil { server.sent.count == 2 }
        #expect(server.sent.map(\.httpMethod) == ["POST", "POST"])
        #expect(server.sent.map { $0.url?.absoluteString } == [
            "http://10.0.0.5/screen/touch?a=down&x=240&y=160",
            "http://10.0.0.5/screen/touch?a=up&x=241&y=161"
        ])
        #expect(feed.touchFailed == false)
        feed.stop()
    }

    /// Found at the printer (2026-12-07): a quick tap sends its down and up
    /// together, and the screen misses a press that short.
    @Test func aQuickTapIsHeldDownLongEnoughForTheScreen() async throws {
        let server = Server()
        server.replies = [nil]
        let (feed, _) = feed(server, polls: 1)
        let screen = PrinterCamera.list(webcams: paxxWebcams, stack: .extendedFirmware)[1]
        feed.show(screen, request: request, wake: {})
        feed.touch(.down, x: 1, y: 1)
        feed.touch(.move, x: 2, y: 2)
        feed.touch(.up, x: 2, y: 2)
        try await waitUntil { server.sent.count == 3 }
        #expect(server.holds.count == 1)
        #expect(server.holds.first.map { $0 > .milliseconds(90) && $0 <= CameraFeed.shortestPress } == true)
        feed.stop()
    }

    @Test func aRefusedTouchIsShown() async throws {
        let server = Server()
        server.replies = [nil]
        server.sendStatus = 500
        let (feed, _) = feed(server, polls: 1)
        let screen = PrinterCamera.list(webcams: paxxWebcams, stack: .extendedFirmware)[1]
        feed.show(screen, request: request, wake: {})
        feed.touch(.down, x: 1, y: 1)
        try await waitUntil { feed.touchFailed }
        feed.stop()
    }

    @Test func aCameraTakesNoTouches() async throws {
        let server = Server()
        server.replies = [nil]
        let (feed, _) = feed(server, polls: 1)
        feed.show(.stockBuiltIn, request: request, wake: {})
        feed.touch(.down, x: 1, y: 1)
        try await Task.sleep(for: .milliseconds(50))
        #expect(server.sent.isEmpty)
        feed.stop()
    }

    private func waitUntil(_ condition: () -> Bool) async throws {
        for _ in 0..<200 where !condition() { try await Task.sleep(for: .milliseconds(10)) }
        #expect(condition())
    }
}

@MainActor
@Suite struct PrinterServiceCameraTests {
    private func service(_ fake: FakeTransport, version: String) -> PrinterService {
        fake.replies["printer.info"] = ["software_version": version]
        fake.replies["printer.objects.list"] = ["objects": ["print_task_config"]]
        fake.replies["printer.objects.subscribe"] = ["status": [String: Any]()]
        return PrinterService(
            printer: .fixture(address: "http://10.0.0.5"), defaults: UserDefaults(suiteName: UUID().uuidString)!,
            makeTransport: { _ in fake }, fetchText: { _, _ in nil },
            readCredentials: { nil }, writeCredentials: { _ in true }, pause: {},
            makeCameraFeed: {
                CameraFeed(
                    fetch: { _ in nil }, stream: { _ in AsyncThrowingStream { $0.finish() } }, send: { _ in nil },
                    sleep: { _ in try? await Task.sleep(for: .seconds(3600)) }
                )
            }
        )
    }

    @Test func connectingReadsTheWebcamList() async {
        let fake = FakeTransport()
        fake.replies["server.webcams.list"] = ["webcams": paxxWebcams]
        let printer = service(fake, version: "2.0.0-paxx12-24")
        await printer.connect()
        #expect(printer.cameras.map(\.kind) == [.camera, .screen])
    }

    @Test func aStockPrinterOffersItsBuiltInCameraAndWakesIt() async throws {
        let fake = FakeTransport()
        fake.failures["server.webcams.list"] = MoonrakerError.notConnected
        let printer = service(fake, version: "2.0.0.205")
        await printer.connect()
        #expect(printer.cameras == [.stockBuiltIn])
        printer.showCameras([.stockBuiltIn])
        for _ in 0..<200 where !fake.methods.contains("camera.start_monitor") { try await Task.sleep(for: .milliseconds(10)) }
        #expect(fake.methods.contains("camera.start_monitor"))
        printer.stopCameras()
    }

    @Test func disconnectingStopsTheFeed() async {
        let fake = FakeTransport()
        let printer = service(fake, version: "2.0.0.205")
        await printer.connect()
        printer.showCameras([.stockBuiltIn])
        #expect(printer.cameraFeed(for: .stockBuiltIn).camera != nil)
        printer.disconnect()
        #expect(printer.cameraFeed(for: .stockBuiltIn).camera == nil)
    }

    @Test func showingSeveralSourcesStopsTheOthers() async {
        let fake = FakeTransport()
        fake.replies["server.webcams.list"] = ["webcams": paxxWebcams]
        let printer = service(fake, version: "2.0.0-paxx12-24")
        await printer.connect()
        let cameras = printer.cameras
        printer.showCameras(cameras)
        #expect(cameras.allSatisfy { printer.cameraFeed(for: $0).camera == $0 })
        let feed = printer.cameraFeed(for: cameras[0])
        printer.showCameras([cameras[1]])
        #expect(printer.cameraFeed(for: cameras[0]) === feed)
        #expect(feed.camera == nil)
        #expect(printer.cameraFeed(for: cameras[1]).camera == cameras[1])
        printer.stopCameras()
    }
}

@Suite struct MJPEGParserTests {
    private static func part(_ body: [UInt8], length: Bool = true) -> Data {
        var header = "--frame\r\nContent-Type: image/jpeg\r\n"
        if length { header += "Content-Length: \(body.count)\r\n" }
        return Data((header + "\r\n").utf8) + Data(body) + Data("\r\n".utf8)
    }

    /// A JPEG's shape: start marker, an end-marker lookalike inside, end marker.
    private let first: [UInt8] = [0xFF, 0xD8, 0x01, 0xFF, 0xD9, 0x02, 0xFF, 0xD9]
    private let second: [UInt8] = [0xFF, 0xD8, 0x03, 0x04, 0xFF, 0xD9]

    @Test func contentLengthCutsEachPictureEvenAcrossChunks() {
        var parser = MJPEGParser()
        let bytes = Self.part(first) + Self.part(second)
        let split = 30
        #expect(parser.append(bytes.prefix(split)) == nil)
        #expect(parser.append(bytes.dropFirst(split)) == Data(second))
    }

    @Test func eachChunkGivesItsNewestPicture() {
        var parser = MJPEGParser()
        #expect(parser.append(Self.part(first)) == Data(first))
        #expect(parser.append(Self.part(second)) == Data(second))
    }

    /// URLSession splits a multipart response itself (seen in the app,
    /// 2026-12-08): one response for the stream, then one per picture with
    /// the picture's own type. Cancelling at the second one dropped the
    /// stream, and the camera fell back to snapshots.
    @Test func eachPictureOfTheStreamComesAsItsOwnResponse() {
        #expect(MJPEGParser.accepts(status: 200, contentType: "multipart/x-mixed-replace; boundary=frame", isFirst: true))
        #expect(MJPEGParser.accepts(status: 200, contentType: "image/jpeg", isFirst: false))
    }

    @Test func aStreamMustStartAsMultipart() {
        #expect(!MJPEGParser.accepts(status: 200, contentType: "image/jpeg", isFirst: true))
        #expect(!MJPEGParser.accepts(status: 200, contentType: "text/html", isFirst: true))
        #expect(!MJPEGParser.accepts(status: 404, contentType: "multipart/x-mixed-replace", isFirst: true))
        #expect(!MJPEGParser.accepts(status: 200, contentType: nil, isFirst: true))
    }

    /// Split by URLSession, a picture arrives without its part header.
    @Test func barePicturesAreCutAtTheirEndMarkers() {
        var parser = MJPEGParser()
        #expect(parser.append(Data(second)) == Data(second))
        #expect(parser.append(Data(second.prefix(3))) == nil)
        #expect(parser.append(Data(second.dropFirst(3))) == Data(second))
    }

    @Test func withoutContentLengthAPictureEndsAtTheEndMarker() {
        var parser = MJPEGParser()
        #expect(parser.append(Self.part(second, length: false)) == Data(second))
    }

    @Test func aHeaderSplitBeforeThePictureIsKept() {
        var parser = MJPEGParser()
        let bytes = Self.part(first)
        #expect(parser.append(bytes.prefix(20)) == nil)
        #expect(parser.append(bytes.dropFirst(20)) == Data(first))
    }
}

@Suite struct PrinterLayoutStoreTests {
    @Test func everyPrinterCardShowsUntilHidden() {
        let defaults = UserDefaults(suiteName: "printer.\(UUID().uuidString)")!
        let store = PrinterLayoutStore(userDefaults: defaults)
        #expect(PrinterCardKind.allCases.allSatisfy { store.isVisible($0) })
        store.setVisible(false, for: .camera)
        #expect(PrinterLayoutStore(userDefaults: defaults).isVisible(.camera) == false)
        // Home's cards are stored apart.
        #expect(DashboardLayoutStore(userDefaults: defaults).isVisible(.colors))
    }
}
