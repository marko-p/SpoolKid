//
//  U1ToolheadView.swift
//  SpoolKid
//
//  Purpose: One Snapmaker U1 toolhead, drawn from the real thing's
//  proportions (about 1 : 2 body, connector bump, orange clip, top band (its
//  source label), yellow edge stripes, grey heater block and nozzle),
//  with the loaded filament in a window on the body and the nozzle glowing
//  when it is warm. Drawn, not a photo: the app shows no brand images.
//

//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

import SwiftUI

/// Where things sit in the drawing, in its own 100 × 222 units, so the text
/// is laid out on the same grid as the lines.
nonisolated enum U1ToolheadOutline {
    static let size = CGSize(width: 100, height: 222)

    static let body = CGRect(x: 0, y: 6, width: 100, height: 190)
    static let bodyCornerRadius: CGFloat = 11
    static let bump = CGRect(x: 38, y: 0, width: 24, height: 8)
    static let clip = CGRect(x: 4, y: 3, width: 13, height: 7)
    /// The top band runs from the body's top down to here.
    static let topBandBottom: CGFloat = 40
    /// Where the data came from, centred in the top band; the warning sign
    /// keeps to the band's right end, so the label never has to move for it.
    static let sourceLabel = CGRect(x: 19, y: 16, width: 62, height: 14)
    static let warningSign = CGRect(x: 82, y: 16, width: 14, height: 16)
    static let stripes = [
        CGRect(x: 3, y: 44, width: 2.2, height: 146),
        CGRect(x: 94.8, y: 44, width: 2.2, height: 146)
    ]
    static let heaterBlock = CGRect(x: 40, y: 196, width: 20, height: 15)
    static let tip = [CGPoint(x: 45, y: 211), CGPoint(x: 55, y: 211), CGPoint(x: 51, y: 219), CGPoint(x: 49, y: 219)]
    /// Where the glow is centred.
    static let nozzleCenter = CGPoint(x: 50, y: 214)

    static let numberCenter = CGPoint(x: 50, y: 62)
    static let numberRadius: CGFloat = 13
    static let filamentWindow = CGRect(x: 18, y: 86, width: 64, height: 30)

    /// Text baselines (full detail); all inside the body, which ends at 196.
    static let brandBaseline: CGFloat = 128
    static let activityBaseline: CGFloat = 144
    static let temperatureBaseline: CGFloat = 160
    static let weightBaseline: CGFloat = 176
    static let loadBaseline: CGFloat = 190
}

struct U1ToolheadView: View {
    let display: ToolheadDisplay
    let detail: ToolheadDisplay.Detail

    @Environment(\.colorScheme) private var colorScheme

    private typealias O = U1ToolheadOutline

    private static let orange = Color(red: 1, green: 0x7A / 255, blue: 0x1A / 255)
    private static let secondaryText = Color(white: 0.68)
    private static let tertiaryText = Color(white: 0.56)

    var body: some View {
        GeometryReader { geometry in
            let scale = geometry.size.width / O.size.width
            ZStack(alignment: .topLeading) {
                Canvas { context, _ in
                    var context = context
                    context.scaleBy(x: scale, y: scale)
                    drawHead(in: &context)
                    drawWindow(in: &context)
                    drawGlow(in: &context)
                }
                labels(scale: scale)
            }
        }
        .aspectRatio(O.size, contentMode: .fit)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(display.accessibilityLabel)
    }

    // MARK: Drawing

