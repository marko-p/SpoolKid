//
//  ColorCaptureFixture.swift
//  SpoolKid
//
//  Purpose: DEBUG-only snapshot of one color-capture review, a property list
//  so a reading can be replayed offline: the owner's saved frames in the test
//  bundle. (The review's Save Frame button that wrote them was removed on
//  2026-12-13; it is in git history if a capture problem needs new frames.) Holds the averaged
//  pixel grid as Float32 RGB, the JPEG of the review photo, the circle, the
//  radius, the card outlines seen on the last live frames, the card circles
//  in the review (absent in files saved before circles existed) and, when
//  depth was recorded, the depth map.
//

//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

#if DEBUG
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

// MARK: - ColorCaptureFixture

nonisolated struct ColorCaptureFixture: Codable, Equatable, Sendable {

    enum FixtureError: Error {
        case unsupportedVersion(Int)
        case malformedPixels
    }

    static let currentVersion = 1
    /// Bytes per pixel: three Float32 channels.
    private static let bytesPerPixel = 12

    var version: Int
    var width: Int
    var height: Int
    /// Float32 RGB, interleaved, little-endian, row-major.
    var pixels: Data
    var jpeg: Data?
    var circleCenter: CGPoint
    var radiusFraction: Double
    var cardCandidates: [Quad]
    /// The card circles at the time of saving; nil in files from before circles.
    var circles: [PatchCircle]?
    /// The depth map of the review photo; nil unless depth was recorded.
    var depth: DepthMap?

    init(grid: PixelGrid, image: CGImage?, circleCenter: CGPoint, radiusFraction: Double, cardCandidates: [Quad],
         circles: [PatchCircle]? = nil, depth: DepthMap? = nil) {
        self.version = Self.currentVersion
        self.width = grid.width
        self.height = grid.height
        self.pixels = Self.encodePixels(grid.pixels)
        self.jpeg = image.flatMap(Self.jpegData)
        self.circleCenter = circleCenter
        self.radiusFraction = radiusFraction
        self.cardCandidates = cardCandidates
        self.circles = circles
        self.depth = depth
    }

    /// The pixel grid, decoded from `pixels`. Pixel count is checked by `decoded(from:)`.
    var grid: PixelGrid {
        PixelGrid(width: width, height: height, pixels: Self.decodePixels(pixels))
    }

    func encoded() throws -> Data {
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        return try encoder.encode(self)
    }

    static func decoded(from data: Data) throws -> ColorCaptureFixture {
        let fixture = try PropertyListDecoder().decode(ColorCaptureFixture.self, from: data)
        guard fixture.version == currentVersion else {
            throw FixtureError.unsupportedVersion(fixture.version)
        }
        guard fixture.pixels.count == fixture.width * fixture.height * bytesPerPixel else {
            throw FixtureError.malformedPixels
        }
        return fixture
    }

    // MARK: - Private

    private static func encodePixels(_ pixels: [LinearRGB]) -> Data {
        var data = Data(capacity: pixels.count * bytesPerPixel)
        for pixel in pixels {
            for value in [pixel.r, pixel.g, pixel.b] {
                var bits = Float(value).bitPattern.littleEndian
                withUnsafeBytes(of: &bits) { data.append(contentsOf: $0) }
            }
        }
        return data
    }

    private static func decodePixels(_ data: Data) -> [LinearRGB] {
        let count = data.count / bytesPerPixel
        return data.withUnsafeBytes { raw in
            (0..<count).map { index in
                let base = index * bytesPerPixel
                func channel(_ offset: Int) -> Double {
                    let bits = raw.loadUnaligned(fromByteOffset: base + offset * 4, as: UInt32.self)
                    return Double(Float(bitPattern: UInt32(littleEndian: bits)))
                }
                return LinearRGB(r: channel(0), g: channel(1), b: channel(2))
            }
        }
    }

    private static func jpegData(_ image: CGImage) -> Data? {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            data as CFMutableData, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image,
                                   [kCGImageDestinationLossyCompressionQuality: 0.8] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return data as Data
    }
}
#endif
