import Foundation
import Testing
@testable import SpoolKid

struct StringCatalogAuditTests {
    private func catalog(_ strings: String) -> Data {
        Data("{\"sourceLanguage\":\"en\",\"version\":\"1.0\",\"strings\":{\(strings)}}".utf8)
    }

    private func unit(_ value: String, _ state: String = "translated") -> String {
        "{\"stringUnit\":{\"state\":\"\(state)\",\"value\":\"\(value)\"}}"
    }

    private func plural(_ forms: [String]) -> String {
        let body = forms.map { "\"\($0)\":\(unit("x"))" }.joined(separator: ",")
        return "{\"variations\":{\"plural\":{\(body)}}}"
    }

    @Test func reportsMissingLanguage() throws {
        let json = catalog("\"Save\":{\"localizations\":{\"en\":\(unit("Save"))}}")
        let found = try StringCatalogAudit.findings(catalogJSON: json, languages: ["de"])
        #expect(found == [.init(key: "Save", language: "de", problem: .missing)])
    }

    @Test func reportsNeedsReview() throws {
        let json = catalog("\"Save\":{\"localizations\":{\"en\":\(unit("Save")),\"de\":\(unit("Speichern", "needs_review"))}}")
        let found = try StringCatalogAudit.findings(catalogJSON: json, languages: ["de"])
        #expect(found == [.init(key: "Save", language: "de", problem: .notReviewed(state: "needs_review"))])
    }

    @Test func requiresSlovenianDualAndFew() throws {
        let json = catalog("\"%lld spools\":{\"localizations\":{\"en\":\(plural(["one", "other"])),\"sl\":\(plural(["one", "other"]))}}")
        let found = try StringCatalogAudit.findings(catalogJSON: json, languages: ["sl"])
        #expect(found == [.init(key: "%lld spools", language: "sl", problem: .missingPluralForms(["few", "two"]))])
    }

    @Test func italianPluralNeedsItsForms() throws {
        let json = catalog("\"%lld spools\":{\"localizations\":{\"en\":\(plural(["one", "other"])),\"it\":\(plural(["other"]))}}")
        let found = try StringCatalogAudit.findings(catalogJSON: json, languages: ["it"])
        #expect(found == [.init(key: "%lld spools", language: "it", problem: .missingPluralForms(["one"]))])
    }

    @Test func skipsDoNotTranslate() throws {
        let json = catalog("\"SpoolKid\":{\"shouldTranslate\":false,\"localizations\":{\"en\":\(unit("SpoolKid"))}}")
        let found = try StringCatalogAudit.findings(catalogJSON: json, languages: ["de", "sl", "zh-Hans"])
        #expect(found.isEmpty)
    }

    @Test func reportsStale() throws {
        let json = catalog("\"Old\":{\"extractionState\":\"stale\",\"localizations\":{\"en\":\(unit("Old"))}}")
        let found = try StringCatalogAudit.findings(catalogJSON: json, languages: ["de", "sl"])
        #expect(found == [.init(key: "Old", language: "*", problem: .stale)])
    }

    @Test func acceptsComplete() throws {
        let json = catalog("""
        "Save":{"localizations":{"en":\(unit("Save")),"de":\(unit("Speichern")),"sl":\(unit("Shrani")),"zh-Hans":\(unit("保存"))}},
        "%lld spools":{"localizations":{"en":\(plural(["one", "other"])),"de":\(plural(["one", "other"])),"sl":\(plural(["one", "two", "few", "other"])),"zh-Hans":\(plural(["other"]))}}
        """)
        let found = try StringCatalogAudit.findings(catalogJSON: json, languages: ["de", "sl", "zh-Hans"])
        #expect(found.isEmpty)
    }

    @Test func reportsEmptyLocalizationAsMissing() throws {
        let json = catalog("\"Save\":{\"localizations\":{\"en\":\(unit("Save")),\"de\":{}}}")
        let found = try StringCatalogAudit.findings(catalogJSON: json, languages: ["de"])
        #expect(found == [.init(key: "Save", language: "de", problem: .missing)])
    }

    @Test func reportsPluralSourceWithPlainTarget() throws {
        let json = catalog("\"%lld spools\":{\"localizations\":{\"en\":\(plural(["one", "other"])),\"de\":\(unit("Spulen"))}}")
        let found = try StringCatalogAudit.findings(catalogJSON: json, languages: ["de"])
        #expect(found == [.init(key: "%lld spools", language: "de", problem: .missingPluralForms(["one", "other"]))])
    }

