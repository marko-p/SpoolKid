//
//  PrinterMenuRowsTests.swift
//  SpoolKidTests
//
//  The Printer tab's title menu rows: the address shows only when names collide,
//  the selected printer is marked, and a busy printer disables the others.
//

import Foundation
import Testing
@testable import SpoolKid

struct PrinterMenuRowsTests {
    private func printer(_ name: String, _ address: String) -> SavedPrinter {
        SavedPrinter(
            id: UUID(), name: name, address: address, model: .snapmakerU1,
            aceFirstSide: .left, aceFillOrder: .acrossFirst
        )
    }

    @Test func duplicateNamesShowAddress() {
        let first = printer("Snapmaker U1", "http://10.0.0.5")
        let second = printer("Snapmaker U1", "http://10.0.0.6")
        let rows = PrinterMenuRows.rows(printers: [first, second], selected: first.id, busy: false)
        #expect(rows.map(\.subtitle) == ["http://10.0.0.5", "http://10.0.0.6"])
    }

    @Test func uniqueNamesHaveNoSubtitle() {
        let first = printer("Shop", "http://10.0.0.5")
        let second = printer("Workshop", "http://10.0.0.6")
        let rows = PrinterMenuRows.rows(printers: [first, second], selected: first.id, busy: false)
        #expect(rows.allSatisfy { $0.subtitle == nil })
        #expect(rows.map(\.title) == ["Shop", "Workshop"])
    }

    @Test func busyDisablesOtherPrinters() {
        let first = printer("Shop", "http://10.0.0.5")
        let second = printer("Workshop", "http://10.0.0.6")
        let rows = PrinterMenuRows.rows(printers: [first, second], selected: first.id, busy: true)
        #expect(rows[0].isEnabled)
        #expect(!rows[1].isEnabled)
    }

    @Test func selectedIsMarked() {
        let first = printer("Shop", "http://10.0.0.5")
        let second = printer("Workshop", "http://10.0.0.6")
        let rows = PrinterMenuRows.rows(printers: [first, second], selected: second.id, busy: false)
        #expect(rows.map(\.isSelected) == [false, true])
        #expect(rows.allSatisfy { $0.isEnabled })
    }
}
