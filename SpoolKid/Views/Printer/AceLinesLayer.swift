//
//  AceLinesLayer.swift
//  SpoolKid
//
//  Purpose: Draws the filament lines from ACE bays to the toolheads they feed, behind the strips and toolheads.
//

//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

import SwiftUI

/// Draws routed lines: empty first, then alternates, then the active line on top.
struct AceLinesLayer: View {
    let routes: [AceLineRoute]
    let lines: [AceLine]
    let isOnline: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let cornerRadius: CGFloat = 8

    private struct Stroke {
        let points: [CGPoint]
        let kind: AceLineKind
        let color: Color
        let flow: AceLineFlow
        let isLightColor: Bool
    }

    private var strokes: [Stroke] {
        let byKey = Dictionary(lines.map { ($0.key, $0) }) { first, _ in first }
        let order: [AceLineKind] = [.empty, .alternate, .active]
        return routes.compactMap { route -> Stroke? in
            guard let line = byKey[route.key] else { return nil }
            let color: Color
            switch line.kind {
            case .empty: color = .secondary
            case .alternate, .active: color = line.colorHex.flatMap { Color(hex: $0) } ?? .secondary
            }
            return Stroke(
                points: route.points, kind: line.kind, color: color,
                flow: line.flow, isLightColor: AceLineDash.isLight(colorHex: line.colorHex)
            )
        }
        .sorted { (order.firstIndex(of: $0.kind) ?? 0) < (order.firstIndex(of: $1.kind) ?? 0) }
    }

    var body: some View {
        let strokes = strokes
        // The clock runs only while a line moves and Reduce Motion is off. With Reduce Motion on, a moving
        // line still shows its dashes, standing still at phase 0, so it stays distinguishable.
        let animated = !reduceMotion && strokes.contains { $0.flow != .none }
        Group {
            if animated {
                TimelineView(.animation) { timeline in
                    canvas(strokes, time: timeline.date.timeIntervalSinceReferenceDate)
                }
            } else {
                canvas(strokes, time: 0)
            }
        }
        .opacity(isOnline ? 1 : 0.5)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// `time` is nil to draw no dashes; a fixed time (0 under Reduce Motion) draws them standing still.
    private func canvas(_ strokes: [Stroke], time: Double?) -> some View {
        Canvas { context, _ in
            for stroke in strokes {
                let path = Self.path(stroke.points)
                switch stroke.kind {
                case .empty:
                    context.stroke(path, with: .color(stroke.color), style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round, dash: [4, 4]))
                    Self.drawFlow(&context, path: path, stroke: stroke, width: 1.5, time: time)
                case .alternate:
                    context.stroke(path, with: .color(stroke.color.opacity(0.45)), style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
                    Self.drawFlow(&context, path: path, stroke: stroke, width: 2.5, time: time)
                case .active:
                    context.stroke(path, with: .color(Color.primary.opacity(0.25)), style: StrokeStyle(lineWidth: 6.5, lineCap: .round, lineJoin: .round))
                    context.stroke(path, with: .color(stroke.color), style: StrokeStyle(lineWidth: 4.5, lineCap: .round, lineJoin: .round))
                    Self.drawFlow(&context, path: path, stroke: stroke, width: 4.5, time: time)
                }
            }
        }
    }

    /// Dashes over a moving line, in the line's own width.
    private static func drawFlow(_ context: inout GraphicsContext, path: Path, stroke: Stroke, width: CGFloat, time: Double?) {
        guard let time, let phase = AceLineDash.phase(for: stroke.flow, time: time) else { return }
        let dash = stroke.isLightColor ? Color.black.opacity(0.6) : Color.white.opacity(0.6)
        context.stroke(
            path,
            with: .color(dash),
            style: StrokeStyle(lineWidth: width, lineCap: .butt, dash: [AceLineDash.dashLength, AceLineDash.dashLength], dashPhase: phase)
        )
    }

    /// The polyline with its corners rounded, the radius shrunk where a segment is short.
    private static func path(_ points: [CGPoint]) -> Path {
        var path = Path()
        guard let first = points.first, let last = points.last else { return path }
        path.move(to: first)
        if points.count > 2 {
            for i in 1..<(points.count - 1) {
                let before = distance(points[i - 1], points[i])
                let after = distance(points[i], points[i + 1])
                let radius = min(cornerRadius, before / 2, after / 2)
                if radius > 0.5 {
                    path.addArc(tangent1End: points[i], tangent2End: points[i + 1], radius: radius)
                } else {
                    path.addLine(to: points[i])
                }
            }
        }
        path.addLine(to: last)
        return path
    }

    private static func distance(_ a: CGPoint, _ b: CGPoint) -> CGFloat {
        hypot(a.x - b.x, a.y - b.y)
    }
}

/// The dashes that flow along a moving line: speed, pattern and phase.
nonisolated enum AceLineDash {
    static let dashLength: CGFloat = 6
    /// Points per second.
    static let speed: Double = 24
    static let period: Double = 12

    /// The dash phase at `time`. SwiftUI moves the pattern backwards along the
    /// path as the phase grows, so the bay-to-toolhead line uses the complement
    /// of the travel (dashes move toward the toolhead) and the other way uses it
    /// directly. Nil when nothing moves.
    static func phase(for flow: AceLineFlow, time: Double) -> CGFloat? {
        let travel = (speed * time).truncatingRemainder(dividingBy: period)
        switch flow {
        case .none: return nil
        case .toToolhead: return CGFloat(period - travel)
        case .fromToolhead: return CGFloat(travel)
        }
    }

    /// Relative luminance above 0.5 is a light line. A nil or unreadable colour counts as dark.
    static func isLight(colorHex: String?) -> Bool {
        guard let hex = colorHex, let rgb = LinearRGB(hex: hex) else { return false }
        return rgb.luminance > 0.5
    }
}
