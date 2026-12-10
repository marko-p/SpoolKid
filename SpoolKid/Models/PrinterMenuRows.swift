//
//  PrinterMenuRows.swift
//  SpoolKid
//
//  Purpose: The rows of the Printer tab's title menu. A printer's address shows
//  only when another saved printer has the same name, so the rows can be told
//  apart. While the selected printer is busy, the others are listed but disabled:
//  switching would abandon work in progress.
//

//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

import Foundation

nonisolated struct PrinterMenuRow: Equatable, Identifiable {
    let id: UUID
    let title: String
    /// The address, only when another printer has the same name.
    let subtitle: String?
    let isSelected: Bool
    let isEnabled: Bool
}

nonisolated enum PrinterMenuRows {
    static func rows(printers: [SavedPrinter], selected: UUID?, busy: Bool) -> [PrinterMenuRow] {
        printers.map { printer in
            let isSelected = printer.id == selected
            let sharesName = printers.contains { $0.id != printer.id && $0.name == printer.name }
            return PrinterMenuRow(
                id: printer.id,
                title: printer.name,
                subtitle: sharesName ? printer.address : nil,
                isSelected: isSelected,
                isEnabled: isSelected || !busy
            )
        }
    }
}
