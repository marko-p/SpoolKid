//
//  PrinterPickerMenu.swift
//  SpoolKid
//
//  Purpose: The Printer tab's title: the shown printer's name with a chevron. Its
//  menu lists the saved printers to switch to, then Add Printer and Printer
//  Settings. It is also how to leave a printer that is offline.
//

//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

import SwiftUI
import os.log

/// Equatable on what it shows, and not observing the registry: a redraw while
/// the menu is open makes it flicker, and the Printer tab redraws whenever the
/// printer's state changes. The caller applies `.equatable()`.
struct PrinterPickerMenu: View, Equatable {
    private static let logger = Logger(subsystem: "com.markopraprotnik.SpoolKid", category: "PrinterPickerMenu")
    let registry: PrinterRegistry
    let title: String
    let rows: [PrinterMenuRow]
    @Binding var showsAdd: Bool
    @Binding var showsSettings: Bool

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.registry === rhs.registry && lhs.title == rhs.title && lhs.rows == rhs.rows
    }

    var body: some View {
        Menu {
            ForEach(rows) { row in
                Button {
                    choose(row.id)
                } label: {
                    if row.isSelected {
                        Label { rowText(row) } icon: { Image(systemName: "checkmark") }
                    } else {
                        rowText(row)
                    }
                }
                .disabled(!row.isEnabled)
            }
            Divider()
            Button { showsAdd = true } label: {
                Label { Text("Add Printer…", comment: "Printer tab title menu: opens the form that adds a printer.") } icon: { Image(systemName: "plus") }
            }
            Button { showsSettings = true } label: {
                Label { Text("Printer Settings…", comment: "Printer tab title menu: opens the settings of the printer that is showing.") } icon: { Image(systemName: "gearshape") }
            }
        } label: {
            HStack(spacing: 4) {
                Text(title)
                    .font(.headline)
                    .lineLimit(1)
                Image(systemName: "chevron.down")
                    .font(.caption.weight(.bold))
            }
            // The fixed colour, as the Group By title: a bar button's tint must not colour it.
            .foregroundStyle(Color.primary)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .accessibilityLabel(Text("Printer: \(title)", comment: "Accessibility label of the Printer tab title menu. The placeholder is the shown printer's name."))
    }

    @ViewBuilder
    private func rowText(_ row: PrinterMenuRow) -> some View {
        if let subtitle = row.subtitle {
            VStack(alignment: .leading) {
                Text(row.title)
                Text(subtitle).font(.caption)
            }
        } else {
            Text(row.title)
        }
    }

    /// Shows the chosen printer (the Printer tab connects it), unless it is already showing or the switch was refused.
    private func choose(_ id: UUID) {
        let before = registry.selected?.id
        guard before != id else { return }
        guard registry.select(id) else {
            Self.logger.error("The printer switch was refused: the shown printer is busy.")
            return
        }
    }
}
