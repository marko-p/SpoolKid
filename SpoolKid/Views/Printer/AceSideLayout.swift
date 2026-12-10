//
//  AceSideLayout.swift
//  SpoolKid
//
//  Purpose: The wide-screen Printer tab: ACE 2 Pro strips left and right of the centred info card and toolhead row, with measured anchors feeding the line router.
//

//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

import SwiftUI

/// Where each toolhead's line enters: the top edge's centre, keyed by toolhead index.
struct ToolheadInletKey: PreferenceKey {
    static var defaultValue: [Int: Anchor<CGPoint>] { [:] }

    static func reduce(value: inout [Int: Anchor<CGPoint>], nextValue: () -> [Int: Anchor<CGPoint>]) {
        value.merge(nextValue()) { _, new in new }
    }
}

/// The parts of the centre column the router needs the frames of.
enum AceFrameRole: Hashable {
    case centre, band, row
}

struct AceFrameKey: PreferenceKey {
    static var defaultValue: [AceFrameRole: Anchor<CGRect>] { [:] }

    static func reduce(value: inout [AceFrameRole: Anchor<CGRect>], nextValue: () -> [AceFrameRole: Anchor<CGRect>]) {
        value.merge(nextValue()) { _, new in new }
    }
}

extension View {
    /// Reports this view's frame to the side layout as `role`.
    func aceFrame(_ role: AceFrameRole) -> some View {
        anchorPreference(key: AceFrameKey.self, value: .bounds) { [role: $0] }
    }
}

struct AceSideLayout<Centre: View, Row: View>: View {
    let units: [AceUnit]
    let slots: [AceSlot]
    let metrics: AceSideMetrics
    let lines: [AceLine]
    let isOnline: Bool
    let strip: (AceUnit, AceSide) -> AceUnitStrip
    @ViewBuilder let centre: () -> Centre
    @ViewBuilder let row: () -> Row

    @State private var ports: [AceBayKey: CGPoint] = [:]
    @State private var inlets: [Int: CGPoint] = [:]
    @State private var frames: [AceFrameRole: CGRect] = [:]

    init(
        units: [AceUnit], slots: [AceSlot], metrics: AceSideMetrics, lines: [AceLine], isOnline: Bool,
        strip: @escaping (AceUnit, AceSide) -> AceUnitStrip,
        @ViewBuilder centre: @escaping () -> Centre,
        @ViewBuilder row: @escaping () -> Row
    ) {
        self.units = units
        self.slots = slots
        self.metrics = metrics
        self.lines = lines
        self.isOnline = isOnline
        self.strip = strip
        self.centre = centre
        self.row = row
    }

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            column(.left)
            // Spare width goes here and below, so the strips hug the outer margins and the centre stays centred.
            Spacer(minLength: 0)
            Color.clear.frame(width: metrics.gutter, height: 0)
            VStack(spacing: 0) {
                centre()
                Color.clear.frame(height: AceWideLayout.bandHeight).aceFrame(.band)
                row().aceFrame(.row)
            }
            .frame(width: metrics.centreWidth)
            Color.clear.frame(width: metrics.gutter, height: 0)
            Spacer(minLength: 0)
            column(.right)
        }
        .backgroundPreferenceValue(AcePortKey.self) { anchors in
            GeometryReader { proxy in
                let points = anchors.mapValues { proxy[$0] }
                Color.clear.onChange(of: points, initial: true) { _, new in
                    if ports != new { ports = new }
                }
            }
        }
        .backgroundPreferenceValue(ToolheadInletKey.self) { anchors in
            GeometryReader { proxy in
                let points = anchors.mapValues { proxy[$0] }
                Color.clear.onChange(of: points, initial: true) { _, new in
                    if inlets != new { inlets = new }
                }
            }
        }
        .backgroundPreferenceValue(AceFrameKey.self) { anchors in
            GeometryReader { proxy in
                let resolved = anchors.mapValues { proxy[$0] }
                Color.clear.onChange(of: resolved, initial: true) { _, new in
                    if frames != new { frames = new }
                }
            }
        }
        .background {
            AceLinesLayer(routes: routes, lines: lines, isOnline: isOnline)
        }
        .frame(maxWidth: .infinity)
    }

    private func column(_ side: AceSide) -> some View {
        let members = units.indices
            .filter { slots.indices.contains($0) && slots[$0].side == side }
            .sorted { slots[$0].row < slots[$1].row }
        return VStack(spacing: 8) {
            if members.isEmpty {
                Color.clear.frame(height: 0)
            }
            ForEach(members, id: \.self) { index in
                strip(units[index], side)
            }
        }
        .frame(width: metrics.stripWidth)
    }

    private var routes: [AceLineRoute] {
        guard let band = frames[.band], let centre = frames[.centre], let row = frames[.row], !inlets.isEmpty else { return [] }
        var linePorts: [AceLinePort] = []
        for (index, unit) in units.enumerated() where slots.indices.contains(index) {
            for line in lines where line.key.unit == unit.object {
                guard let point = ports[line.key] else { continue }
                linePorts.append(AceLinePort(key: line.key, toolhead: line.toolhead, point: point, side: slots[index].side, row: slots[index].row))
            }
        }
        let geometry = AceRouteGeometry(inlets: inlets, band: band.minY...band.maxY, centreFrame: centre, rowMinX: row.minX, rowMaxX: row.maxX)
        return AceLineRouter.routes(ports: linePorts, geometry: geometry)
    }
}
