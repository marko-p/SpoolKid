import XCTest

extension XCUIApplication {
    /// Pins the app to English so UI tests that match on visible text stay
    /// deterministic whatever language the simulator or a test plan uses.
    func pinEnglish() {
        launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
    }
}