    @Test func reportsPlainSourceWithPluralTarget() throws {
        let json = catalog("\"Spools\":{\"localizations\":{\"en\":\(unit("Spools")),\"de\":\(plural(["one", "other"]))}}")
        let found = try StringCatalogAudit.findings(catalogJSON: json, languages: ["de"])
        #expect(found == [.init(key: "Spools", language: "de", problem: .pluralMismatch)])
    }

    private func substitution(_ forms: [String], state: String = "translated") -> String {
        let body = forms.map { "\"\($0)\":\(unit("x", state))" }.joined(separator: ",")
        return "{\"argNum\":1,\"formatSpecifier\":\"lld\",\"variations\":{\"plural\":{\(body)}}}"
    }

    private func withSubstitution(_ forms: [String], state: String = "translated") -> String {
        "{\"stringUnit\":{\"state\":\"translated\",\"value\":\"%#@n@\"},\"substitutions\":{\"n\":\(substitution(forms, state: state))}}"
    }

    @Test func checksPluralFormsUnderSubstitutions() throws {
        let json = catalog("\"%lld spools\":{\"localizations\":{\"en\":\(withSubstitution(["one", "other"])),\"sl\":\(withSubstitution(["one", "other"]))}}")
        let found = try StringCatalogAudit.findings(catalogJSON: json, languages: ["sl"])
        #expect(found == [.init(key: "%lld spools", language: "sl", problem: .missingPluralForms(["few", "two"]))])
    }

    @Test func acceptsCompleteSubstitutions() throws {
        let json = catalog("\"%lld spools\":{\"localizations\":{\"en\":\(withSubstitution(["one", "other"])),\"sl\":\(withSubstitution(["one", "two", "few", "other"]))}}")
        let found = try StringCatalogAudit.findings(catalogJSON: json, languages: ["sl"])
        #expect(found.isEmpty)
    }

    @Test func reportsNotReviewedOncePerLanguage() throws {
        let json = catalog("\"%lld spools\":{\"localizations\":{\"en\":\(plural(["one", "other"])),\"de\":{\"variations\":{\"plural\":{\"one\":\(unit("a", "needs_review")),\"other\":\(unit("b", "needs_review"))}}}}}")
        let found = try StringCatalogAudit.findings(catalogJSON: json, languages: ["de"])
        #expect(found == [.init(key: "%lld spools", language: "de", problem: .notReviewed(state: "needs_review"))])
    }

    @Test func reportsUnitWithoutState() throws {
        let json = catalog("\"Save\":{\"localizations\":{\"en\":\(unit("Save")),\"de\":{\"stringUnit\":{\"value\":\"Speichern\"}}}}")
        let found = try StringCatalogAudit.findings(catalogJSON: json, languages: ["de"])
        #expect(found == [.init(key: "Save", language: "de", problem: .notReviewed(state: "none"))])
    }

    @Test func reportsEmptyValue() throws {
        let json = catalog("\"Save\":{\"localizations\":{\"en\":\(unit("Save")),\"de\":\(unit(""))}}")
        let found = try StringCatalogAudit.findings(catalogJSON: json, languages: ["de"])
        #expect(found == [.init(key: "Save", language: "de", problem: .missing)])
    }

    private func pluralValues(_ forms: [String: String]) -> String {
        let body = forms.keys.sorted().map { "\"\($0)\":\(unit(forms[$0]!))" }.joined(separator: ",")
        return "{\"variations\":{\"plural\":{\(body)}}}"
    }

    @Test func reportsDroppedPlaceholder() throws {
        let json = catalog("\"%@ has %lld\":{\"localizations\":{\"en\":\(unit("%@ has %lld")),\"de\":\(unit("%@ hat"))}}")
        let found = try StringCatalogAudit.findings(catalogJSON: json, languages: ["de"])
        #expect(found == [.init(key: "%@ has %lld", language: "de", problem: .placeholderMismatch)])
    }

    @Test func reportsPlaceholderOfTheWrongType() throws {
        let json = catalog("\"Hello %@\":{\"localizations\":{\"en\":\(unit("Hello %@")),\"de\":\(unit("Hallo %lld"))}}")
        let found = try StringCatalogAudit.findings(catalogJSON: json, languages: ["de"])
        #expect(found == [.init(key: "Hello %@", language: "de", problem: .placeholderMismatch)])
    }

