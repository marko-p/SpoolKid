//
//  AssignAllTests.swift
//  SpoolKidTests
//
//  Purpose: Assign All on the Printer tab: which toolheads it covers, what
//  its strip and popup say, and that a failure never stops or hides the rest.
//

//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

import Testing
@testable import SpoolKid

@MainActor
struct AssignAllTests {
    private func spool(_ id: Int, _ name: String) -> Spool {
        Spool(
            id: id,
            filament: Filament(id: id, name: name, material: "PETG", vendor: Vendor(id: 1, name: "AzureFilm"), colorHex: "FFFFFF"),
            extra: [:], statusId: nil, externalId: nil, purchaseDate: nil
        )
    }

    private func head(_ index: Int) -> ToolheadState {
        ToolheadState(index: index, material: "PETG", vendor: "Generic", colorHexes: ["FFFFFF"], alpha: 255,
                      isLoaded: true, isOfficial: false, spoolID: nil)
    }

    @Test func itemsKeepToolheadOrderAndSkipNoOffer() {
        let heads = (0..<4).map(head)
        let offers = [0: spool(10, "A"), 2: spool(12, "C"), 3: spool(13, "D")]
        let items = AssignAll.items(toolheads: heads.reversed()) { offers[$0.index] }
        #expect(items.map(\.toolhead) == [0, 2, 3])
        #expect(items.map(\.spool.id) == [10, 12, 13])
    }

    @Test func stripTextNamesSpoolmanOnlyWhenSpoolmanGetsTheID() {
        #expect(AssignAll.stripText(count: 3, spoolman: true).contains("Spoolman"))
        let library = AssignAll.stripText(count: 3, spoolman: false)
        #expect(library.contains("Library"))
        #expect(!library.contains("Spoolman"))
    }

    @Test func stripTextSingular() {
        let text = AssignAll.stripText(count: 1, spoolman: true)
        #expect(text.contains("1 toolhead"))
        #expect(!text.contains("toolheads"))
    }

    @Test func confirmationLinesListEachPairingAndWarnings() {
        let items = [AssignAllItem(toolhead: 0, spool: spool(10, "A")), AssignAllItem(toolhead: 1, spool: spool(11, "B"))]
        let text = AssignAll.confirmationLines(items) { item in item.toolhead == 1 ? "Careful" : nil }
        let lines = text.split(separator: "\n").map(String.init)
        #expect(lines.count == 3)
        #expect(lines[0].hasPrefix("T1 ←"))
        #expect(lines[1].hasPrefix("T2 ←"))
        #expect(lines[2] == "Careful")
    }

    @Test func runContinuesAfterAFailureAndReportsOnlyFailures() async {
        let items = (0..<3).map { AssignAllItem(toolhead: $0, spool: spool(10 + $0, "S")) }
        let outcomes: [Int: ToolheadWriteOutcome?] = [0: .confirmed, 1: .failed("x"), 2: .notConfirmed]
        var performed: [Int] = []
        let failures = await AssignAll.run(items) { item in
            performed.append(item.toolhead)
            return outcomes[item.toolhead] ?? nil
        }
        #expect(performed == [0, 1, 2])
        #expect(failures.map(\.item.toolhead) == [1, 2])
        #expect(failures[0].message == "x")
        #expect(failures[1].message == ToolheadWriteOutcome.notConfirmed.message)
    }

    @Test func runReportsANilOutcomeAsNotConfirmed() async {
        let items = [AssignAllItem(toolhead: 0, spool: spool(10, "S"))]
        let failures = await AssignAll.run(items) { _ in nil }
        #expect(failures.count == 1)
    }
}
