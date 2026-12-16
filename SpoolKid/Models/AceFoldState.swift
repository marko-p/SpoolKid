//
//  AceFoldState.swift
//  SpoolKid
//
//  Purpose: Which ACE 2 Pro unit cards the user has opened on the Printer tab;
//  every other card is folded, so cards start folded. Stored as one
//  newline-joined string, sorted, so equal sets store equal strings. Pure: the
//  view reads and writes the string through @AppStorage.
//

//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

nonisolated struct AceFoldState: Equatable {
    /// The opened units' objects (`AceUnit.object`, such as "ace2k a").
    var opened: Set<String>

    /// An empty string opens nothing: every card is folded.
    init(stored: String) {
        opened = Set(stored.split(separator: "\n").map(String.init))
    }

    func isFolded(_ unit: String) -> Bool { !opened.contains(unit) }

    mutating func toggle(_ unit: String) {
        if opened.contains(unit) {
            opened.remove(unit)
        } else {
            opened.insert(unit)
        }
    }

    var stored: String { opened.sorted().joined(separator: "\n") }
}