    /// Most entries carry no `en` localization: the key is the English text.
    @Test func checksPlaceholdersAgainstTheKeyWhenEnglishIsAbsent() throws {
        let bad = catalog("\"%@ has %lld\":{\"localizations\":{\"de\":\(unit("%@ hat"))}}")
        #expect(try StringCatalogAudit.findings(catalogJSON: bad, languages: ["de"]) == [.init(key: "%@ has %lld", language: "de", problem: .placeholderMismatch)])
        let good = catalog("\"%@ has %lld\":{\"localizations\":{\"de\":\(unit("%1$@ hat %2$lld"))}}")
        #expect(try StringCatalogAudit.findings(catalogJSON: good, languages: ["de"]).isEmpty)
    }

    @Test func reportsAddedPlaceholder() throws {
        let json = catalog("\"Hello\":{\"localizations\":{\"en\":\(unit("Hello")),\"de\":\(unit("Hallo %@"))}}")
        let found = try StringCatalogAudit.findings(catalogJSON: json, languages: ["de"])
        #expect(found == [.init(key: "Hello", language: "de", problem: .placeholderMismatch)])
    }

    @Test func positionalSpecifiersMatchSequentialOnes() throws {
        let json = catalog("\"%@ in %lld\":{\"localizations\":{\"en\":\(unit("%1$@ in %2$lld")),\"de\":\(unit("%2$lld in %1$@"))}}")
        #expect(try StringCatalogAudit.findings(catalogJSON: json, languages: ["de"]).isEmpty)
        let swapped = catalog("\"%@ in %lld\":{\"localizations\":{\"en\":\(unit("%@ in %lld")),\"de\":\(unit("%2$@ in %1$lld"))}}")
        #expect(try StringCatalogAudit.findings(catalogJSON: swapped, languages: ["de"]) == [.init(key: "%@ in %lld", language: "de", problem: .placeholderMismatch)])
    }

    @Test func pluralOneMayOmitTheCountButOtherMayNot() throws {
        let en = pluralValues(["one": "%lld spool", "other": "%lld spools"])
        let ok = catalog("\"%lld spools\":{\"localizations\":{\"en\":\(en),\"de\":\(pluralValues(["one": "Eine Spule", "other": "%lld Spulen"]))}}")
        #expect(try StringCatalogAudit.findings(catalogJSON: ok, languages: ["de"]).isEmpty)
        let bad = catalog("\"%lld spools\":{\"localizations\":{\"en\":\(en),\"de\":\(pluralValues(["one": "Eine Spule", "other": "Spulen"]))}}")
        #expect(try StringCatalogAudit.findings(catalogJSON: bad, languages: ["de"]) == [.init(key: "%lld spools", language: "de", problem: .placeholderMismatch)])
    }

    @Test func checksPlaceholdersInsideSubstitutionForms() throws {
        func sub(_ forms: [String: String]) -> String {
            let body = forms.keys.sorted().map { "\"\($0)\":\(unit(forms[$0]!))" }.joined(separator: ",")
            return "{\"stringUnit\":{\"state\":\"translated\",\"value\":\"%#@n@\"},\"substitutions\":{\"n\":{\"argNum\":1,\"formatSpecifier\":\"lld\",\"variations\":{\"plural\":{\(body)}}}}}"
        }
        let en = sub(["one": "%lld spool", "other": "%lld spools"])
        let json = catalog("\"%lld spools\":{\"localizations\":{\"en\":\(en),\"zh-Hans\":\(sub(["other": "个料盘"]))}}")
        #expect(try StringCatalogAudit.findings(catalogJSON: json, languages: ["zh-Hans"]) == [.init(key: "%lld spools", language: "zh-Hans", problem: .placeholderMismatch)])
    }

    private func perDevice(_ forms: [String: String]) -> String {
        let body = forms.keys.sorted().map { "\"\($0)\":\(unit(forms[$0]!))" }.joined(separator: ",")
        return "{\"variations\":{\"device\":{\(body)}}}"
    }

    @Test func auditsEveryDevicesText() throws {
        let en = perDevice(["ipad": "This iPad has %@", "other": "This iPhone has %@"])
        let good = catalog("\"This iPhone has %@\":{\"localizations\":{\"en\":\(en),\"de\":\(perDevice(["ipad": "Dieses iPad hat %@", "other": "Dieses iPhone hat %@"]))}}")
        #expect(try StringCatalogAudit.findings(catalogJSON: good, languages: ["de"]).isEmpty)
        let bad = catalog("\"This iPhone has %@\":{\"localizations\":{\"en\":\(en),\"de\":\(perDevice(["ipad": "Dieses iPad", "other": "Dieses iPhone hat %@"]))}}")
        #expect(try StringCatalogAudit.findings(catalogJSON: bad, languages: ["de"]) == [.init(key: "This iPhone has %@", language: "de", problem: .placeholderMismatch)])
    }

