//
//  ColorCaptureModel.swift
//  SpoolKid
//
//  Purpose: Capture state for camera color capture. Runs the live preview,
//  detects a reference card, judges the light level, and on shutter locks
//  exposure and white balance, averages half a second of frames into a frozen
//  grid, and reads the sample circle from it. Holds the review state until the
//  user retakes or leaves the screen.
//

//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

import AVFoundation
import Combine
import CoreGraphics
import Foundation

// MARK: - ColorCaptureModel

@MainActor
final class ColorCaptureModel: ObservableObject {

    enum Phase: Equatable {
        case live
        case capturing
        case review
    }

    static let radiusRange: ClosedRange<Double> = 0.04...0.30
    private static let defaultCircleRadius = 0.12
    /// Frames are averaged over at least this many seconds after the lock takes effect.
    private static let captureSpan: TimeInterval = 0.5
    /// A shutter that has not produced a finished capture by then is abandoned or finished early.
    private static let captureTimeout: TimeInterval = 2.0
    private static let fingertipViewLength: CGFloat = 22
    private static let fallbackFingertipRadius = 0.03
    /// Rows, as fractions of the visible image height, where a new card circle is tried.
    private static let slotRows = [0.8, 0.65]

    @Published private(set) var phase: Phase = .live {
        didSet { source.detectsCards = phase == .live }
    }
    /// Sample circle radius as a fraction of the view width. Persisted on set.
    @Published var circleRadius: Double {
        didSet {
            let clamped = Self.clampedRadius(circleRadius)
            if clamped != circleRadius {
                circleRadius = clamped
            }
            defaults.set(circleRadius, forKey: AppConfig.colorCaptureCircleRadiusKey)
            refreshReading()
        }
    }
    @Published private(set) var lightLevel: LightLevel = .ok
    /// The card circles the latest live frames read; kept briefly when a frame finds none.
    @Published private(set) var detectedCircles: [PatchCircle] = []
    /// The card circles in review: `detectedCircles` at the shutter, then the user's edits.
    @Published private(set) var circles: [PatchCircle] = []
    @Published var showsGuide: Bool
    @Published private(set) var frozenImage: CGImage?
    @Published private(set) var reading: ColorCaptureReading?
    /// Normalized sample circle center; (0.5, 0.5) from every shutter.
    @Published private(set) var circleCenter = CGPoint(x: 0.5, y: 0.5)
    /// Size of the frames, set from the first frame.
    @Published private(set) var imageSize: CGSize?

    /// Set by the view from its size and the image size. Maps the circle radius
    /// from view points to image pixels.
    var mapping: AspectFillMapping? {
        didSet {
            guard oldValue != mapping else { return }
            // The review photo area settles after layout; keep the circles on the photo. Only in
            // review: the live mapping is the full-screen preview, not the review crop.
            if phase == .review { clampCirclesToVisibleRect() }
            if let mapping, zoom > 1 {
                pan = AspectFillMapping.clampedPan(pan, zoom: zoom, viewSize: mapping.viewSize, imageSize: mapping.imageSize)
            }
            refreshReading()
        }
    }

    /// Review photo zoom (1...5) and pan in view points; both reset on retake.
    @Published private(set) var zoom: Double = 1
    @Published private(set) var pan: CGSize = .zero

    static let zoomRange: ClosedRange<Double> = 1...5

    /// `mapping` with the review zoom and pan: what the user sees.
    var zoomedMapping: AspectFillMapping? {
        guard let mapping else { return nil }
        return AspectFillMapping(viewSize: mapping.viewSize, imageSize: mapping.imageSize, zoom: zoom, pan: pan)
    }

    /// The camera's session, for the live preview layer.
    var previewSession: AVCaptureSession? { source.previewSession }

    /// A new card circle's radius: 22 pt across the view, or a fixed fraction without a mapping.
    var fingertipRadius: Double {
        guard let mapping = zoomedMapping else { return Self.fallbackFingertipRadius }
        return mapping.imageWidthFraction(fromViewLength: Self.fingertipViewLength)
    }

    private let source: ColorCaptureFrameSource
    private let defaults: UserDefaults
    private let scheduleTimeout: @MainActor (TimeInterval, @escaping @MainActor () -> Void) -> Void

    private var isRunning = false
    private var smoother = LightLevelSmoother()
    /// Advanced at every shutter, abandon and disappearance, so stale callbacks are ignored.
    private var captureGeneration = 0
    private var lockTimestamp: TimeInterval?
    private var collectedGrids: [PixelGrid] = []
    private var collectedImage: CGImage?
    private var collectionStart: TimeInterval?
    private var tracker = LiveCircleTracker()
    private var frozenGrid: PixelGrid?
    #if DEBUG
    /// Whether the camera runs with depth (the live view's Depth switch).
    @Published private(set) var usesDepth = ColorCaptureCamera.usesDepthByDefault && ColorCaptureDepth.device != nil
    #endif