    private func drawHead(in context: inout GraphicsContext) {
        let body = Path(roundedRect: O.body, cornerRadius: O.bodyCornerRadius)
        // Behind the head, so the clip and the bump stay in view.
        if display.isActive {
            context.stroke(Path(roundedRect: O.body.insetBy(dx: -3, dy: -3), cornerRadius: O.bodyCornerRadius + 2),
                           with: .color(.accentColor), lineWidth: 3)
        }
        context.fill(Path(roundedRect: O.bump, cornerRadius: 3), with: .color(Color(hex: "8E8E93") ?? .gray))
        context.fill(Path(roundedRect: O.clip, cornerRadius: 2.5), with: .color(Color(hex: "F08A1C") ?? .orange))
        context.fill(body, with: .color(Color(white: 0.11)))

        // The top band: the body's top corners down to the band's bottom.
        var band = Path()
        let r = O.bodyCornerRadius
        band.move(to: CGPoint(x: 0, y: O.topBandBottom))
        band.addLine(to: CGPoint(x: 0, y: O.body.minY + r))
        band.addArc(center: CGPoint(x: r, y: O.body.minY + r), radius: r, startAngle: .degrees(180), endAngle: .degrees(270), clockwise: false)
        band.addLine(to: CGPoint(x: O.body.maxX - r, y: O.body.minY))
        band.addArc(center: CGPoint(x: O.body.maxX - r, y: O.body.minY + r), radius: r, startAngle: .degrees(270), endAngle: .degrees(360), clockwise: false)
        band.addLine(to: CGPoint(x: O.body.maxX, y: O.topBandBottom))
        band.closeSubpath()
        context.fill(band, with: .color(Color(white: 0.17)))

        for stripe in O.stripes {
            context.fill(Path(stripe), with: .color(Color(hex: "E6D23A") ?? .yellow))
        }
        context.fill(Path(roundedRect: O.heaterBlock, cornerRadius: 3), with: .color(Color(hex: "7C7C80") ?? .gray))
        var tip = Path()
        tip.addLines(O.tip)
        tip.closeSubpath()
        context.fill(tip, with: .color(Color(hex: "A1A1A6") ?? .gray))

        if colorScheme == .dark {
            context.stroke(body, with: .color(Color(white: 0.35)), lineWidth: 1)
        }

        let circle = Path(ellipseIn: CGRect(x: O.numberCenter.x - O.numberRadius, y: O.numberCenter.y - O.numberRadius,
                                            width: O.numberRadius * 2, height: O.numberRadius * 2))
        if display.isActive {
            context.fill(circle, with: .color(.accentColor))
        } else {
            context.stroke(circle, with: .color(Color(hex: "8E8E93") ?? .gray), lineWidth: 1.5)
        }
    }

    private func drawWindow(in context: inout GraphicsContext) {
        let window = Path(roundedRect: O.filamentWindow, cornerRadius: 5)
        if let colors = windowColors {
            context.drawLayer { layer in
                layer.clip(to: window)
                let width = O.filamentWindow.width / CGFloat(colors.count)
                for (index, color) in colors.enumerated() {
                    layer.fill(Path(CGRect(x: O.filamentWindow.minX + width * CGFloat(index), y: O.filamentWindow.minY,
                                           width: width + 0.5, height: O.filamentWindow.height)), with: .color(color))
                }
            }
        } else {
            context.drawLayer { layer in
                layer.clip(to: window)
                layer.fill(Path(O.filamentWindow), with: .color(Color(hex: "2C2C2E") ?? .black))
                var lines = Path()
                var x = O.filamentWindow.minX - O.filamentWindow.height
                while x < O.filamentWindow.maxX {
                    lines.move(to: CGPoint(x: x, y: O.filamentWindow.maxY))
                    lines.addLine(to: CGPoint(x: x + O.filamentWindow.height, y: O.filamentWindow.minY))
                    x += 6
                }
                layer.stroke(lines, with: .color(Color(hex: "3A3A3C") ?? .gray), lineWidth: 3)
            }
        }
        context.stroke(window, with: .color(Color(hex: "48484A") ?? .gray), lineWidth: 1)
    }

    private func drawGlow(in context: inout GraphicsContext) {
        guard display.glow != .none else { return }
        let full = display.glow == .full
        let rx: CGFloat = full ? 16 : 12
        let ry: CGFloat = full ? 9 : 7
        context.drawLayer { layer in
            layer.opacity = full ? 1 : 0.45
            layer.translateBy(x: O.nozzleCenter.x, y: O.nozzleCenter.y)
            layer.scaleBy(x: 1, y: ry / rx)
            layer.fill(Path(ellipseIn: CGRect(x: -rx, y: -rx, width: rx * 2, height: rx * 2)),
                       with: .radialGradient(Gradient(colors: [Self.orange.opacity(0.9), Self.orange.opacity(0)]),
                                             center: .zero, startRadius: 0, endRadius: rx))
        }
    }

