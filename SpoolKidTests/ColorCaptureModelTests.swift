//
//  ColorCaptureModelTests.swift
//  SpoolKidTests
//
//  Purpose: Tests for the color-capture state machine: the first-run guide, the
//  persisted circle radius, shutter → lock → half-second average → review, the
//  capture timeout, retake, circle movement, card circles, and the
//  light level. A fake frame source stands in for the camera, and the capture
//  timeout is recorded and fired by the test, never slept.
//

//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

import AVFoundation
import CoreGraphics
import Foundation
import Testing
@testable import SpoolKid

// MARK: - Test doubles

/// Records the camera calls the model makes and delivers frames on demand.
@MainActor
final class FakeFrameSource: ColorCaptureFrameSource {
    var onFrame: ((ColorCaptureFrame) -> Void)?
    let previewSession: AVCaptureSession? = nil
    var wantsFullFrames = false
    var detectsCards = true

    private(set) var startCount = 0
    private(set) var stopCount = 0
    var startCalled: Bool { startCount > 0 }
    var stopCalled: Bool { stopCount > 0 }
    private(set) var lockCallCount = 0
    private(set) var unlockCalled = false
    private var lockCompletion: (@MainActor (TimeInterval) -> Void)?

    func start() {
        startCount += 1
    }

    func stop() {
        stopCount += 1
    }

    func lockExposureAndWhiteBalance(completion: @escaping @MainActor (TimeInterval) -> Void) {
        lockCallCount += 1
        lockCompletion = completion
    }

    func unlockExposureAndWhiteBalance() {
        unlockCalled = true
    }

    /// Completes the pending lock, as the camera does with the first frame after it takes effect.
    func completeLock(at timestamp: TimeInterval) {
        lockCompletion?(timestamp)
    }

    func send(_ frame: ColorCaptureFrame) {
        onFrame?(frame)
    }
}

/// Holds the timeouts the model schedules, so a test fires them itself.
@MainActor
final class TimeoutRecorder {
    private(set) var delays: [TimeInterval] = []
    private var actions: [@MainActor () -> Void] = []

    func schedule(_ delay: TimeInterval, _ action: @escaping @MainActor () -> Void) {
        delays.append(delay)
        actions.append(action)
    }

    /// Runs the timeout scheduled by the shutter at `index` (0-based).
    func fire(_ index: Int) {
        actions[index]()
    }
}

// MARK: - Tests

@MainActor
struct ColorCaptureModelTests {

    private struct Rig {
        let model: ColorCaptureModel
        let source: FakeFrameSource
        let timeouts: TimeoutRecorder
        let defaults: UserDefaults
        let suiteName: String

        /// Deletes the suite this rig's defaults live in. Call with `defer` in each test.
        func removeDefaults() {
            defaults.removePersistentDomain(forName: suiteName)
        }
    }

    /// A model on its own defaults suite. Pass `suiteName` to reopen the same suite.
    private func makeRig(suiteName: String = "ColorCaptureModelTests-\(UUID().uuidString)") -> Rig {
        let defaults = UserDefaults(suiteName: suiteName)!
        let source = FakeFrameSource()
        let timeouts = TimeoutRecorder()
        let model = ColorCaptureModel(
            source: source,
            defaults: defaults,
            scheduleTimeout: { delay, action in timeouts.schedule(delay, action) })
        return Rig(model: model, source: source, timeouts: timeouts,
                   defaults: defaults, suiteName: suiteName)
    }

    private func uniformGrid(_ hex: String) -> PixelGrid {
        let color = LinearRGB(hex: hex)!
        return PixelGrid(width: 16, height: 16, pixels: Array(repeating: color, count: 16 * 16))
    }

    private func frame(_ grid: PixelGrid, at timestamp: TimeInterval, ev100: Double = 10,
                       candidates: [Quad]? = nil, image: CGImage? = nil) -> ColorCaptureFrame {
        ColorCaptureFrame(grid: grid, ev100: ev100, cardCandidates: candidates,
                          timestamp: timestamp, image: image)
    }

    /// Sends `count` frames of `grid` at 30 fps, starting at `start`.
    private func stream(_ grid: PixelGrid, from start: TimeInterval, count: Int,
                        to source: FakeFrameSource, ev100: Double = 10,
                        candidates: [Quad]? = nil) {
        for k in 0..<count {
            source.send(frame(grid, at: start + Double(k) / 30, ev100: ev100, candidates: candidates))
        }
    }