    init(
        source: ColorCaptureFrameSource,
        defaults: UserDefaults = .standard,
        scheduleTimeout: @escaping @MainActor (TimeInterval, @escaping @MainActor () -> Void) -> Void = { delay, action in
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(delay))
                action()
            }
        }
    ) {
        self.source = source
        self.defaults = defaults
        self.scheduleTimeout = scheduleTimeout
        self.showsGuide = !defaults.bool(forKey: AppConfig.colorCaptureGuideSeenKey)
        let stored = defaults.object(forKey: AppConfig.colorCaptureCircleRadiusKey) as? Double
        self.circleRadius = Self.clampedRadius(stored ?? Self.defaultCircleRadius)
        source.detectsCards = true
        source.onFrame = { [weak self] frame in
            self?.handle(frame)
        }
    }

    // MARK: - Lifecycle

    /// Starts the camera, unless a review is showing: a review needs no camera.
    func onAppear() {
        guard !isRunning else { return }
        isRunning = true
        if phase != .review { source.start() }
    }

    /// Stops the camera, which also unlocks exposure. A capture in progress is dropped;
    /// a review is kept, so the user can still retake it after coming back.
    func onDisappear() {
        guard isRunning else { return }
        isRunning = false
        captureGeneration += 1
        if phase == .capturing {
            resetCollection()
            phase = .live
        }
        source.wantsFullFrames = false
        source.stop()
    }

    func dismissGuide() {
        defaults.set(true, forKey: AppConfig.colorCaptureGuideSeenKey)
        showsGuide = false
    }

    // MARK: - Actions

    /// Starts a capture from live preview. Ignored outside `.live`, and while the camera is stopped.
    func shutter() {
        guard isRunning, phase == .live else { return }
        captureGeneration += 1
        let generation = captureGeneration
        circleCenter = CGPoint(x: 0.5, y: 0.5)
        phase = .capturing
        source.wantsFullFrames = true
        source.lockExposureAndWhiteBalance { [weak self] timestamp in
            self?.lockCompleted(at: timestamp, generation: generation)
        }
        scheduleTimeout(Self.captureTimeout) { [weak self] in
            self?.captureTimedOut(generation: generation)
        }
    }

    /// Discards the review and returns to live preview, unlocking exposure and white balance and
    /// restarting the camera. Also clears the review's card circles.
    func retake() {
        guard phase == .review else { return }
        source.unlockExposureAndWhiteBalance()
        circles = []
        frozenGrid = nil
        frozenImage = nil
        reading = nil
        resetZoom()
        tracker = LiveCircleTracker()
        detectedCircles = []
        phase = .live
        if isRunning { source.start() }
    }

    /// Zooms and pans the review photo; zoom is limited to 1...5 and pan keeps the photo covering the view.
    /// Circles stay where they are in the image and the reading is unchanged.
    func setZoom(_ zoom: Double, pan: CGSize) {
        guard phase == .review, zoom.isFinite else { return }
        let newZoom = min(max(zoom, Self.zoomRange.lowerBound), Self.zoomRange.upperBound)
        var newPan = CGSize.zero
        if let mapping {
            newPan = AspectFillMapping.clampedPan(pan, zoom: newZoom, viewSize: mapping.viewSize, imageSize: mapping.imageSize)
        }
        self.zoom = newZoom
        self.pan = newPan
    }

    /// Zooms from the state a pinch began in, keeping the image point under `anchor` (view points) fixed.
    func pinchZoom(startZoom: Double, startPan: CGSize, scale: Double, anchor: CGPoint) {
        guard let mapping, startZoom > 0, scale.isFinite else { return }
        let newZoom = min(max(startZoom * scale, Self.zoomRange.lowerBound), Self.zoomRange.upperBound)
        let ratio = newZoom / startZoom
        let ax = Double(anchor.x) - Double(mapping.viewSize.width) / 2
        let ay = Double(anchor.y) - Double(mapping.viewSize.height) / 2
        setZoom(newZoom, pan: CGSize(width: ax - ratio * (ax - Double(startPan.width)),
                                     height: ay - ratio * (ay - Double(startPan.height))))
    }

    /// Back to 1x with no pan.
    func resetZoom() {
        zoom = 1
        pan = .zero
    }

    /// Moves the sample circle in review, clamped to the image.
    func moveCircle(to point: CGPoint) {
        guard phase == .review else { return }
        circleCenter = CGPoint(x: min(max(point.x, 0), 1), y: min(max(point.y, 0), 1))
        refreshReading()
    }

    /// Adds the card circle for `role` in review, in the first slot that clears the sample
    /// circle and the other card circles. Ignored when the role already has a circle.
    func addCircle(_ role: PatchRole) {
        guard phase == .review, !circles.contains(where: { $0.role == role }) else { return }
        let rect = zoomedVisibleRect
        let aspect = imageAspect
        let radius = fingertipRadius
        let slots = Self.slotCenters(for: role, in: rect).map {
            PatchCircle(center: $0, radius: radius, role: role).clamped(to: rect, imageAspect: aspect)
        }
        let free = slots.first { slot in
            !overlapsSample(slot.center, radius: radius, imageAspect: aspect)
                && !circles.contains { $0.overlaps(center: slot.center, radiusFraction: radius, imageAspect: aspect) }
        }
        circles.append(free ?? slots[0])
        refreshReading()
    }

    /// Moves the card circle for `role` in review, clamped so the whole circle lies in the visible image.
    func moveCircle(_ role: PatchRole, to center: CGPoint) {
        guard phase == .review, let index = circles.firstIndex(where: { $0.role == role }) else { return }
        var moved = circles[index]
        moved.center = center
        circles[index] = moved.clamped(to: zoomedVisibleRect, imageAspect: imageAspect)
        refreshReading()
    }

    /// Gives the circle for `role` the role `newRole`. When `newRole` is held, the two swap.
    func relabelCircle(_ role: PatchRole, as newRole: PatchRole) {
        guard phase == .review, role != newRole,
              let from = circles.firstIndex(where: { $0.role == role }) else { return }
        if let to = circles.firstIndex(where: { $0.role == newRole }) {
            circles[to].role = role
        }
        circles[from].role = newRole
        refreshReading()
    }

    /// Removes the card circle for `role` in review.
    func removeCircle(_ role: PatchRole) {
        guard phase == .review else { return }
        circles.removeAll { $0.role == role }
        refreshReading()
    }

    // MARK: - Frames

    private func handle(_ frame: ColorCaptureFrame) {
        guard isRunning else { return }
        if imageSize == nil {
            imageSize = CGSize(width: frame.grid.width, height: frame.grid.height)
        }
        switch phase {
        case .review:
            return
        case .live:
            ingestLight(frame)
            detectCard(in: frame)
        case .capturing:
            ingestLight(frame)
            collect(frame)
        }
    }

    private func ingestLight(_ frame: ColorCaptureFrame) {
        lightLevel = smoother.add(ev100: frame.ev100, at: frame.timestamp)
    }

    /// Looks for card circles around the card outlines Vision found, drops those the frame's depth puts
    /// well nearer or farther than the filament under the sample circle, and shows the rest through
    /// `LiveCircleTracker`: a set appears once several frames in a row found it, stays put while
    /// frames agree, and clears a second after the last agreeing frame. Frames with nil candidates
    /// (detection did not run) only advance the hold. Regions with any pixel inside the live sample
    /// circle are not offered: it might be the filament. `detectedCircles` is published only when it changes.
    private func detectCard(in frame: ColorCaptureFrame) {
        let shown: [PatchCircle]
        if let anchors = frame.cardCandidates {
            let sampleCenter = CGPoint(x: 0.5, y: 0.5)
            var found = CardPatchFinder.circles(
                in: frame.grid, anchors: anchors, sampleCenter: sampleCenter,
                sampleRadiusFraction: sampleRadiusFraction, maxRadiusFraction: fingertipRadius)
            if let depth = frame.depth {
                found = ColorCaptureDepth.circlesNearSample(
                    found, depth: depth, sampleCenter: sampleCenter, sampleRadiusFraction: sampleRadiusFraction)
            }
            let aspect = Double(frame.grid.height) / Double(max(frame.grid.width, 1))
            shown = tracker.update(found: found, at: frame.timestamp, imageAspect: aspect)
        } else {
            shown = tracker.tick(at: frame.timestamp)
        }
        if detectedCircles != shown { detectedCircles = shown }
    }

    /// Collects frames from the lock onward. Frames before the lock took effect carry
    /// the old exposure and are not used.
    private func collect(_ frame: ColorCaptureFrame) {
        guard let lockTimestamp, frame.timestamp >= lockTimestamp else { return }
        if collectionStart == nil {
            collectionStart = frame.timestamp
        }
        collectedGrids.append(frame.grid)
        if let image = frame.image {
            collectedImage = image
        }
        if let start = collectionStart, frame.timestamp - start >= Self.captureSpan {
            finishCapture()
        }
    }

    private func lockCompleted(at timestamp: TimeInterval, generation: Int) {
        guard generation == captureGeneration, phase == .capturing, lockTimestamp == nil else { return }
        lockTimestamp = timestamp
    }

    private func captureTimedOut(generation: Int) {
        guard generation == captureGeneration, phase == .capturing else { return }
        if collectedGrids.isEmpty {
            abandonCapture()
        } else {
            finishCapture()
        }
    }

    // MARK: - Capture end

    private func finishCapture() {
        guard let averaged = PixelGrid.average(collectedGrids) else {
            abandonCapture()
            return
        }
        frozenGrid = averaged
        frozenImage = collectedImage
        circles = detectedCircles
        resetCollection()
        source.wantsFullFrames = false
        // The review reads the frozen grid only: the camera is stopped until a retake, so it does not
        // run (and warm the phone) while the user edits the circles.
        source.stop()
        phase = .review
        refreshReading()
    }

    /// Nothing was collected: unlock and return to live preview.
    private func abandonCapture() {
        resetCollection()
        source.wantsFullFrames = false
        source.unlockExposureAndWhiteBalance()
        phase = .live
    }

    private func resetCollection() {
        lockTimestamp = nil
        collectedGrids = []
        collectedImage = nil
        collectionStart = nil
    }

    #if DEBUG
    /// Whether the Depth switch shows: the real camera on a phone with a depth camera.
    var canSwitchDepth: Bool { source is ColorCaptureCamera && ColorCaptureDepth.device != nil }

    /// Turns depth on or off for this and later captures in this app run.
    func toggleUsesDepth() {
        guard let camera = source as? ColorCaptureCamera else { return }
        usesDepth.toggle()
        camera.usesDepth = usesDepth
        ColorCaptureCamera.usesDepthByDefault = usesDepth
    }
    #endif

    // MARK: - Reading

    /// Recomputes the reading from the frozen grid. Only in review.
    private func refreshReading() {
        guard phase == .review, let frozenGrid else { return }
        reading = ColorCaptureReading.make(
            grid: frozenGrid,
            circleCenter: circleCenter,
            radiusFraction: sampleRadiusFraction,
            circles: circles)
    }

    /// In review, moves every card circle so the whole circle lies in the visible image: the live
    /// crop differs from the review crop, so a detected circle can start outside the photo.
    private func clampCirclesToVisibleRect() {
        let rect = visibleRect
        guard !circles.isEmpty, rect.width > 0, rect.height > 0 else { return }
        let aspect = imageAspect
        let clamped = circles.map { $0.clamped(to: rect, imageAspect: aspect) }
        if clamped != circles { circles = clamped }
    }

    private static func clampedRadius(_ value: Double) -> Double {
        min(max(value, radiusRange.lowerBound), radiusRange.upperBound)
    }

    /// The part of the image the review shows; the whole image without a mapping.
    private var visibleRect: CGRect {
        mapping?.unzoomed.visibleImageRect ?? CGRect(x: 0, y: 0, width: 1, height: 1)
    }

    /// The part of the image the zoomed review shows: where circles are placed and moved.
    private var zoomedVisibleRect: CGRect {
        zoomedMapping?.visibleImageRect ?? CGRect(x: 0, y: 0, width: 1, height: 1)
    }

    /// Image height over width; 1 before the first frame.
    private var imageAspect: Double {
        guard let imageSize, imageSize.width > 0 else { return 1 }
        return Double(imageSize.height / imageSize.width)
    }

    private func overlapsSample(_ center: CGPoint, radius: Double, imageAspect: Double) -> Bool {
        PatchCircle(center: circleCenter, radius: sampleRadiusFraction, role: .white)
            .overlaps(center: center, radiusFraction: radius, imageAspect: imageAspect)
    }

    /// Slot centres for `role` in `rect`, in the order tried: the role's own x, then the other
    /// roles' x in declaration order, at each row of `slotRows`.
    private static func slotCenters(for role: PatchRole, in rect: CGRect) -> [CGPoint] {
        let xs = [slotX(role)] + PatchRole.allCases.filter { $0 != role }.map(slotX)
        return slotRows.flatMap { row in
            xs.map { x in
                CGPoint(x: rect.minX + rect.width * x, y: rect.minY + rect.height * row)
            }
        }
    }

    /// Where a role's circle goes first, as a fraction of the visible image width.
    private static func slotX(_ role: PatchRole) -> Double {
        switch role {
        case .white: return 0.25
        case .grey: return 0.5
        case .black: return 0.75
        }
    }

    /// The circle radius as a fraction of the image width. Without a usable mapping,
    /// the stored fraction is used as is.
    private var sampleRadiusFraction: Double {
        guard let mapping = mapping?.unzoomed, mapping.viewSize.width > 0, mapping.viewSize.height > 0 else {
            return circleRadius
        }
        return mapping.imageWidthFraction(fromViewLength: CGFloat(circleRadius) * mapping.viewSize.width)
    }
}