    // MARK: Filament window

    private var windowColors: [Color]? {
        guard let fill = display.fill else { return nil }
        let colors = fill.hexes.compactMap(FilamentColors.normalizedHex).compactMap { Color(hex: $0) }
        return colors.isEmpty ? nil : colors
    }

    /// Dark text on a light window, white on a dark one.
    private var windowIsLight: Bool {
        guard let fill = display.fill else { return false }
        let lumas = fill.hexes.compactMap(FilamentColors.normalizedHex).compactMap { hex -> Double? in
            guard let rgb = ColorMatching.parseHex(String(hex.prefix(6))) else { return nil }
            return 0.2126 * Double(rgb.r) + 0.7152 * Double(rgb.g) + 0.0722 * Double(rgb.b)
        }
        guard !lumas.isEmpty else { return false }
        return lumas.reduce(0, +) / Double(lumas.count) > 0.6
    }

    /// The compact window names only the material: the label's first word.
    private var windowLabel: String? {
        switch detail {
        case .full: display.filamentLabel ?? display.emptyText
        case .compact: display.filamentLabel?.split(separator: " ").first.map(String.init) ?? display.emptyText
        }
    }

    // MARK: Text

    private func labels(scale: CGFloat) -> some View {
        ZStack(alignment: .topLeading) {
            Text("\(display.number)")
                .font(.system(size: (detail == .full ? 14 : 18) * scale, weight: .bold))
                .foregroundStyle(.white)
                .fitted(width: O.numberRadius * 1.6, scale: scale, center: O.numberCenter)

            if let windowLabel {
                let light = windowIsLight
                let empty = display.fill == nil
                Text(windowLabel)
                    .font(.system(size: (detail == .full ? 10 : 12) * scale, weight: empty ? .regular : .semibold))
                    .foregroundStyle(empty ? Self.secondaryText : (light ? Color(white: 0.07) : .white))
                    .shadow(color: light || empty ? .clear : .black.opacity(0.7), radius: 1.2 * scale)
                    .fitted(width: O.filamentWindow.width - 6, scale: scale,
                            center: CGPoint(x: O.filamentWindow.midX, y: O.filamentWindow.midY))
            }

            // The data's source sits in the top band, in both details.
            if let source = display.sourceLabel {
                Text(source)
                    .font(.system(size: 11 * scale, weight: .medium))
                    .foregroundStyle(display.sourceIsCue ? Self.orange : Self.secondaryText)
                    .fitted(width: O.sourceLabel.width, scale: scale,
                            center: CGPoint(x: O.sourceLabel.midX, y: O.sourceLabel.midY))
            }

            switch detail {
            case .compact:
                if let text = display.compactTemperatureText {
                    line(text, baseline: O.temperatureBaseline, size: 20, color: .white, scale: scale)
                }
            case .full:
                if let brand = display.brand {
                    line(brand, baseline: O.brandBaseline, size: 8, color: Self.secondaryText, scale: scale)
                }
                if let activity = display.activity {
                    line(activity.label, baseline: O.activityBaseline, size: 9,
                         color: activity == .printing ? Color(hex: "FF9F45") ?? .orange : Self.tertiaryText, scale: scale)
                }
                if let temperature = display.temperatureText {
                    HStack(spacing: 2 * scale) {
                        Text(temperature)
                        if display.glow == .faint { Image(systemName: "arrow.down") }
                    }
                    .font(.system(size: 11 * scale))
                    .foregroundStyle(.white)
                    .fitted(width: 92, scale: scale, center: CGPoint(x: 50, y: O.temperatureBaseline - 4))
                }
                if let weight = display.weightLeftText {
                    line(String(localized: "\(weight) left (toolhead)", comment: "Printer tab, toolhead: the remaining weight of the loaded spool, drawn on the toolhead. %@ is the weight, such as \"244 g\"."), baseline: O.weightBaseline, size: 10, color: .white, scale: scale)
                } else if let nozzle = display.nozzleText {
                    line(nozzle, baseline: O.weightBaseline, size: 8, color: Self.tertiaryText, scale: scale)
                }
                if let load = display.loadText {
                    line(load, baseline: O.loadBaseline, size: 8, color: Self.tertiaryText, scale: scale)
                }
            }

            if display.showsWarning {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 12 * scale))
                    .foregroundStyle(Self.orange)
                    .fitted(width: O.warningSign.width, scale: scale,
                            center: CGPoint(x: O.warningSign.midX, y: O.warningSign.midY))
            }
        }
    }

    /// A centred single line whose baseline sits at `baseline` units.
    private func line(_ text: String, baseline: CGFloat, size: CGFloat, color: Color, scale: CGFloat) -> some View {
        Text(text)
            .font(.system(size: size * scale))
            .foregroundStyle(color)
            .fitted(width: 92, scale: scale, center: CGPoint(x: 50, y: baseline - size * 0.35))
    }
}