    /// Sends `LiveCircleTracker.confirmFrames` detection frames of `grid` from `start`, 0.2 s apart (live detection
    /// runs at about 5 fps), so a card the frames find is confirmed and shown.
    private func detect(_ grid: PixelGrid, at start: TimeInterval, candidates: [Quad], to source: FakeFrameSource) {
        for k in 0..<LiveCircleTracker.confirmFrames {
            source.send(frame(grid, at: start + Double(k) * 0.2, candidates: candidates))
        }
    }

    /// A rig in review: shutter, lock at t = 10, then a full half second of `hex`.
    private func reviewRig(hex: String = "D9622B") -> Rig {
        let rig = makeRig()
        rig.model.onAppear()
        rig.model.shutter()
        rig.source.completeLock(at: 10)
        stream(uniformGrid(hex), from: 10, count: 16, to: rig.source)
        return rig
    }

    /// 120×160 scene: the cast background with a three-band grey card, darkest band first.
    /// Copied from `ColorCaptureReadingTests`.
    private static func cardScene() -> PixelGrid {
        let width = 120, height = 160
        func casted(_ c: LinearRGB) -> LinearRGB {
            LinearRGB(r: min(c.r * 1.2, 1), g: c.g, b: min(c.b * 0.8, 1))
        }
        let background = casted(LinearRGB(hex: "D9622B")!)
        let bands = [0.02, 0.12, 0.60].map { casted(LinearRGB(r: $0, g: $0, b: $0)) }
        var pixels: [LinearRGB] = []
        pixels.reserveCapacity(width * height)
        for y in 0..<height {
            for x in 0..<width {
                let nx = (CGFloat(x) + 0.5) / CGFloat(width)
                let ny = (CGFloat(y) + 0.5) / CGFloat(height)
                var color = background
                if nx >= cardRect.minX, nx < cardRect.maxX, ny >= cardRect.minY, ny < cardRect.maxY {
                    let t = (nx - cardRect.minX) / cardRect.width
                    color = bands[min(Int(t * 3), 2)]
                }
                pixels.append(color)
            }
        }
        return PixelGrid(width: width, height: height, pixels: pixels)
    }

    private static let cardRect = CGRect(x: 0.05, y: 0.70, width: 0.40, height: 0.10)

    private static func quad(_ r: CGRect) -> Quad {
        Quad(topLeft: CGPoint(x: r.minX, y: r.minY),
             topRight: CGPoint(x: r.maxX, y: r.minY),
             bottomRight: CGPoint(x: r.maxX, y: r.maxY),
             bottomLeft: CGPoint(x: r.minX, y: r.maxY))
    }

    /// A 1×1 image, standing in for the review photo.
    private static func sampleImage() -> CGImage {
        let context = CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        return context.makeImage()!
    }

    // MARK: Guide and settings

    @Test func guideShowsOnlyFirstTime() {
        let first = makeRig()
        defer { first.removeDefaults() }
        #expect(first.model.showsGuide)
        first.model.dismissGuide()
        #expect(!first.model.showsGuide)

        let second = makeRig(suiteName: first.suiteName)
        #expect(!second.model.showsGuide)
    }

    @Test func circleRadiusPersistsAndClamps() {
        let first = makeRig()
        defer { first.removeDefaults() }
        #expect(first.model.circleRadius == 0.12)
        first.model.circleRadius = 0.5
        #expect(first.model.circleRadius == 0.30)

        let second = makeRig(suiteName: first.suiteName)
        #expect(second.model.circleRadius == 0.30)
    }

    @Test func firstFrameSetsImageSize() {
        let rig = makeRig()
        defer { rig.removeDefaults() }
        rig.model.onAppear()
        rig.source.send(frame(uniformGrid("D9622B"), at: 0))
        #expect(rig.model.imageSize == CGSize(width: 16, height: 16))
    }

    @Test func framesBeforeAppearAreIgnored() {
        let rig = makeRig()
        defer { rig.removeDefaults() }
        rig.source.send(frame(uniformGrid("D9622B"), at: 0))
        #expect(rig.model.imageSize == nil)
        #expect(rig.model.phase == .live)
    }

    // MARK: Capture

