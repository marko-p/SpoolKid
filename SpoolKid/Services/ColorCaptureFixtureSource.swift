//
//  ColorCaptureFixtureSource.swift
//  SpoolKid
//
//  Purpose: DEBUG-only frame source for the Simulator, which has no camera.
//  Launch with `-color_capture_fixture cast` or `-color_capture_fixture card`
//  and the color capture screen runs on a fixed synthetic scene at 30 Hz instead
//  of the camera, so the shutter, review and Use Color flow can be driven in UI
//  tests. `card` also offers a candidate outline over the strip card of three neutral bands.
//

//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

#if DEBUG
import AVFoundation
import CoreGraphics
import Foundation

// MARK: - ColorCaptureFixtureScene

/// The synthetic scene: a 120 × 160 grid, the warm cast over the orange filament
/// background, with a strip card of three casted neutral bands along the bottom.
nonisolated enum ColorCaptureFixtureScene {

    private static let width = 120
    private static let height = 160

    /// Multiplies linear channels by the warm cast (1.2, 1.0, 0.8), clamped to 1.
    private static func casted(_ c: LinearRGB) -> LinearRGB {
        LinearRGB(r: min(c.r * 1.2, 1), g: min(c.g * 1.0, 1), b: min(c.b * 0.8, 1))
    }

    private static let background = casted(LinearRGB(hex: "D9622B")!)

    /// The strip card, normalized (top-left origin).
    private static let cardRect = CGRect(x: 0.15, y: 0.72, width: 0.70, height: 0.16)

    /// Normalized band rectangles with their casted linear values, left to right, side by side across the card.
    private static let patches: [(rect: CGRect, color: LinearRGB)] = [
        (CGRect(x: 0.15, y: 0.72, width: 0.70 / 3, height: 0.16), casted(LinearRGB(r: 0.60, g: 0.60, b: 0.60))),
        (CGRect(x: 0.15 + 0.70 / 3, y: 0.72, width: 0.70 / 3, height: 0.16), casted(LinearRGB(r: 0.12, g: 0.12, b: 0.12))),
        (CGRect(x: 0.15 + 1.40 / 3, y: 0.72, width: 0.70 / 3, height: 0.16), casted(LinearRGB(r: 0.02, g: 0.02, b: 0.02))),
    ]

    /// The pixel grid for a named scene, or nil for an unknown name.
    static func grid(named name: String) -> PixelGrid? {
        guard knownNames.contains(name) else { return nil }
        var pixels: [LinearRGB] = []
        pixels.reserveCapacity(width * height)
        for y in 0..<height {
            for x in 0..<width {
                let nx = (CGFloat(x) + 0.5) / CGFloat(width)
                let ny = (CGFloat(y) + 0.5) / CGFloat(height)
                var color = background
                for patch in patches where patch.rect.contains(CGPoint(x: nx, y: ny)) {
                    color = patch.color
                }
                pixels.append(color)
            }
        }
        return PixelGrid(width: width, height: height, pixels: pixels)
    }

    /// Card candidates for a named scene: none for `cast`, one outline over the whole strip for `card`.
    static func candidates(named name: String) -> [Quad]? {
        switch name {
        case "cast": return []
        case "card": return [quad(cardRect)]
        default: return nil
        }
    }

    /// The grid as an 8-bit sRGB CGImage, for the review photo.
    static func image(from grid: PixelGrid) -> CGImage? {
        var bytes: [UInt8] = []
        bytes.reserveCapacity(grid.pixels.count * 4)
        for pixel in grid.pixels {
            for channel in [pixel.r, pixel.g, pixel.b] {
                let finite = channel.isFinite ? channel : 0
                bytes.append(UInt8(min(max((ColorMatching.encoded(finite) * 255).rounded(), 0), 255)))
            }
            bytes.append(255)
        }
        guard let provider = CGDataProvider(data: Data(bytes) as CFData) else { return nil }
        return CGImage(
            width: grid.width, height: grid.height,
            bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: grid.width * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
            provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }

    private static let knownNames: Set<String> = ["cast", "card"]

    private static func quad(_ r: CGRect) -> Quad {
        Quad(topLeft: CGPoint(x: r.minX, y: r.minY),
             topRight: CGPoint(x: r.maxX, y: r.minY),
             bottomRight: CGPoint(x: r.maxX, y: r.maxY),
             bottomLeft: CGPoint(x: r.minX, y: r.maxY))
    }
}

// MARK: - ColorCaptureFixtureSource

/// Stands in for `ColorCaptureCamera` in the Simulator. Emits the named scene at 30 Hz
/// on the main run loop; a lock request completes on the next frame, as on the camera.
@MainActor
final class ColorCaptureFixtureSource: ColorCaptureFrameSource {

    /// The launch argument that selects the fixture, followed by its scene name.
    nonisolated private static let argument = "-color_capture_fixture"
    private static let frameRate = 30.0
    /// Fixed exposure value reported with every frame.
    private static let ev100 = 8.0

    var onFrame: ((ColorCaptureFrame) -> Void)?
    let previewSession: AVCaptureSession? = nil
    var wantsFullFrames = false
    var detectsCards = true

    private let grid: PixelGrid?
    private let candidates: [Quad]?
    private let image: CGImage?
    private var timer: Timer?
    private var frameIndex = 0
    private var pendingLock: (@MainActor (TimeInterval) -> Void)?

    init(name: String) {
        grid = ColorCaptureFixtureScene.grid(named: name)
        candidates = ColorCaptureFixtureScene.candidates(named: name)
        image = grid.flatMap(ColorCaptureFixtureScene.image(from:))
    }

    /// The scene name after `-color_capture_fixture`, or nil when the argument is absent or has no value.
    nonisolated static func requestedName(arguments: [String]) -> String? {
        guard let index = arguments.firstIndex(of: argument), index + 1 < arguments.count else { return nil }
        return arguments[index + 1]
    }

    func start() {
        guard timer == nil else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 1 / Self.frameRate, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.emitFrame() }
        }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        pendingLock = nil
    }

    func lockExposureAndWhiteBalance(completion: @escaping @MainActor (TimeInterval) -> Void) {
        pendingLock = completion
    }

    func unlockExposureAndWhiteBalance() {
        pendingLock = nil
    }

    private func emitFrame() {
        guard let grid else { return }
        frameIndex += 1
        let timestamp = Double(frameIndex) / Self.frameRate
        if let completion = pendingLock {
            pendingLock = nil
            completion(timestamp)
        }
        onFrame?(ColorCaptureFrame(
            grid: grid,
            ev100: Self.ev100,
            cardCandidates: detectsCards ? candidates : nil,
            timestamp: timestamp,
            image: wantsFullFrames ? image : nil))
    }
}
#endif
