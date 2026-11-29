//
//  TipPopoverStyleTests.swift
//  SpoolKidTests
//
//  TipKit's popover close button does nothing on iPad, so only there a tip
//  is drawn as a TipView in a plain popover; every iPhone keeps popoverTip.
//

import Testing
import UIKit
@testable import SpoolKid

struct TipPopoverStyleTests {

    @Test func anIPadDrawsTheTipInItsOwnPopover() {
        #expect(TipPopoverStyle.style(for: .pad) == .tipViewInPopover)
    }

    @Test func anIPhoneKeepsTipKitsPopover() {
        #expect(TipPopoverStyle.style(for: .phone) == .system)
    }
}