    @Test func shutterIgnoredWhenNotRunning() {
        let rig = makeRig()
        defer { rig.removeDefaults() }
        rig.model.shutter()
        #expect(rig.model.phase == .live)

        rig.model.onAppear()
        rig.model.onDisappear()
        rig.model.shutter()
        #expect(rig.model.phase == .live)
        #expect(rig.source.lockCallCount == 0)
        #expect(rig.timeouts.delays.isEmpty)
    }

    @Test func shutterLocksAndAveragesHalfSecond() {
        let rig = makeRig()
        defer { rig.removeDefaults() }
        rig.model.onAppear()
        rig.model.shutter()
        #expect(rig.model.phase == .capturing)
        #expect(rig.source.lockCallCount == 1)
        #expect(rig.source.wantsFullFrames)

        let grid = uniformGrid("D9622B")
        rig.source.completeLock(at: 10)
        stream(grid, from: 10, count: 15, to: rig.source)
        // Frames 10.0 through 10.467 span less than half a second.
        #expect(rig.model.phase == .capturing)
        // 10.5 completes the half second.
        rig.source.send(frame(grid, at: 10.5))
        #expect(rig.model.phase == .review)
        #expect(rig.model.reading?.rawHex == "D9622B")
        #expect(!rig.source.wantsFullFrames)
        #expect(!rig.source.unlockCalled)
    }

    @Test func framesBeforeLockAreIgnored() {
        let rig = makeRig()
        defer { rig.removeDefaults() }
        rig.model.onAppear()
        rig.model.shutter()

        // Before the lock is known, nothing is collected.
        stream(uniformGrid("000000"), from: 9, count: 30, to: rig.source)
        rig.source.completeLock(at: 10)
        // A frame older than the lock timestamp is still before the lock took effect.
        rig.source.send(frame(uniformGrid("000000"), at: 9.99))
        stream(uniformGrid("D9622B"), from: 10, count: 16, to: rig.source)

        #expect(rig.model.phase == .review)
        #expect(rig.model.reading?.rawHex == "D9622B")
    }

    @Test func captureTimesOutWithoutFrames() {
        let rig = makeRig()
        defer { rig.removeDefaults() }
        rig.model.onAppear()
        rig.model.shutter()
        rig.source.completeLock(at: 10)
        #expect(rig.timeouts.delays == [2.0])

        rig.timeouts.fire(0)
        #expect(rig.model.phase == .live)
        #expect(rig.source.unlockCalled)
        #expect(!rig.source.wantsFullFrames)
        #expect(rig.model.reading == nil)
    }

    @Test func captureTimeoutFinishesWithCollectedFrames() {
        let rig = makeRig()
        defer { rig.removeDefaults() }
        rig.model.onAppear()
        rig.model.shutter()
        rig.source.completeLock(at: 10)
        stream(uniformGrid("D9622B"), from: 10, count: 2, to: rig.source)
        #expect(rig.model.phase == .capturing)

        rig.timeouts.fire(0)
        #expect(rig.model.phase == .review)
        #expect(rig.model.reading?.rawHex == "D9622B")
    }

    @Test func staleTimeoutIgnoredAfterNewShutter() {
        let rig = makeRig()
        defer { rig.removeDefaults() }
        rig.model.onAppear()
        rig.model.shutter()
        rig.source.completeLock(at: 10)
        stream(uniformGrid("D9622B"), from: 10, count: 16, to: rig.source)
        #expect(rig.model.phase == .review)
        rig.model.retake()

        rig.model.shutter()
        #expect(rig.source.lockCallCount == 2)
        // The first shutter's timeout must not end the second capture.
        rig.timeouts.fire(0)
        #expect(rig.model.phase == .capturing)
    }

    @Test func shutterIgnoredWhileCapturing() {
        let rig = makeRig()
        defer { rig.removeDefaults() }
        rig.model.onAppear()
        rig.model.shutter()
        rig.model.shutter()
        #expect(rig.source.lockCallCount == 1)
        #expect(rig.timeouts.delays.count == 1)
    }

    @Test func captureKeepsLastImage() {
        let rig = makeRig()
        defer { rig.removeDefaults() }
        rig.model.onAppear()
        rig.model.shutter()
        rig.source.completeLock(at: 10)
        let grid = uniformGrid("D9622B")
        rig.source.send(frame(grid, at: 10, image: Self.sampleImage()))
        // Later frames without an image must not clear the kept one.
        for k in 1...15 {
            rig.source.send(frame(grid, at: 10 + Double(k) / 30))
        }
        #expect(rig.model.phase == .review)
        #expect(rig.model.frozenImage != nil)
    }

