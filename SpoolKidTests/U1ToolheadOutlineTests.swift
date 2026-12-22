//
//  U1ToolheadOutlineTests.swift
//  SpoolKidTests
//
//  The toolhead drawing's proportions and where its text sits.
//

import Testing
import CoreGraphics
@testable import SpoolKid

@Test func theBodyIsAboutOneToTwo() {
    let r = U1ToolheadOutline.body.width / U1ToolheadOutline.body.height
    #expect(r > 0.5 && r < 0.55)
}

@Test func theNozzleAndConnectorAreCentred() {
    #expect(U1ToolheadOutline.heaterBlock.midX == U1ToolheadOutline.size.width / 2)
    #expect(U1ToolheadOutline.bump.midX == U1ToolheadOutline.size.width / 2)
    #expect(U1ToolheadOutline.heaterBlock.minY >= U1ToolheadOutline.body.maxY)
}

@Test func theStripesAndWindowSitInsideTheBody() {
    for stripe in U1ToolheadOutline.stripes { #expect(U1ToolheadOutline.body.contains(stripe)) }
    #expect(U1ToolheadOutline.body.contains(U1ToolheadOutline.filamentWindow))
}

@Test func theSourceLabelIsCentredAndClearOfTheWarningSign() {
    let label = U1ToolheadOutline.sourceLabel
    let sign = U1ToolheadOutline.warningSign
    #expect(label.midX == U1ToolheadOutline.body.midX)
    #expect(!label.intersects(sign))
    #expect(U1ToolheadOutline.body.contains(label))
    #expect(U1ToolheadOutline.body.contains(sign))
    #expect(max(label.maxY, sign.maxY) <= U1ToolheadOutline.topBandBottom)
}
