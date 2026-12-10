//
//  AceLineRouter.swift
//  SpoolKid
//
//  Purpose: Routes orthogonal lines from ACE bay ports, on the strips beside
//  the info card, to the inlets above the four toolheads. Each toolhead
//  has one shared horizontal track in the band; each lane gets its own
//  vertical channel. Top-row lanes whose port is above the band use inside
//  channels (7 pt apart) between the strip and the card. Bottom-row lanes,
//  and top-row lanes whose port sits below the band (level with the toolheads),
//  use channels in the gutter beside the toolhead row (5 pt apart, from both
//  strips of a side in one order, bottommost port innermost), so no port
//  horizontal runs behind a toolhead. Lanes of one strip that all run the same way (all down or
//  all up) never cross port-to-channel; a strip with lanes running both ways can
//  have a crossing where a bay sits level with the band; crossings between
//  strips and with tracks are expected.
//

//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

import CoreGraphics

nonisolated struct AceLinePort: Equatable, Sendable {
    let key: AceBayKey
    let toolhead: Int
    /// The strip's inner edge at the bay row's vertical centre.
    let point: CGPoint
    let side: AceSide
    let row: Int
}

nonisolated struct AceRouteGeometry: Equatable, Sendable {
    let inlets: [Int: CGPoint]
    let band: ClosedRange<CGFloat>
    let centreFrame: CGRect
    let rowMinX: CGFloat
    let rowMaxX: CGFloat
}

/// An orthogonal polyline: port, channel, track, above the inlet, inlet.
nonisolated struct AceLineRoute: Equatable, Sendable {
    let key: AceBayKey
    let toolhead: Int
    let points: [CGPoint]
}

nonisolated enum AceLineRouter {
    static func routes(ports: [AceLinePort], geometry: AceRouteGeometry,
                       channelSpacing: CGFloat = 7, gutterSpacing: CGFloat = 5) -> [AceLineRoute] {
        let routable = ports.filter { geometry.inlets[$0.toolhead] != nil }
        let inletXs = geometry.inlets.values.map(\.x)
        var channelX: [AceBayKey: CGFloat] = [:]

        // A lane is a gutter lane when its port is a bottom-row port, or a top-row port level
        // with the toolhead row (below the band): its horizontal must not run behind a toolhead.
        func usesGutter(_ p: AceLinePort) -> Bool {
            p.row != 0 || p.point.y > geometry.band.upperBound
        }

        // Inside channels: top-row lanes with ports above the band, per strip.
        let inside = routable.filter { !usesGutter($0) }
        for (_, strip) in Dictionary(grouping: inside, by: { $0.key.unit }) {
            guard let first = strip.first else { continue }
            let left = first.side == .left
            let inner = left ? min(geometry.centreFrame.minX, inletXs.min() ?? .infinity)
                             : max(geometry.centreFrame.maxX, inletXs.max() ?? -.infinity)
            let down = strip.filter { $0.point.y <= track($0.toolhead, geometry) }
                .sorted { $0.point.y < $1.point.y }
            let up = strip.filter { $0.point.y > track($0.toolhead, geometry) }
                .sorted { $0.point.y > $1.point.y }
            for (i, p) in (down + up).enumerated() {
                let offset = channelSpacing * CGFloat(i + 1)
                channelX[p.key] = left ? inner - offset : inner + offset
            }
        }

        // Gutter channels: all gutter lanes of one side share one ordering, bottommost port
        // innermost, going outward.
        for side in [AceSide.left, .right] {
            let lanes = routable.filter { usesGutter($0) && $0.side == side }
                .sorted { $0.point.y > $1.point.y }
            for (i, p) in lanes.enumerated() {
                let offset = gutterSpacing * CGFloat(i + 1)
                channelX[p.key] = side == .left ? geometry.rowMinX - offset : geometry.rowMaxX + offset
            }
        }

        return routable.compactMap { p in
            guard let inlet = geometry.inlets[p.toolhead], let cx = channelX[p.key] else { return nil }
            let ty = track(p.toolhead, geometry)
            return AceLineRoute(key: p.key, toolhead: p.toolhead, points: [
                p.point, CGPoint(x: cx, y: p.point.y), CGPoint(x: cx, y: ty),
                CGPoint(x: inlet.x, y: ty), inlet,
            ])
        }
    }

    private static func track(_ toolhead: Int, _ g: AceRouteGeometry) -> CGFloat {
        g.band.lowerBound + (CGFloat(toolhead) + 0.5) * (g.band.upperBound - g.band.lowerBound) / 4
    }
}