    @Test func reviewIgnoresFrames() {
        let rig = reviewRig()
        defer { rig.removeDefaults() }
        stream(uniformGrid("000000"), from: 20, count: 30, to: rig.source)
        #expect(rig.model.phase == .review)
        #expect(rig.model.reading?.rawHex == "D9622B")
    }

    @Test func disappearStopsCameraAndDropsCapture() {
        let rig = makeRig()
        defer { rig.removeDefaults() }
        rig.model.onAppear()
        rig.model.shutter()
        rig.model.onDisappear()

        #expect(rig.source.stopCalled)
        #expect(!rig.source.wantsFullFrames)
        #expect(rig.model.phase == .live)
        // A lock that completes after leaving the screen does nothing.
        rig.source.completeLock(at: 10)
        stream(uniformGrid("D9622B"), from: 10, count: 16, to: rig.source)
        #expect(rig.model.phase == .live)
    }

    @Test func cameraStopsInReviewAndRestartsOnRetake() {
        let rig = makeRig()
        defer { rig.removeDefaults() }
        rig.model.onAppear()
        #expect(rig.source.startCount == 1)
        rig.model.shutter()
        rig.source.completeLock(at: 10)
        stream(uniformGrid("D9622B"), from: 10, count: 16, to: rig.source)
        #expect(rig.model.phase == .review)
        #expect(rig.source.stopCount == 1)

        // Leaving and coming back to a review does not start the camera.
        rig.model.onDisappear()
        rig.model.onAppear()
        #expect(rig.source.startCount == 1)

        rig.model.retake()
        #expect(rig.source.startCount == 2)
        #expect(rig.model.phase == .live)
    }

    @Test func retakeClearsTheLiveCircles() {
        let rig = cardReviewRig()
        defer { rig.removeDefaults() }
        #expect(!rig.model.detectedCircles.isEmpty)
        rig.model.retake()
        #expect(rig.model.detectedCircles.isEmpty)
    }

    // MARK: Review

    /// Maps the 16 × 16 frozen image onto a 160 × 160 view, so the image fills the view:
    /// the fingertip radius is 0.1375 and the sample circle's radius is 0.12.
    private func mapped(_ rig: Rig) -> Rig {
        rig.model.mapping = AspectFillMapping(viewSize: CGSize(width: 160, height: 160),
                                              imageSize: CGSize(width: 16, height: 16))
        return rig
    }

    private func circle(_ rig: Rig, _ role: PatchRole) -> PatchCircle? {
        rig.model.circles.first { $0.role == role }
    }

    private func isNear(_ point: CGPoint, x: Double, y: Double) -> Bool {
        abs(Double(point.x) - x) < 1e-6 && abs(Double(point.y) - y) < 1e-6
    }

    /// Live frames with the card in `cardScene`, then a shutter and a full half second in review.
    private func cardReviewRig() -> Rig {
        let rig = makeRig()
        rig.model.onAppear()
        let scene = Self.cardScene()
        detect(scene, at: 0, candidates: [Self.quad(Self.cardRect)], to: rig.source)
        rig.model.shutter()
        rig.source.completeLock(at: 1)
        stream(scene, from: 1, count: 16, to: rig.source)
        return rig
    }

    @Test func retakeReturnsToLiveAndUnlocks() {
        let rig = reviewRig()
        defer { rig.removeDefaults() }
        rig.model.retake()

        #expect(rig.model.phase == .live)
        #expect(rig.source.unlockCalled)
        #expect(rig.model.reading == nil)
        #expect(rig.model.frozenImage == nil)
    }

    @Test func circleCenterIsClamped() {
        let rig = reviewRig()
        defer { rig.removeDefaults() }
        rig.model.moveCircle(to: CGPoint(x: 1.4, y: -0.2))
        #expect(rig.model.circleCenter == CGPoint(x: 1, y: 0))
    }

