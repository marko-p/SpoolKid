//
//  EightDigitColorTests.swift
//  SpoolKidTests
//
//  Issue #30: an 8-digit color (RRGGBBAA, as Spoolman stores a translucent
//  filament) is a color, not an error. Its alpha reaches the tag and wins
//  over TD; a translucent tag read back gives an 8-digit color.
//

import Testing
import Foundation
@testable import SpoolKid

struct EightDigitColorTests {
    // MARK: Parsing ignores the alpha pair

    @Test func parseHexReadsTheRGBOfAnEightDigitColor() throws {
        let rgb = try #require(ColorMatching.parseHex("F45900B3"))
        let expected = try #require(ColorMatching.parseHex("F45900"))
        #expect(rgb == expected)
    }

    @Test func normalizeGivesTheRGBOfAnEightDigitColor() {
        #expect(ColorMatching.normalize("#f45900b3") == "F45900")
    }

    @Test(arguments: ["F45900B", "F45900B3A", "F45900ZZ"])
    func otherLengthsAndJunkStayInvalid(hex: String) {
        #expect(ColorMatching.parseHex(hex) == nil)
        #expect(ColorMatching.normalize(hex) == nil)
    }

    @Test func anEightDigitColorPassesTagValidation() {
        let data = FilamentTagData(
            material: "PETG", brand: "Siddament", colorHex: "F45900B3",
            minNozzleTemp: 230, maxNozzleTemp: 250, minBedTemp: 70, maxBedTemp: 80
        )
        #expect(data.validate() == nil)
    }

    // MARK: The color's own alpha

    @Test(arguments: [("F45900B3", 179), ("f45900b3", 179), ("#F45900B3", 179), ("F45900", nil), ("F45900FF", nil), ("F4590000", nil), ("junk", nil)] as [(String, Int?)])
    func hexAlpha(hex: String, expected: Int?) {
        #expect(FilamentOpacity.hexAlpha(hex) == expected)
    }

    @Test func theColorsAlphaBeatsTD() {
        #expect(FilamentOpacity.alphaToWrite(hexAlpha: 179, td: 5, carried: 10, format: .openSpool, enabled: true) == 179)
    }

    @Test func theColorsAlphaFollowsThePreferenceAndFormat() {
        #expect(FilamentOpacity.alphaToWrite(hexAlpha: 179, td: nil, carried: nil, format: .openSpool, enabled: false) == nil)
        #expect(FilamentOpacity.alphaToWrite(hexAlpha: 179, td: nil, carried: nil, format: .elegoo, enabled: true) == nil)
    }

    @Test func theFormOffersTheSwitchForAColorWithAlpha() {
        #expect(FilamentOpacity.offersWriteSwitch(hexAlpha: 179, td: nil, format: .openSpool))
        #expect(!FilamentOpacity.offersWriteSwitch(hexAlpha: 179, td: nil, format: .elegoo))
        #expect(!FilamentOpacity.offersWriteSwitch(hexAlpha: nil, td: nil, format: .openSpool))
    }

    // MARK: Writing

    private func built(format: TagFormat, colorHex: String = "F45900B3", td: Double? = 5, enabled: Bool = true) -> FilamentTagData {
        WriteTagFormAssembler.buildTagData(
            format: format, name: "Translucent Orange", material: "PETG", subtype: "", brand: "Siddament",
            colorHex: colorHex, minNozzleTemp: 230, maxNozzleTemp: 250, minBedTemp: 70, maxBedTemp: 80,
            spoolmanId: nil, writeSpoolID: false,
            transmissionDistance: td, carriedAlpha: nil, writesOpacity: enabled
        )
    }

    @Test(arguments: [TagFormat.openSpool, .openPrintTag, .openTag3D, .tigerTag, .elegoo, .anycubicACE])
    func theFormWritesSixDigitsAndTheColorsAlpha(format: TagFormat) {
        let data = built(format: format)
        #expect(data.colorHex == "F45900")
        #expect(data.colorAlpha == (format.carriesAlpha ? 179 : nil))
    }

    @Test func preferenceOffWritesTheRGBOpaque() {
        let data = built(format: .openSpool, enabled: false)
        #expect(data.colorHex == "F45900")
        #expect(data.colorAlpha == nil)
    }

    @Test func anOpenSpoolTagGetsSixDigitsAndAnAlphaKey() throws {
        let encoded = try #require(TagFormatService.shared.encode(data: built(format: .openSpool), format: .openSpool))
        let json = try #require(String(data: encoded, encoding: .utf8))
        #expect(json.contains("\"color_hex\":\"F45900\""))
        #expect(json.contains("\"alpha\":\"B3\""))
    }

    @Test func aSpoolWriteSplitsItsFilamentsEightDigitColor() {
        let filament = Filament(id: 1, material: "PETG", colorHex: "F45900B3", extra: ["td": "5"])
        let spool = Spool(
            id: 9, filament: filament, remainingWeight: 500, initialWeight: 1000,
            spoolWeight: 200, statusId: nil, externalId: nil, purchaseDate: nil
        )
        let data = WriteTagFormAssembler.spoolWriteData(
            for: spool, format: .tigerTag, writesSpoolID: false, spoolIDsResolveViaSpoolLink: true,
            writesOpacity: true
        )
        #expect(data.colorHex == "F45900")
        #expect(data.colorAlpha == 179)
    }

    // MARK: Reading back

    @Test func aTranslucentTagGivesAnEightDigitPrimary() {
        let data = FilamentTagData(
            material: "PETG", brand: "Siddament", colorHex: "F45900", additionalColorHexes: ["00FF00"],
            minNozzleTemp: 230, maxNozzleTemp: 250, minBedTemp: 70, maxBedTemp: 80, colorAlpha: 179
        )
        #expect(data.colors.hexes == ["F45900B3", "00FF00"])
    }

    @Test func anOpaqueTagKeepsSixDigits() {
        let data = FilamentTagData(
            material: "PETG", brand: "Siddament", colorHex: "F45900",
            minNozzleTemp: 230, maxNozzleTemp: 250, minBedTemp: 70, maxBedTemp: 80
        )
        #expect(data.colors.hexes == ["F45900"])
    }

    @Test func aTranslucentRoundTripKeepsTheColor() throws {
        let encoded = try #require(TagFormatService.shared.encode(data: built(format: .openSpool, td: nil), format: .openSpool))
        let decoded = try #require(TagFormatService.shared.decode(payload: encoded, mimeType: "application/json"))
        #expect(decoded.colors.hexes == ["F45900B3"])
    }
}
