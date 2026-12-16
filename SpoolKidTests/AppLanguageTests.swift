//
//  AppLanguageTests.swift
//  SpoolKidTests
//

import Foundation
import Testing
@testable import SpoolKid

struct AppLanguageTests {
    @Test func currentPicksShippedLanguage() {
        #expect(AppLanguage.current(preferredLocalizations: ["de"]) == "de")
        #expect(AppLanguage.current(preferredLocalizations: ["it"]) == "it")
    }

    @Test func currentFallsBackToEnglish() {
        #expect(AppLanguage.current(preferredLocalizations: ["fr"]) == "en")
        #expect(AppLanguage.current(preferredLocalizations: ["zh-Hant"]) == "en")
    }

    @Test func displayNamesAreEndonyms() {
        #expect(AppLanguage.displayName(for: "en") == "English")
        #expect(AppLanguage.displayName(for: "de") == "Deutsch")
        #expect(AppLanguage.displayName(for: "sl") == "Slovenščina")
        #expect(AppLanguage.displayName(for: "it") == "Italiano")
        // Foundation on the iOS 26.5 simulator returns this form for zh-Hans.
        #expect(AppLanguage.displayName(for: "zh-Hans") == "简体中文")
    }
}