    @Test func shutterCarriesDetectedCirclesIntoReview() {
        let rig = makeRig()
        defer { rig.removeDefaults() }
        rig.model.onAppear()
        let scene = Self.cardScene()
        detect(scene, at: 0, candidates: [Self.quad(Self.cardRect)], to: rig.source)
        #expect(rig.model.detectedCircles.count == 3)
        #expect(rig.model.circles.isEmpty)

        rig.model.shutter()
        rig.source.completeLock(at: 1)
        stream(scene, from: 1, count: 16, to: rig.source)
        #expect(rig.model.phase == .review)
        #expect(!rig.model.circles.isEmpty)
        #expect(rig.model.circles == rig.model.detectedCircles)
    }

    @Test func stripCardGivesThreeCirclesWithRoles() {
        let rig = makeRig()
        defer { rig.removeDefaults() }
        rig.model.onAppear()
        // Bands run left to right darkest first, so black is on the left band.
        detect(Self.cardScene(), at: 0, candidates: [Self.quad(Self.cardRect)], to: rig.source)

        let circles = rig.model.detectedCircles
        #expect(Set(circles.map(\.role)) == [.white, .grey, .black])
        // No mapping yet: the fingertip radius is the fixed fallback, which caps every circle.
        #expect(circles.allSatisfy { $0.radius <= 0.03 })
        let bandWidth = Self.cardRect.width / 3
        for (index, role) in [PatchRole.black, .grey, .white].enumerated() {
            let band = CGRect(x: Self.cardRect.minX + bandWidth * Double(index), y: Self.cardRect.minY,
                              width: bandWidth, height: Self.cardRect.height)
            #expect(circles.first { $0.role == role }.map { band.contains($0.center) } == true)
        }
    }

    @Test func addCircleUsesItsRoleSlot() {
        let rig = mapped(reviewRig())
        defer { rig.removeDefaults() }
        rig.model.addCircle(.white)
        rig.model.addCircle(.black)

        let white = circle(rig, .white)
        #expect(white.map { isNear($0.center, x: 0.25, y: 0.8) } == true)
        #expect(white?.radius == rig.model.fingertipRadius)
        #expect(circle(rig, .black).map { isNear($0.center, x: 0.75, y: 0.8) } == true)
        #expect(circle(rig, .grey) == nil)
    }

    @Test func addCircleSkipsSlotOverSample() {
        let rig = mapped(reviewRig())
        defer { rig.removeDefaults() }
        // The sample now covers the white slot and reaches the grey one; black is the first clear slot.
        rig.model.moveCircle(to: CGPoint(x: 0.25, y: 0.8))
        rig.model.addCircle(.white)

        #expect(circle(rig, .white).map { isNear($0.center, x: 0.75, y: 0.8) } == true)
    }

    @Test func addExistingRoleIsIgnored() {
        let rig = mapped(reviewRig())
        defer { rig.removeDefaults() }
        rig.model.addCircle(.white)
        rig.model.moveCircle(.white, to: CGPoint(x: 0.3, y: 0.3))
        rig.model.addCircle(.white)

        #expect(rig.model.circles.count == 1)
        #expect(circle(rig, .white).map { isNear($0.center, x: 0.3, y: 0.3) } == true)
    }

    @Test func relabelToTakenRoleSwaps() {
        let rig = mapped(reviewRig())
        defer { rig.removeDefaults() }
        rig.model.addCircle(.white)
        rig.model.addCircle(.black)

        rig.model.relabelCircle(.white, as: .black)
        #expect(circle(rig, .black).map { isNear($0.center, x: 0.25, y: 0.8) } == true)
        #expect(circle(rig, .white).map { isNear($0.center, x: 0.75, y: 0.8) } == true)

        rig.model.relabelCircle(.white, as: .grey)
        #expect(circle(rig, .white) == nil)
        #expect(circle(rig, .grey) != nil)
        #expect(rig.model.circles.count == 2)
    }

    @Test func removeCircleClearsCorrection() {
        let rig = cardReviewRig()
        defer { rig.removeDefaults() }
        #expect(rig.model.phase == .review)
        #expect(rig.model.reading?.correctedHex != nil)

        for role in PatchRole.allCases {
            rig.model.removeCircle(role)
        }
        #expect(rig.model.circles.isEmpty)
        #expect(rig.model.reading?.correctedHex == nil)
        #expect(rig.model.reading?.rawHex != nil)
    }

