import Foundation

/// Audits a String Catalog (.xcstrings) for translation completeness. Test-target only.
nonisolated enum StringCatalogAudit {
    nonisolated struct Finding: Equatable {
        let key: String
        let language: String
        let problem: Problem
    }

    nonisolated enum Problem: Equatable {
        case missing
        case notReviewed(state: String)
        case missingPluralForms([String])
        case stale
        case pluralMismatch
        case placeholderMismatch
    }

    static let requiredPluralForms: [String: Set<String>] = [
        "de": ["one", "other"],
        "sl": ["one", "two", "few", "other"],
        "zh-Hans": ["other"],
        "it": ["one", "other"],
    ]

    nonisolated enum AuditError: Error { case malformed }

    static func findings(catalogJSON: Data, languages: [String]) throws -> [Finding] {
        guard let root = try JSONSerialization.jsonObject(with: catalogJSON) as? [String: Any] else {
            throw AuditError.malformed
        }
        let source = root["sourceLanguage"] as? String ?? "en"
        let strings = root["strings"] as? [String: Any] ?? [:]
        var result: [Finding] = []

        for key in strings.keys.sorted() {
            guard let entry = strings[key] as? [String: Any] else { continue }
            if (entry["shouldTranslate"] as? Bool) == false { continue }
            if (entry["extractionState"] as? String) == "stale" {
                result.append(Finding(key: key, language: "*", problem: .stale))
                continue
            }
            let all = entry["localizations"] as? [String: Any] ?? [:]
            // Text that differs per device is audited once per device.
            let devices = Set(all.values.flatMap { deviceForms($0)?.keys.map { $0 } ?? [] })
            for device in devices.isEmpty ? [nil] : devices.sorted().map(Optional.some) {
                let locs = all.mapValues { loc in device.map { self.loc(loc, on: $0) } ?? loc }
                for finding in findings(key: key, localizations: locs, source: source, languages: languages)
                where !result.contains(finding) {
                    result.append(finding)
                }
            }
        }
        return result
    }

    /// Keys that show an iPad the word iPhone or phone, in any language. The
    /// text is what the iPad gets, so a translation is caught on its own.
    static func keysNamingThePhoneOnIPad(catalogJSON: Data) throws -> [String] {
        guard let root = try JSONSerialization.jsonObject(with: catalogJSON) as? [String: Any] else {
            throw AuditError.malformed
        }
        let phone = #"(?i)iPhone|\b(smart|cell)?phones?\b|telefon|handy\b|cellulare|手机|电话"#
        let strings = root["strings"] as? [String: Any] ?? [:]
        return strings.keys.filter { key in
            var locs = (strings[key] as? [String: Any])?["localizations"] as? [String: Any] ?? [:]
            if locs["en"] == nil { locs["en"] = ["stringUnit": ["value": key]] }
            return locs.values.contains { node in
                allValues(loc(node, on: "ipad")).contains { $0.range(of: phone, options: .regularExpression) != nil }
            }
        }.sorted()
    }

    /// Every string under a localization, whatever it varies by.
    private static func allValues(_ node: Any) -> [String] {
        guard let node = node as? [String: Any] else { return [] }
        return node.flatMap { key, child in
            key == "value" ? [child as? String].compactMap { $0 } : allValues(child)
        }
    }

    private static func deviceForms(_ node: Any?) -> [String: Any]? {
        ((node as? [String: Any])?["variations"] as? [String: Any])?["device"] as? [String: Any]
    }

    /// What a localization shows on `device`: its own form, else `other`.
    private static func loc(_ node: Any, on device: String) -> Any {
        guard let forms = deviceForms(node) else { return node }
        return forms[device] ?? forms["other"] ?? [String: Any]()
    }

    private static func findings(
        key: String, localizations locs: [String: Any], source: String, languages: [String]
    ) -> [Finding] {
        var result: [Finding] = []
        // Without an explicit source localization the key is the English text.
        let sourceLoc = locs[source] as? [String: Any] ?? ["stringUnit": ["value": key]]
        let sourceIsPlural = pluralForms(sourceLoc) != nil
        let sourceSubstitutions = substitutions(sourceLoc)

        for lang in languages {
            guard let loc = locs[lang] as? [String: Any],
                  loc["stringUnit"] != nil || loc["variations"] != nil || loc["substitutions"] != nil
            else {
                result.append(Finding(key: key, language: lang, problem: .missing))
                continue
            }
            let required = requiredPluralForms[lang] ?? ["other"]
            var states: [String] = []
            var absent = Set<String>()

            if sourceIsPlural {
                let forms = pluralForms(loc)
                absent.formUnion(required.subtracting(forms?.keys.map { $0 } ?? []))
                for form in (forms ?? [:]).keys.sorted() where required.contains(form) {
                    states.append(contentsOf: unitState(forms?[form]).map { [$0] } ?? [])
                }
            } else {
                if pluralForms(loc) != nil {
                    result.append(Finding(key: key, language: lang, problem: .pluralMismatch))
                    continue
                }
                states.append(contentsOf: unitState(loc).map { [$0] } ?? [])
            }

            let targetSubstitutions = substitutions(loc)
            for name in sourceSubstitutions.keys.sorted() {
                let forms = pluralForms(targetSubstitutions[name])
                absent.formUnion(required.subtracting(forms?.keys.map { $0 } ?? []))
                for form in (forms ?? [:]).keys.sorted() where required.contains(form) {
                    states.append(contentsOf: unitState(forms?[form]).map { [$0] } ?? [])
                }
            }

            if placeholdersDiffer(source: sourceLoc, target: loc) {
                result.append(Finding(key: key, language: lang, problem: .placeholderMismatch))
            }
            if !absent.isEmpty {
                result.append(Finding(key: key, language: lang, problem: .missingPluralForms(absent.sorted())))
            }
            if states.contains("empty") {
                result.append(Finding(key: key, language: lang, problem: .missing))
            } else if let state = states.first(where: { $0 != "translated" }) {
                result.append(Finding(key: key, language: lang, problem: .notReviewed(state: state)))
            }
        }
        return result
    }

    // MARK: - Placeholder parity

    /// A specifier reduced to what must match: its argument position and its type.
    private nonisolated struct Specifier: Hashable {
        let position: Int
        let type: String
        var isCount: Bool { type == "int" }
    }

    private static let specifierPattern = try! NSRegularExpression(
        pattern: #"%(?:(\d+)\$)?(?:#@(\w+)@|[-+ 0#]*\d*(?:\.\d+)?(?:hh|h|ll|l|q|z|t|j)?([@dDiuUxXoOfeEgGcCsSpa]))"#
    )

    /// The specifiers of one string, with `%1$@` and `%@` read as the same thing:
    /// unnumbered ones take the next position in order.
    private static func specifiers(of text: String) -> Set<Specifier> {
        let value = text.replacingOccurrences(of: "%%", with: "")
        var result = Set<Specifier>()
        var next = 1
        let ns = value as NSString
        for match in specifierPattern.matches(in: value, range: NSRange(location: 0, length: ns.length)) {
            let explicit = match.range(at: 1).location != NSNotFound ? Int(ns.substring(with: match.range(at: 1))) : nil
            let position = explicit ?? next
            if explicit == nil { next += 1 }
            let type: String
            if match.range(at: 2).location != NSNotFound {
                type = "sub:" + ns.substring(with: match.range(at: 2))
            } else {
                let c = ns.substring(with: match.range(at: 3))
                type = "dDiuU".contains(c) ? "int" : c
            }
            result.insert(Specifier(position: position, type: type))
        }
        return result
    }

    /// Every string of a localization, keyed by where it sits: "" for a plain
    /// value, "plural:<form>" for a variation, "sub:<name>:<form>" under a substitution.
    private static func valuesByPath(_ loc: [String: Any]) -> [String: String] {
        var out: [String: String] = [:]
        func value(_ node: Any?) -> String? {
            ((node as? [String: Any])?["stringUnit"] as? [String: Any])?["value"] as? String
        }
        if let v = value(loc) { out[""] = v }
        for (form, node) in pluralForms(loc) ?? [:] { if let v = value(node) { out["plural:\(form)"] = v } }
        for (name, sub) in substitutions(loc) {
            for (form, node) in pluralForms(sub) ?? [:] { if let v = value(node) { out["sub:\(name):\(form)"] = v } }
        }
        return out
    }

    /// True when a target string's specifiers differ from the English source's by
    /// type or position. A plural `one`/`two`/`few` form may leave the count out
    /// ("Eine Spule"); `other` may not.
    private static func placeholdersDiffer(source: [String: Any], target: [String: Any]) -> Bool {
        let sourceValues = valuesByPath(source)
        for (path, value) in valuesByPath(target) {
            let parts = path.split(separator: ":", omittingEmptySubsequences: false).map(String.init)
            let form = parts.last.flatMap { path.isEmpty ? nil : $0 }
            let otherPath = form == nil ? path : (parts.dropLast() + ["other"]).joined(separator: ":")
            let own = sourceValues[path]
            let other = sourceValues[otherPath]
            guard own != nil || other != nil else { continue }
            let target = specifiers(of: value)
            // The English form at the same place, and the English `other`: a target
            // `one` carries the count when its language uses `one` for 21, 101, …
            var allowed: [Set<Specifier>] = [own, other].compactMap { $0.map(specifiers(of:)) }
            if let form, ["one", "two", "few"].contains(form), let other {
                allowed.append(specifiers(of: other).filter { !$0.isCount })
            }
            if !allowed.contains(target) { return true }
        }
        return false
    }

    private static func pluralForms(_ node: Any?) -> [String: Any]? {
        ((node as? [String: Any])?["variations"] as? [String: Any])?["plural"] as? [String: Any]
    }

    private static func substitutions(_ node: Any?) -> [String: Any] {
        (node as? [String: Any])?["substitutions"] as? [String: Any] ?? [:]
    }

    private static func unitState(_ node: Any?) -> String? {
        let unit = (node as? [String: Any])?["stringUnit"] as? [String: Any]
        guard let unit else { return nil }
        if ((unit["value"] as? String) ?? "").isEmpty { return "empty" }
        return unit["state"] as? String ?? "none"
    }

    /// Resolves `SpoolKid/Localizable.xcstrings` from this (or the calling test) file's path.
    static func repoCatalogURL(file: StaticString = #filePath) -> URL {
        URL(fileURLWithPath: "\(file)")
            .deletingLastPathComponent()   // SpoolKidTests
            .deletingLastPathComponent()   // repo root
            .appendingPathComponent("SpoolKid/Localizable.xcstrings")
    }
}
