//
//  LocalizationRenderingTests.swift
//  SpoolKidTests
//
//  Renders catalog entries in a chosen language. `String(localized:locale:)`
//  only formats numbers and dates, so the language is picked through a
//  `LocalizedStringResource`, which reads the matching lproj from the app.
//

import Testing
import Foundation
@testable import SpoolKid

struct LocalizationRenderingTests {

    private func spoolCount(_ count: Int, in id: String) -> String {
        String(localized: LocalizedStringResource("\(count) spools", locale: Locale(identifier: id), comment: "Number of spools. %lld is the count; the catalog has plural forms."))
    }

    private func replaceLine(spool: Int, toolhead: String, in id: String) -> String {
        String(localized: LocalizedStringResource("Replaces Spoolman spool #\(spool) on \(toolhead).", locale: Locale(identifier: id), comment: "Assign Spool confirmation, 'What Happens Next' list. First %lld is a Spoolman spool ID; %@ is the toolhead's name, such as T2."))
    }

    /// Slovenian has four plural forms: one (1, 101…), two (2, 102…), few (3, 4, 103…) and other.
    @Test func slovenianSpoolCountForms() {
        #expect(spoolCount(1, in: "sl") == "1 kolut")
        #expect(spoolCount(101, in: "sl") == "101 kolut")
        #expect(spoolCount(2, in: "sl") == "2 koluta")
        #expect(spoolCount(102, in: "sl") == "102 koluta")
        #expect(spoolCount(3, in: "sl") == "3 koluti")
        #expect(spoolCount(4, in: "sl") == "4 koluti")
        #expect(spoolCount(103, in: "sl") == "103 koluti")
        #expect(spoolCount(5, in: "sl") == "5 kolutov")
        #expect(spoolCount(0, in: "sl") == "0 kolutov")
        // English really is a different rendering, so the language was selected.
        #expect(spoolCount(2, in: "en") == "2 spools")
    }

    /// Italian has two plural forms: one (1) and other (0, 2, 5…).
    @Test func italianSpoolCountForms() {
        #expect(spoolCount(1, in: "it") == "1 bobina")
        #expect(spoolCount(0, in: "it") == "0 bobine")
        #expect(spoolCount(2, in: "it") == "2 bobine")
        #expect(spoolCount(5, in: "it") == "5 bobine")
    }

    /// Every translation keeps both values, wherever its word order puts them.
    @Test func placeholderOrderSurvivesTranslation() {
        for id in ["de", "sl", "zh-Hans", "it"] {
            let line = replaceLine(spool: 12, toolhead: "T2", in: id)
            #expect(line.contains("12"), "\(id): \(line)")
            #expect(line.contains("T2"), "\(id): \(line)")
        }
        // German, Slovenian, Chinese and Italian are translated, so they differ from English.
        let english = replaceLine(spool: 12, toolhead: "T2", in: "en")
        #expect(english == "Replaces Spoolman spool #12 on T2.")
        #expect(replaceLine(spool: 12, toolhead: "T2", in: "de") != english)
        #expect(replaceLine(spool: 12, toolhead: "T2", in: "sl") == "Zamenja kolut Spoolman #12 na: T2.")
        #expect(replaceLine(spool: 12, toolhead: "T2", in: "it") != english)
        // Chinese puts the toolhead before the spool, so the positional placeholders swap.
        #expect(replaceLine(spool: 12, toolhead: "T2", in: "zh-Hans") == "将替换 T2 上的 Spoolman 料盘 #12。")
    }
    /// A word with two meanings has two catalog keys, so each language can tell them apart.
    /// English reads the same for both; Chinese does not.
    @Test func homonymsRenderSeparately() {
        func render(_ resource: LocalizedStringResource) -> String { String(localized: resource) }
        let en = Locale(identifier: "en"), zh = Locale(identifier: "zh-Hans")
        #expect(render(LocalizedStringResource("Close (color match)", defaultValue: "Close", locale: en, comment: "Color Matching result: how close a spool's color is to the picked color; a small difference. Not the Close button.")) == "Close")
        #expect(render(LocalizedStringResource("Close", locale: zh, comment: "Button at the bottom of an in-app message that closes it.")) == "关闭")
        #expect(render(LocalizedStringResource("Close (color match)", defaultValue: "Close", locale: zh, comment: "Color Matching result: how close a spool's color is to the picked color; a small difference. Not the Close button.")) == "接近")
        #expect(render(LocalizedStringResource("Link (NDEF record type)", defaultValue: "Link", locale: zh, comment: "Inspect Tag screen: type of a well-known web address record, in the record heading. A noun (a web link), not the Link button.")) == "链接")
        #expect(render(LocalizedStringResource("Low (fill level)", defaultValue: "Low", locale: zh, comment: "Spool fill level label (25 to 50% left). Label under a counter on the Spool Status card on Home.")) == "偏低")
        #expect(render(LocalizedStringResource("Empty (fill level)", defaultValue: "Empty", locale: zh, comment: "Spool fill level label (no filament left). Label under a counter on the Spool Status card on Home.")) == "已空")
    }

    @Test func italianHomonymsRenderSeparately() {
        func render(_ resource: LocalizedStringResource) -> String { String(localized: resource) }
        let it = Locale(identifier: "it")
        let close = render(LocalizedStringResource("Close", locale: it, comment: "Button at the bottom of an in-app message that closes it."))
        let near = render(LocalizedStringResource("Close (color match)", defaultValue: "Close", locale: it, comment: "Color Matching result: how close a spool's color is to the picked color; a small difference. Not the Close button."))
        #expect(close == "Chiudi")
        #expect(near == "Vicino")
        #expect(close != near)
        #expect(near != "Close")
    }
}