    @Test func moveCircleIsClampedToVisibleRect() {
        let rig = mapped(reviewRig())
        defer { rig.removeDefaults() }
        rig.model.addCircle(.grey)
        rig.model.moveCircle(.grey, to: CGPoint(x: 1.4, y: -0.2))

        // The whole circle of radius 0.1375 stays inside the image.
        #expect(circle(rig, .grey).map { isNear($0.center, x: 1 - 0.1375, y: 0.1375) } == true)
    }

    /// A mapping that shows only the middle half of the image's height (y 0.25...0.75).
    private func halfHeightMapping(_ model: ColorCaptureModel) -> AspectFillMapping {
        let image = model.imageSize ?? CGSize(width: 16, height: 16)
        return AspectFillMapping(viewSize: CGSize(width: 160, height: 80 * image.height / image.width), imageSize: image)
    }

    @Test func detectedCircleOutsideTheReviewPhotoIsPulledInside() {
        let rig = cardReviewRig()
        defer { rig.removeDefaults() }
        // The view shows only y 0.25...0.75; the detected circles sit at y 0.75, half outside it.
        rig.model.mapping = halfHeightMapping(rig.model)

        let visible = rig.model.mapping!.visibleImageRect
        #expect(rig.model.circles.count == 3)
        let size = rig.model.imageSize!
        for circle in rig.model.circles {
            // A radius is a fraction of the width, so it spans radius / aspect of the height.
            let reach = circle.radius * Double(size.width / size.height)
            #expect(Double(circle.center.y) + reach <= Double(visible.maxY) + 1e-9)
            #expect(Double(circle.center.y) - reach >= Double(visible.minY) - 1e-9)
        }
    }

    @Test func circlesAreClampedOnlyWhenTheReviewMappingArrives() {
        let rig = makeRig()
        defer { rig.removeDefaults() }
        rig.model.onAppear()
        let scene = Self.cardScene()
        detect(scene, at: 0, candidates: [Self.quad(Self.cardRect)], to: rig.source)
        rig.model.mapping = halfHeightMapping(rig.model)   // the live mapping
        rig.model.shutter()
        rig.source.completeLock(at: 1)
        stream(scene, from: 1, count: 16, to: rig.source)

        #expect(rig.model.phase == .review)
        let size = rig.model.imageSize!
        let aspect = Double(size.width / size.height)
        func outsideLive(_ c: PatchCircle) -> Bool { Double(c.center.y) + c.radius * aspect > 0.75 + 1e-9 }
        // Starting review does not clamp to the live mapping.
        let started = rig.model.circles
        #expect(started.contains(where: outsideLive))

        // A review mapping that shows the whole image leaves them where they are.
        rig.model.mapping = AspectFillMapping(viewSize: size, imageSize: size)
        #expect(rig.model.circles == started)

        // A review mapping that crops the bottom pulls them inside it.
        rig.model.mapping = halfHeightMapping(rig.model)
        #expect(rig.model.circles.allSatisfy { !outsideLive($0) })
    }

    @Test func retakeClearsCircles() {
        let rig = mapped(reviewRig())
        defer { rig.removeDefaults() }
        rig.model.addCircle(.white)
        rig.model.addCircle(.black)
        rig.model.retake()

        #expect(rig.model.circles.isEmpty)
    }

    @Test func circleEditsIgnoredOutsideReview() {
        let rig = makeRig()
        defer { rig.removeDefaults() }
        rig.model.onAppear()

        rig.model.addCircle(.white)
        rig.model.moveCircle(.white, to: CGPoint(x: 0.3, y: 0.3))
        rig.model.relabelCircle(.white, as: .grey)
        rig.model.removeCircle(.white)
        #expect(rig.model.circles.isEmpty)

        // Edits during the capture do not reach the review either.
        rig.model.shutter()
        rig.model.addCircle(.black)
        rig.source.completeLock(at: 10)
        stream(uniformGrid("D9622B"), from: 10, count: 16, to: rig.source)
        #expect(rig.model.phase == .review)
        #expect(rig.model.circles.isEmpty)
    }

    @Test func cardDetectionRunsOnlyInLive() {
        let rig = makeRig()
        defer { rig.removeDefaults() }
        #expect(rig.source.detectsCards)
        rig.model.onAppear()
        #expect(rig.source.detectsCards)

        rig.model.shutter()
        #expect(!rig.source.detectsCards)
        rig.source.completeLock(at: 10)
        stream(uniformGrid("D9622B"), from: 10, count: 16, to: rig.source)
        #expect(rig.model.phase == .review)
        #expect(!rig.source.detectsCards)

        rig.model.retake()
        #expect(rig.source.detectsCards)
    }

