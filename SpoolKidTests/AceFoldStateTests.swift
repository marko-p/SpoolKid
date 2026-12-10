//
//  AceFoldStateTests.swift
//  SpoolKidTests
//
//  Purpose: Which ACE 2 Pro unit cards are folded: toggling, the stored
//  string's round trip, and an empty store meaning every card is folded.
//

import Testing
@testable import SpoolKid

struct AceFoldStateTests {

    @Test func toggleOpensAndFolds() {
        var state = AceFoldState(stored: "")
        #expect(state.isFolded("ace2k_a"))
        state.toggle("ace2k_a")
        #expect(!state.isFolded("ace2k_a"))
        #expect(state.isFolded("ace2k_b"))
        state.toggle("ace2k_a")
        #expect(state.isFolded("ace2k_a"))
    }

    @Test func storedRoundTrips() {
        var state = AceFoldState(stored: "")
        state.toggle("ace2k_b")
        state.toggle("ace2k_a")
        #expect(state.stored == "ace2k_a\nace2k_b")
        #expect(AceFoldState(stored: state.stored) == state)
    }

    @Test func emptyStoredIsAllFolded() {
        let state = AceFoldState(stored: "")
        #expect(state.opened.isEmpty)
        #expect(state.isFolded("ace2k_a"))
    }
}
