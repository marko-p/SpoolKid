//
//  ColorCaptureDepth.swift
//  SpoolKid
//
//  Purpose: Depth for camera color capture. Picks the back camera that delivers
//  depth (LiDAR depth camera first, then a dual camera), the video format to run
//  it in, turns one AVDepthData into an upright depth map in meters, and keeps
//  live card circles at the filament's distance: a circle on the room behind the
//  card is dropped. Capture runs with depth by default on a phone with a LiDAR
//  depth camera.
//

//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

import AVFoundation
import Foundation

// MARK: - DepthMap

/// An upright depth map in meters, row-major; NaN where the camera had no depth.
nonisolated struct DepthMap: Codable, Equatable, Sendable {
    var width: Int
    var height: Int
    /// Which camera and what kind of depth, e.g. "Back LiDAR Depth Camera, absolute, high".
    var source: String
    /// Float32 meters, little-endian, row-major.
    var values: Data

    init(width: Int, height: Int, source: String, meters: [Float]) {
        self.width = width
        self.height = height
        self.source = source
        var data = Data(capacity: meters.count * 4)
        for value in meters {
            var bits = value.bitPattern.littleEndian
            withUnsafeBytes(of: &bits) { data.append(contentsOf: $0) }
        }
        self.values = data
    }

    var meters: [Float] {
        values.withUnsafeBytes { raw in
            (0..<(values.count / 4)).map { index in
                Float(bitPattern: UInt32(littleEndian: raw.loadUnaligned(fromByteOffset: index * 4, as: UInt32.self)))
            }
        }
    }
}

// MARK: - ColorCaptureDepth

