//
//  MmuUnitCard.swift
//  SpoolKid
//
//  Purpose: One multi-material unit of a Klipper printer: its name and its gates,
//  four to a row, each with what it holds and Happy Hare's gate number or AFC's lane name.
//  Render-only: the tab supplies the spools and opens the sheet.
//

//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

import SwiftUI

struct MmuUnitCard: View {
    let unit: MmuUnit
    let isOnline: Bool
    /// The Library spool in a gate, if any.
    let spool: (KlipperSlot) -> Spool?
    let open: (KlipperSlot) -> Void

    private static let columns = Array(repeating: GridItem(.flexible(), spacing: 4, alignment: .top), count: PrinterRowLayout.count)

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(unit.name)
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
            LazyVGrid(columns: Self.columns, spacing: 8) {
                ForEach(unit.gates) { gate in gateButton(gate) }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .opacity(isOnline ? 1 : 0.5)
        .disabled(!isOnline)
    }

    private func gateButton(_ gate: KlipperSlot) -> some View {
        let spool = spool(gate)
        let caption = KlipperSlotText.caption(gate, spool: spool)
        return Button { open(gate) } label: {
            VStack(spacing: 4) {
                AceBaySwatch(colors: KlipperSlotText.colors(gate, spool: spool), hasFilament: gate.fill != .empty, needsAttention: false)
                Text(verbatim: gate.number.map(String.init) ?? gate.name)
                    .font(.caption2.weight(.semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                Text(caption)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity, minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(verbatim: [gate.name, caption, spool?.listTitle].compactMap { $0 }.joined(separator: ", ")))
    }
}
