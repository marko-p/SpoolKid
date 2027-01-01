//
//  AceUnitStrip.swift
//  SpoolKid
//
//  Purpose: One ACE 2 Pro unit as a narrow vertical strip for the wide Printer
//  tab: title, readings, dryer row, then four bay rows (swatch, state, the
//  toolhead each feeds). Each bay row publishes its port, the point on the
//  strip's inner edge where the feed line starts. Render-only.
//

//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

import SwiftUI

/// The point where each bay's line leaves its strip, one anchor per bay.
struct AcePortKey: PreferenceKey {
    static var defaultValue: [AceBayKey: Anchor<CGPoint>] { [:] }

    static func reduce(value: inout [AceBayKey: Anchor<CGPoint>], nextValue: () -> [AceBayKey: Anchor<CGPoint>]) {
        value.merge(nextValue()) { _, new in new }
    }
}

/// The caller sets the width.
struct AceUnitStrip: View {
    let unit: AceUnit
    let title: String?
    let isOnline: Bool
    let side: AceSide
    let spool: (AceBay) -> Spool?
    let position: (AceBay) -> FilamentPosition?
    let isStopping: Bool
    let openDryer: () -> Void
    let openBay: (AceBay) -> Void
    let stopDrying: () -> Void

    /// 10, not the card's 12: on the open Duo a strip is about 120 pt wide, and
    /// every point goes to the bay state ("Unloading" needs about 55 pt).
    private static var padding: CGFloat { 10 }

    private var badge: String? { AceText.badge(unit) }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            // One line, shrunk if need be: wrapped, "ACE 2 Pro · a" broke before the "·".
            if title != nil || badge != nil {
                HStack(spacing: 4) {
                    if let title { Text(title).font(.headline).lineLimit(1).minimumScaleFactor(0.7) }
                    Spacer(minLength: 0)
                    if let badge { StatusBadge(label: badge, tint: .accentColor).fixedSize() }
                }
                .padding(.horizontal, Self.padding)
            }
            if unit.isLinked {
                if let readings = AceText.readings(unit) {
                    Text(readings)
                        .font(.subheadline.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .padding(.horizontal, Self.padding)
                }
                dryerRow
            } else {
                Text(AceText.summary(unit))
                    .font(.subheadline).foregroundStyle(.secondary)
                    .padding(.horizontal, Self.padding)
            }
            VStack(spacing: 0) {
                ForEach(unit.bays) { bay in
                    bayRow(bay)
                }
            }
            .padding(.top, 4)
        }
        .padding(.vertical, Self.padding)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .disabled(!isOnline)
        .opacity(isOnline ? 1 : 0.5)
    }

    /// Text and button side by side; the button drops under the text when there is no room.
    private var dryerRow: some View {
        let line = Button(action: openDryer) {
            Text(AceText.dryerLine(unit.dryer))
                .font(.subheadline)
                .foregroundStyle(unit.dryer.state == .fault ? Color.orange : Color.primary)
                .multilineTextAlignment(.leading)
                // As many lines as it needs; in the narrow strip it was cut after two.
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        let action = AceDryerControl.action(for: unit.dryer.state)
        let button = action.map { action in
            Button(action.title, action: action.isStop ? stopDrying : openDryer)
                .buttonStyle(.bordered)
                .controlSize(.large)
                .fixedSize()
                .disabled(action.isStop && isStopping)
        }
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                line
                button
            }
            VStack(alignment: .leading, spacing: 0) {
                line
                button
            }
        }
        .padding(.horizontal, Self.padding)
    }

    private func bayRow(_ bay: AceBay) -> some View {
        let state = AceText.bayState(bay, position: position(bay), short: true)
        let needsAttention = bay.isBlocked || bay.error != nil
        let row = Button { openBay(bay) } label: {
            HStack(spacing: 6) {
                AceBaySwatch(colors: AceBayColors.colors(for: bay, spool: spool(bay)), hasFilament: bay.hasFilament, needsAttention: needsAttention)
                VStack(alignment: .leading, spacing: 2) {
                    Text(state)
                        .font(.caption)
                        .foregroundStyle(needsAttention ? Color.orange : Color.secondary)
                        // Two words wrap at the space ("Wird / entladen"); one word
                        // shrinks to fit rather than hyphenating ("Unload-ing").
                        .lineLimit(state.contains(" ") ? 2 : 1)
                        .minimumScaleFactor(0.75)
                        .multilineTextAlignment(.leading)
                    // Blank when the bay feeds no toolhead, as on the card.
                    Text(verbatim: bay.toolhead.map { "T\($0 + 1)" } ?? " ")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            // The state text may run nearly to the edge: the narrow Duo strip needs the room.
            .padding(.leading, Self.padding)
            .padding(.trailing, 4)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!unit.isLinked)
        .opacity(unit.isLinked ? 1 : 0.4)
        .accessibilityLabel(AceBayText.accessibilityLabel(bay, state: state))
        return Group {
            if unit.isLinked {
                row.anchorPreference(key: AcePortKey.self, value: side == .left ? .trailing : .leading) {
                    [AceBayKey(unit: unit.object, lane: bay.lane): $0]
                }
            } else {
                row
            }
        }
    }
}

// MARK: - Previews

#if DEBUG
private struct AceStripPreview: View {
    let width: CGFloat

    var body: some View {
        ScrollView {
            HStack(alignment: .top, spacing: 8) {
                AceUnitStrip(unit: AcePreviewData.unit("a", dryer: AcePreviewData.dryer(.drying, target: 45, left: 74)), title: "ACE 2 Pro A", isOnline: true, side: .left, spool: { _ in nil }, position: { _ in nil }, isStopping: false, openDryer: {}, openBay: { _ in }, stopDrying: {})
                    .frame(width: width)
                AceUnitStrip(unit: AcePreviewData.unit("b", dryer: AcePreviewData.dryer(.fault)), title: "ACE 2 Pro B", isOnline: true, side: .right, spool: { _ in nil }, position: { _ in nil }, isStopping: false, openDryer: {}, openBay: { _ in }, stopDrying: {})
                    .frame(width: width)
                AceUnitStrip(unit: AcePreviewData.unit("c", linked: false), title: "ACE 2 Pro C", isOnline: true, side: .left, spool: { _ in nil }, position: { _ in nil }, isStopping: false, openDryer: {}, openBay: { _ in }, stopDrying: {})
                    .frame(width: width)
            }
            .padding()
        }
        .background(Color(.systemGroupedBackground))
    }
}

#Preview("128 pt") { AceStripPreview(width: 128) }
#Preview("220 pt") { AceStripPreview(width: 220) }
#Preview("128 pt, xxxLarge") { AceStripPreview(width: 128).dynamicTypeSize(.xxxLarge) }
#Preview("220 pt, xxxLarge") { AceStripPreview(width: 220).dynamicTypeSize(.xxxLarge) }
#endif