private extension View {
    /// One line at most `width` units wide, centred at `center` (in units).
    func fitted(width: CGFloat, scale: CGFloat, center: CGPoint) -> some View {
        self
            .lineLimit(1)
            .minimumScaleFactor(0.5)
            .frame(width: width * scale)
            .position(x: center.x * scale, y: center.y * scale)
    }
}

// MARK: Previews

#if DEBUG
private enum Sample {
    static let empty = ToolheadDisplay(
        number: 1, isActive: false, filamentLabel: nil, fill: nil, emptyText: "Empty", brand: nil, activity: .parked,
        temperatureText: "32 °C", compactTemperatureText: "32°", glow: .none, loadText: nil, nozzleText: "0.4 mm",
        weightLeftText: nil, sourceLabel: nil, attention: [], accessibilityLabel: "T1, Empty, Parked, 32 °C")
    static let cooling = ToolheadDisplay(
        number: 3, isActive: false, filamentLabel: "PLA", fill: FilamentColors(hexes: ["F5F5F0"]), emptyText: nil,
        brand: "Bambu Lab", activity: .parked, temperatureText: "170 °C", compactTemperatureText: "170°", glow: .faint,
        loadText: "Loaded", nozzleText: nil, weightLeftText: "412 g", sourceLabel: "Printer", attention: [],
        accessibilityLabel: "T3, PLA, Bambu Lab, Parked, 170 °C, 412 g left, Loaded")
    static let printing = ToolheadDisplay(
        number: 4, isActive: true, filamentLabel: "PLA Silk", fill: FilamentColors(hexes: ["8B1A3A", "F0A010", "2A35B5"]),
        emptyText: nil, brand: "AzureFilm", activity: .printing, temperatureText: "215 / 215 °C",
        compactTemperatureText: "215°", glow: .full, loadText: "Loaded", nozzleText: nil, weightLeftText: "738 g",
        sourceLabel: "Printer", attention: ["Low filament"], accessibilityLabel: "T4, PLA Silk, AzureFilm, Printing")
}

private struct ToolheadRow: View {
    let detail: ToolheadDisplay.Detail
    var body: some View {
        HStack(spacing: 12) {
            ForEach([Sample.empty, Sample.cooling, Sample.printing], id: \.number) {
                U1ToolheadView(display: $0, detail: detail)
            }
        }
        .padding(16)
    }
}

#Preview("Full, light") { ToolheadRow(detail: .full).frame(width: 440) }
#Preview("Full, dark") { ToolheadRow(detail: .full).frame(width: 440).preferredColorScheme(.dark) }
#Preview("Compact, light") { ToolheadRow(detail: .compact).frame(width: 300) }
#Preview("Compact, dark") { ToolheadRow(detail: .compact).frame(width: 300).preferredColorScheme(.dark) }
#endif