    // MARK: Card detection and light

    @Test func cardHoldsForOneSecondWithoutAcceptance() {
        let rig = makeRig()
        defer { rig.removeDefaults() }
        rig.model.onAppear()
        let scene = Self.cardScene()
        let card = Self.quad(Self.cardRect)

        detect(scene, at: 0, candidates: [card], to: rig.source)
        rig.source.send(frame(scene, at: 0.9, candidates: []))
        #expect(rig.model.detectedCircles.count == 3)

        rig.source.send(frame(scene, at: 1.6, candidates: []))
        #expect(rig.model.detectedCircles.isEmpty)
    }

    @Test func cardHoldKeptAcrossNilCandidateFrames() {
        let rig = makeRig()
        defer { rig.removeDefaults() }
        rig.model.onAppear()
        let scene = Self.cardScene()
        let card = Self.quad(Self.cardRect)

        detect(scene, at: 0, candidates: [card], to: rig.source)
        // Detection did not run on these frames; they fall well inside the hold.
        stream(scene, from: 0.3, count: 20, to: rig.source)
        #expect(rig.model.detectedCircles.count == 3)
    }

    @Test func cardHoldExpiresOnNilCandidateFrames() {
        let rig = makeRig()
        defer { rig.removeDefaults() }
        rig.model.onAppear()
        let scene = Self.cardScene()
        let card = Self.quad(Self.cardRect)

        detect(scene, at: 0, candidates: [card], to: rig.source)
        // Only nil-candidate frames follow, past the one-second hold.
        stream(scene, from: 0.5, count: 40, to: rig.source)
        #expect(rig.model.detectedCircles.isEmpty)
    }

    @Test(arguments: [(Float(0.32), 3), (Float(3.0), 0)])
    func liveCirclesFarBehindTheFilamentAreDroppedByDepth(cardDepth: Float, expected: Int) {
        let rig = makeRig()
        defer { rig.removeDefaults() }
        rig.model.onAppear()
        // The filament under the sample circle at 0.30 m, the card at `cardDepth`.
        let width = 12, height = 16
        var meters = [Float](repeating: 0.30, count: width * height)
        for y in 0..<height {
            for x in 0..<width {
                let point = CGPoint(x: (Double(x) + 0.5) / Double(width), y: (Double(y) + 0.5) / Double(height))
                if Self.cardRect.insetBy(dx: -0.05, dy: -0.05).contains(point) { meters[y * width + x] = cardDepth }
            }
        }
        let depth = DepthMap(width: width, height: height, source: "Test camera, absolute, high", meters: meters)
        for k in 0..<LiveCircleTracker.confirmFrames {
            var next = frame(Self.cardScene(), at: Double(k) * 0.2, candidates: [Self.quad(Self.cardRect)])
            next.depth = depth
            rig.source.send(next)
        }
        #expect(rig.model.detectedCircles.count == expected)
    }

    @Test func patchUnderTheSampleCircleIsNotDetected() {
        let rig = makeRig()
        defer { rig.removeDefaults() }
        rig.model.onAppear()
        let card = Self.quad(Self.cardRect)
        // At the default radius the card is clear of the circle and all three bands are found.
        detect(Self.cardScene(), at: 0, candidates: [card], to: rig.source)
        #expect(rig.model.detectedCircles.count == 3)
        rig.model.circleRadius = 0.30
        detect(Self.cardScene(), at: 2, candidates: [card], to: rig.source)
        // The large circle reaches the white band (the right one): it is skipped, the others stay.
        #expect(rig.model.detectedCircles.count == 2)
        #expect(rig.model.detectedCircles.allSatisfy { $0.center.x < Self.cardRect.minX + Self.cardRect.width * 2 / 3 })
    }

    @Test func lightLevelFollowsFrames() {
        let rig = makeRig()
        defer { rig.removeDefaults() }
        rig.model.onAppear()
        let grid = uniformGrid("D9622B")

        stream(grid, from: 0, count: 31, to: rig.source, ev100: 3)
        #expect(rig.model.lightLevel == .tooDark)

        stream(grid, from: 31.0 / 30.0, count: 62, to: rig.source, ev100: 9)
        #expect(rig.model.lightLevel == .ok)
    }