    @Test func findsThePhoneInAnIPadsTranslation() throws {
        let json = catalog("\"Hold it near\":{\"localizations\":{\"sl\":\(unit("Pridržite ob telefon"))}},\"This iPhone\":{\"localizations\":{\"en\":\(perDevice(["ipad": "This iPad", "other": "This iPhone"]))}}")
        #expect(try StringCatalogAudit.keysNamingThePhoneOnIPad(catalogJSON: json) == ["Hold it near"])
    }

    /// No text may call an iPad a phone: give it an iPad form (Vary by Device
    /// in the String Catalog). (0.40 TestFlight report.)
    @Test func noTextCallsTheIPadAPhone() throws {
        // Shown only while the device's own NFC reads or writes; an iPad has none.
        let needsDeviceNFC = [
            "Hold a blank tag near your iPhone to copy onto it.",
            "Hold your iPhone near a location tag",
            "Hold your iPhone near a spool tag",
            "Hold your iPhone near a spool's tag to see what it holds and what you can do next.",
            "Hold your iPhone near the NFC tag to read.",
            "Hold your iPhone near the NFC tag to write (ACE format).",
            "Hold your iPhone near the NFC tag to write.",
            "Hold your iPhone near the same tag to clear it.",
            "Hold your iPhone near the tag to make it a location tag.",
            "Hold your iPhone near the tag to make it a slot tag.",
            "Hold your iPhone near the tag to read all of it.",
            "That's the tag you scanned. Tap Clone Tag again and hold a blank tag.",
            "The iPhone can't reach the tag on the printer. Take the spool off first.",
            "This tag is now set up. Hold it near again to write.",
            "Update this tag, and your iPhone can open Assign Spools from it even when SpoolKid is closed.",
            "Write Other Side with iPhone",
            "Write Tag with iPhone",
            "iOS stopped the NFC scan. Try again in a moment. If it keeps happening, restart your iPhone.",
        ]
        // Means an iPhone on an iPad too: the job needs one.
        let meansAnIPhone = [
            "Location tags are written with the iPhone.",
            "Read by the printer's RFID reader. iPhones can't read this type of tag.",
            "Slot tags are written with the iPhone.",
            "This format needs a tag the printer can't write. Use the iPhone.",
            "This tag's type could not be identified, so SpoolKid won't format it. Use the iPhone.",
        ]
        let found = try StringCatalogAudit.keysNamingThePhoneOnIPad(
            catalogJSON: Data(contentsOf: StringCatalogAudit.repoCatalogURL()))
        #expect(Set(found) == Set(needsDeviceNFC + meansAnIPhone))
    }

    @Test func shippedCatalogIsComplete() throws {
        let languages = ["de", "sl", "zh-Hans", "it"]
        let localizable = StringCatalogAudit.repoCatalogURL()
        let infoPlist = localizable.deletingLastPathComponent().appendingPathComponent("InfoPlist.xcstrings")
        for url in [localizable, infoPlist] {
            let found = try StringCatalogAudit.findings(catalogJSON: Data(contentsOf: url), languages: languages)
            #expect(found == [], "\(url.lastPathComponent)")
        }
    }

    @Test func everyTranslatableEntryHasAComment() throws {
        let localizable = StringCatalogAudit.repoCatalogURL()
        let infoPlist = localizable.deletingLastPathComponent().appendingPathComponent("InfoPlist.xcstrings")
        for url in [localizable, infoPlist] {
            let data = try Data(contentsOf: url)
            let root = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
            let strings = root["strings"] as? [String: Any] ?? [:]
            if url == localizable { #expect(strings.count > 1000) }
            var uncommented: [String] = []
            for key in strings.keys.sorted() {
                guard let entry = strings[key] as? [String: Any],
                      (entry["shouldTranslate"] as? Bool) != false else { continue }
                let comment = (entry["comment"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                if comment.isEmpty { uncommented.append(key) }
            }
            #expect(uncommented == [], "\(url.lastPathComponent)")
        }
    }
}
