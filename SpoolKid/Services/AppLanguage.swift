//
//  AppLanguage.swift
//  SpoolKid
//
//  Which of the shipped languages the app is showing, and how to name it.
//  iOS owns the language choice (Settings → SpoolKid → Language); this only
//  reports it for the Language row in Settings.
//

import Foundation

nonisolated enum AppLanguage {
    /// The languages the app ships a translation for. `en` is the source.
    static let supported = ["en", "de", "sl", "zh-Hans", "it"]

    /// The first preferred localization the app ships, else English.
    static func current(preferredLocalizations: [String] = Bundle.main.preferredLocalizations) -> String {
        preferredLocalizations.first { supported.contains($0) } ?? "en"
    }

    /// The language's name in itself ("Deutsch"), capitalized with its own locale.
    static func displayName(for code: String) -> String {
        let locale = Locale(identifier: code)
        return (locale.localizedString(forIdentifier: code) ?? code).capitalized(with: locale)
    }
}