    // MARK: Zoom

    @Test func zoomDoesNotChangeReading() {
        let rig = mapped(reviewRig())
        defer { rig.removeDefaults() }
        let before = rig.model.reading
        rig.model.setZoom(3, pan: CGSize(width: 40, height: -30))

        #expect(rig.model.zoom == 3)
        #expect(rig.model.reading == before)
    }

    @Test func circlePlacedZoomedKeepsImageRadiusAtOneX() {
        let rig = mapped(reviewRig())
        defer { rig.removeDefaults() }
        rig.model.setZoom(5, pan: .zero)
        rig.model.addCircle(.white)
        let radius = circle(rig, .white)?.radius
        rig.model.resetZoom()

        #expect(circle(rig, .white)?.radius == radius)
        // 22 pt at 5x on a 16 px image shown at 10 pt per pixel: 22 / (10 * 5) / 16.
        #expect(abs((radius ?? 0) - 0.0275) < 1e-9)
    }

    @Test func zoomDoesNotMoveCircles() {
        let rig = mapped(reviewRig())
        defer { rig.removeDefaults() }
        rig.model.addCircle(.white)
        rig.model.moveCircle(.white, to: CGPoint(x: 0.1, y: 0.1))
        let before = rig.model.circles
        rig.model.setZoom(5, pan: CGSize(width: 300, height: 300))
        rig.model.setZoom(2, pan: .zero)

        #expect(rig.model.circles == before)
    }

    @Test func circleMovedZoomedStaysInTheVisiblePart() {
        let rig = mapped(reviewRig())
        defer { rig.removeDefaults() }
        rig.model.addCircle(.white)
        rig.model.setZoom(2, pan: .zero)
        rig.model.moveCircle(.white, to: CGPoint(x: 0, y: 0))

        // The visible part is 0.25...0.75; the circle's centre is a radius inside it.
        let c = circle(rig, .white)
        #expect(c.map { Double($0.center.x) >= 0.25 + $0.radius - 1e-9 } == true)
    }

    @Test func pinchKeepsTheAnchorFixed() {
        let rig = mapped(reviewRig())
        defer { rig.removeDefaults() }
        let anchor = CGPoint(x: 120, y: 40)
        let under = rig.model.zoomedMapping!.imagePoint(fromView: anchor)
        rig.model.pinchZoom(startZoom: 1, startPan: .zero, scale: 3, anchor: anchor)
        let after = rig.model.zoomedMapping!.imagePoint(fromView: anchor)

        #expect(rig.model.zoom == 3)
        #expect(abs(after.x - under.x) < 1e-9 && abs(after.y - under.y) < 1e-9)
    }

    @Test func zoomIsLimitedToOneToFive() {
        let rig = mapped(reviewRig())
        defer { rig.removeDefaults() }
        rig.model.setZoom(9, pan: .zero)
        #expect(rig.model.zoom == 5)
        rig.model.setZoom(0.2, pan: .zero)
        #expect(rig.model.zoom == 1)
    }

    @Test func retakeResetsZoom() {
        let rig = mapped(reviewRig())
        defer { rig.removeDefaults() }
        rig.model.setZoom(4, pan: CGSize(width: 20, height: 20))
        rig.model.retake()

        #expect(rig.model.zoom == 1)
        #expect(rig.model.pan == .zero)
    }

    @Test func zoomIgnoredOutsideReview() {
        let rig = makeRig()
        defer { rig.removeDefaults() }
        rig.model.onAppear()
        rig.model.setZoom(3, pan: .zero)

        #expect(rig.model.zoom == 1)
    }

    @Test func panIsReclampedWhenTheMappingChanges() {
        let rig = mapped(reviewRig())
        defer { rig.removeDefaults() }
        rig.model.setZoom(2, pan: CGSize(width: 70, height: 70))
        #expect(rig.model.pan == CGSize(width: 70, height: 70))
        // A smaller view: 2x of a 16 px image at 5 pt per pixel is 160 pt, so the limit is 40.
        rig.model.mapping = AspectFillMapping(viewSize: CGSize(width: 80, height: 80), imageSize: CGSize(width: 16, height: 16))

        #expect(rig.model.pan == CGSize(width: 40, height: 40))
    }
}
