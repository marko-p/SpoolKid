//
//  ColorIslandMap.swift
//  SpoolKid
//
//  Purpose: The color map's drawing — spectrum (hue across, light to dark
//  down) with one dot per in-stock color, and the achromatic strip below it.
//  Drawing only: no gestures, no selection. Shared by ColorMapFilterSheet and
//  Home's Colors card. Positions and sizes come from ColorFilterService.
//

//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

import SwiftUI

/// Chromatic islands on the faded spectrum. Fills its frame.
struct ColorIslandMap: View {
    let islands: [ColorFilterService.ColorIsland]
    let baseDiameter: Double

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            ZStack(alignment: .topLeading) {
                spectrumBase
                Color(.systemBackground).opacity(0.78)
                ForEach(islands.filter { $0.hue != nil }) { island in
                    let diameter = ColorFilterService.islandDiameter(spoolCount: island.spoolCount, baseDiameter: baseDiameter)
                    Circle()
                        .fill(Color(hex: island.hex) ?? .gray)
                        .frame(width: diameter, height: diameter)
                        .position(ColorFilterService.mapPoint(hue: island.hue!, lightness: island.lightness, in: size))
                }
            }
        }
    }

    private var spectrumBase: some View {
        ZStack {
            LinearGradient(
                colors: (0...6).map { Color(hue: Double($0) / 6, saturation: 1, brightness: 1) },
                startPoint: .leading,
                endPoint: .trailing
            )
            LinearGradient(
                stops: [
                    .init(color: .white, location: 0),
                    .init(color: .white.opacity(0), location: 0.5),
                    .init(color: .black.opacity(0), location: 0.5),
                    .init(color: .black, location: 1)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
        }
    }
}

/// Achromatic islands (whites, greys, blacks) on a white-to-black strip.
/// Fills its width; `height` sets both the frame and the dot cap.
struct ColorIslandStrip: View {
    let islands: [ColorFilterService.ColorIsland]
    let baseDiameter: Double
    let height: CGFloat

    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            ZStack(alignment: .leading) {
                LinearGradient(colors: [.white, .black], startPoint: .leading, endPoint: .trailing)
                ForEach(islands.filter { $0.hue == nil }) { island in
                    let diameter = min(ColorFilterService.islandDiameter(spoolCount: island.spoolCount, baseDiameter: baseDiameter), height - 4)
                    Circle()
                        .fill(Color(hex: island.hex) ?? .gray)
                        .overlay(Circle().stroke(.white.opacity(0.7), lineWidth: 1))
                        .frame(width: diameter, height: diameter)
                        .position(x: ColorFilterService.stripX(forLightness: island.lightness, width: width), y: height / 2)
                }
            }
        }
        .frame(height: height)
    }
}
