//
//  DashboardArrangementTests.swift
//  SpoolKidTests
//
//  Home's arrangement by width class, and the 45/55 column split.
//

import Testing
import Foundation
@testable import SpoolKid

@Test func compactIsOneColumn() {
    #expect(DashboardArrangement.decide(isRegularWidth: false, showsColors: true) == .oneColumn)
    #expect(DashboardArrangement.decide(isRegularWidth: false, showsColors: false) == .oneColumn)
}

@Test func wideWithColorsSplits() {
    #expect(DashboardArrangement.decide(isRegularWidth: true, showsColors: true) == .numbersAndColors)
}

@Test func wideWithoutColorsIsCapped() {
    #expect(DashboardArrangement.decide(isRegularWidth: true, showsColors: false) == .oneColumnCapped)
}

@Test func columnsSplit45to55() {
    let widths = DashboardArrangement.columnWidths(total: 835, spacing: 16)
    #expect(abs(widths.left - 368.55) < 0.01)
    #expect(abs(widths.right - 450.45) < 0.01)
}