nonisolated enum ColorCaptureDepth {

    /// A card circle is kept when its depth is within this ratio of the depth under the sample circle.
    /// In six test scenes real cards sat at 0.76–1.13 × the filament's distance and circles on the room
    /// behind at 6 × or more.
    static let nearRatio: ClosedRange<Double> = 0.5...2.0

    /// The back LiDAR depth camera, or nil. Capture runs with depth by default only on a phone with one:
    /// a dual camera's depth at 20–30 cm is untested.
    static let lidarDevice = AVCaptureDevice.default(.builtInLiDARDepthCamera, for: .video, position: .back)

    /// The back camera that delivers depth, or nil on a phone without one.
    static let device: AVCaptureDevice? = {
        for type: AVCaptureDevice.DeviceType in [.builtInLiDARDepthCamera, .builtInDualWideCamera, .builtInDualCamera] {
            if let device = AVCaptureDevice.default(type, for: .video, position: .back) { return device }
        }
        return nil
    }()

    /// The video format to run with depth: one that has depth, 16:9 like the live 1280 × 720 if it can,
    /// and the width nearest 1280.
    static func videoFormat(of device: AVCaptureDevice) -> AVCaptureDevice.Format? {
        device.formats
            .filter { !$0.supportedDepthDataFormats.isEmpty }
            .min { score($0) < score($1) }
    }

    /// The largest Float32 depth format of `format`.
    static func depthFormat(of format: AVCaptureDevice.Format) -> AVCaptureDevice.Format? {
        format.supportedDepthDataFormats
            .filter {
                let type = CMFormatDescriptionGetMediaSubType($0.formatDescription)
                return type == kCVPixelFormatType_DepthFloat32 || type == kCVPixelFormatType_DisparityFloat32
            }
            .max { width($0) < width($1) }
    }

    /// `data` as an upright map in meters: a landscape map is turned a quarter turn clockwise, as the
    /// video grid is.
    static func map(from data: AVDepthData, deviceName: String) -> DepthMap? {
        let depth = data.depthDataType == kCVPixelFormatType_DepthFloat32
            ? data : data.converting(toDepthDataType: kCVPixelFormatType_DepthFloat32)
        let buffer = depth.depthDataMap
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(buffer) else { return nil }
        let sourceWidth = CVPixelBufferGetWidth(buffer)
        let sourceHeight = CVPixelBufferGetHeight(buffer)
        let stride = CVPixelBufferGetBytesPerRow(buffer)
        let landscape = sourceWidth > sourceHeight
        let outWidth = landscape ? sourceHeight : sourceWidth
        let outHeight = landscape ? sourceWidth : sourceHeight
        var meters: [Float] = []
        meters.reserveCapacity(outWidth * outHeight)
        for y in 0..<outHeight {
            for x in 0..<outWidth {
                // Upright (X, Y) reads source (Y, height - 1 - X) when rotating.
                let sx = landscape ? y : x
                let sy = landscape ? sourceHeight - 1 - x : y
                let value = (base + sy * stride).assumingMemoryBound(to: Float32.self)[sx]
                meters.append(value.isFinite && value > 0 ? value : .nan)
            }
        }
        let accuracy = depth.depthDataAccuracy == .absolute ? "absolute" : "relative"
        let quality = depth.depthDataQuality == .high ? "high" : "low"
        return DepthMap(width: outWidth, height: outHeight,
                        source: "\(deviceName), \(accuracy), \(quality)", meters: meters)
    }

    /// The circles whose median depth is within `nearRatio` of the median depth inside the sample circle.
    /// Every circle is kept when the sample circle has no usable depth, and so is a circle without
    /// usable depth of its own: depth only removes what it can judge.
    static func circlesNearSample(_ circles: [PatchCircle], depth: DepthMap, sampleCenter: CGPoint,
                                  sampleRadiusFraction: Double) -> [PatchCircle] {
        guard !circles.isEmpty, depth.width > 0, depth.height > 0 else { return circles }
        let meters = depth.meters
        guard meters.count == depth.width * depth.height,
              let sample = medianDepth(meters, width: depth.width, height: depth.height,
                                       center: sampleCenter, radiusFraction: sampleRadiusFraction) else { return circles }
        return circles.filter { circle in
            guard let own = medianDepth(meters, width: depth.width, height: depth.height,
                                        center: circle.center, radiusFraction: circle.radius) else { return true }
            return nearRatio.contains(own / sample)
        }
    }

    /// The median of the finite depths at the pixels whose centres lie in the circle (radius a fraction of
    /// the width; y scaled by the map's aspect), or the pixel under the centre when the circle holds none.
    /// Nil when fewer than half of those pixels have depth.
    static func medianDepth(_ meters: [Float], width: Int, height: Int, center: CGPoint,
                            radiusFraction: Double) -> Double? {
        let cx = Double(center.x) * Double(width), cy = Double(center.y) * Double(height)
        let r = max(radiusFraction, 0) * Double(width)
        var inside: [Float] = []
        var count = 0
        let rows = max(0, Int((cy - r).rounded(.down)))...min(height - 1, Int((cy + r).rounded(.up)))
        let cols = max(0, Int((cx - r).rounded(.down)))...min(width - 1, Int((cx + r).rounded(.up)))
        if !rows.isEmpty, !cols.isEmpty {
            for y in rows {
                for x in cols {
                    let dx = Double(x) + 0.5 - cx, dy = Double(y) + 0.5 - cy
                    guard dx * dx + dy * dy <= r * r else { continue }
                    count += 1
                    let value = meters[y * width + x]
                    if value.isFinite { inside.append(value) }
                }
            }
        }
        if count == 0 {
            let x = min(max(Int(cx), 0), width - 1), y = min(max(Int(cy), 0), height - 1)
            count = 1
            let value = meters[y * width + x]
            if value.isFinite { inside.append(value) }
        }
        guard !inside.isEmpty, inside.count * 2 >= count else { return nil }
        inside.sort()
        let mid = inside.count / 2
        return inside.count % 2 == 1 ? Double(inside[mid]) : (Double(inside[mid - 1]) + Double(inside[mid])) / 2
    }

    private static func width(_ format: AVCaptureDevice.Format) -> Int32 {
        CMVideoFormatDescriptionGetDimensions(format.formatDescription).width
    }

    private static func score(_ format: AVCaptureDevice.Format) -> Int {
        let size = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
        let wide = Int(size.width) * 9 == Int(size.height) * 16
        return (wide ? 0 : 100_000) + abs(Int(size.width) - 1280)
    }
}
