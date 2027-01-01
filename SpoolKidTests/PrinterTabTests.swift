//
//  PrinterTabTests.swift
//  SpoolKidTests
//
//  Printer tab rules. The status fixtures follow what a U1 on 2.0.0-paxx12-24
//  returned on 2026-11-07, including the 0 in CARD_UID when no tag is read.
//

import Testing
import Combine
import Foundation
import Observation
import os
@testable import SpoolKid

private func config(types: [String] = ["NONE", "NONE", "NONE", "PETG"], spoolIDs: [Int] = [0, 0, 0, 4], official: [Bool] = [false, false, false, true]) -> [String: Any] {
    [
        "filament_type": types,
        "filament_vendor": types.map { $0 == "NONE" ? "NONE" : "AzureFilm" },
        "filament_sub_type": types.map { $0 == "NONE" ? "NONE" : "" },
        "filament_color_rgba": ["FFFFFFFF", "FFFFFFFF", "FFFFFFFF", "E1E1E1FF"],
        "filament_color_multi": (0..<4).map { index -> [String: Any] in
            ["nums": 1, "alpha": 255, "mode": 0, "colors": [index == 3 ? "E1E1E1" : "FFFFFF"]]
        },
        "filament_official": official,
        "filament_exist": [false, false, false, true],
        "filament_spool_id": spoolIDs
    ]
}

private func spool(id: Int = 9, td: String? = nil, vendor: String = "Pol\"ar;") -> Spool {
    let filament = Filament(
        id: 3, name: "Clear", material: "PETG", vendor: Vendor(id: 1, name: vendor), colorHex: "1A2B3C",
        extra: td.map { ["td": $0] }
    )
    return Spool(
        id: id, filament: filament, remainingWeight: 500, initialWeight: 1000,
        spoolWeight: 200, statusId: nil, externalId: nil, purchaseDate: nil
    )
}

struct PrinterStackTests {
    @Test func theFirmwareVersionNamesTheExtendedFirmware() {
        #expect(PrinterStack.detect(softwareVersion: "2.0.0-paxx12-24", objects: []) == .extendedFirmware)
    }

    @Test func afcObjectsAloneAreNotBespok3D() {
        #expect(PrinterStack.detect(softwareVersion: "2.0.0", objects: ["AFC", "AFC_lane E0"]) == .stock)
    }

    @Test func bespok3DHasItsOwnObject() {
        #expect(PrinterStack.detect(softwareVersion: "2.0.0", objects: ["bespok3d_rfid"]) == .bespok3d)
    }

    @Test func bespok3DIsNamedByItsMoonrakerConfigFiles() {
        let files = ["moonraker.conf", "bespok3d/moonraker/main.cfg"]
        #expect(PrinterStack.detect(softwareVersion: "2.0.0.205_20260914173503", objects: ["AFC"], configFiles: files) == .bespok3d)
        #expect(PrinterStack.detect(softwareVersion: "2.0.0", objects: [], configFiles: ["moonraker.conf"]) == .stock)
        #expect(PrinterStack.bespok3d.label == "Stock + Bespok3d")
    }

    @Test func theExtendedFirmwareWinsOverLeftoverBespok3DFiles() {
        let files = ["bespok3d/moonraker/main.cfg"]
        #expect(PrinterStack.detect(softwareVersion: "2.0.0-paxx12-24", objects: [], configFiles: files) == .extendedFirmware)
    }

    @Test(arguments: [
        ("[components]\nrfid: snapmaker\nupgrade: testing", PrinterReaderMode.builtIn),
        ("[components]\nrfid: openrfid", .openRFID),
        ("[components]\nrfid: openrfid-generic", .openRFID),
        ("[components]\nrfid: external", .external),
        ("[components]\nrfid: something-new", .unknown),
        ("[other]\nrfid: openrfid", .builtIn),
        ("[components]\n# rfid: openrfid\n", .builtIn),
        ("", .builtIn)
    ])
    func readerModeComesFromTheConfig(text: String, mode: PrinterReaderMode) {
        #expect(PrinterReaderMode.parse(extendedConfig: text) == mode)
    }

    @Test func theBuiltInReaderReadsOnlyOpenSpool() {
        let capabilities = PrinterCapabilities.of(.extendedFirmware, readerMode: .builtIn, hasSpoolman: true)
        #expect(capabilities.tagFormatsRead == [.openSpool])
        #expect(capabilities.assignsSpoolID)
    }

    @Test func theU1OffersTheMaterialsItHasSettingsFor() {
        #expect(PrinterProfile.snapmakerU1.materials == [
            "PLA", "PLA-CF", "PETG", "PETG-CF", "ABS", "ASA", "PC", "PC-ABS", "PA", "PA-CF", "PA-GF",
            "PA6-CF", "PA6-GF", "PAHT-CF", "TPU", "PEBA", "PVA"
        ])
    }

    @Test func onlyTheU1sMaterialsAreKept() {
        let u1 = PrinterProfile.snapmakerU1
        #expect(u1.material(matching: "petg") == "PETG")
        #expect(u1.material(matching: "PLA+") == "")
        #expect(u1.material(matching: "NONE") == "")
        #expect(u1.material(matching: nil) == "")
    }

    @Test func everyManufacturerGetsAllTheU1sSubtypes() {
        let u1 = PrinterProfile.snapmakerU1
        #expect(u1.subtypes(for: "PETG") == ["HF", "PolyLite", "Translucent"])
        #expect(u1.subtypes(for: "TPU") == ["90A", "95A HF"])
        #expect(u1.subtypes(for: "ASA") == [])
        #expect(u1.subtypes(for: "PLA").contains("Full Spectrum"))
        #expect(u1.subtypes(for: "PLA").contains("PolyTerra"))
    }

    @Test func onlyTheU1sSubtypesAreKept() {
        let u1 = PrinterProfile.snapmakerU1
        #expect(u1.subtype(matching: "matte", material: "PLA") == "Matte")
        #expect(u1.subtype(matching: "Matte", material: "PETG") == "")
        #expect(u1.subtype(matching: "NONE", material: "TPU") == "")
    }

    @Test func noSpoolmanNoSpoolID() {
        #expect(!PrinterCapabilities.of(.extendedFirmware, readerMode: .builtIn, hasSpoolman: false).assignsSpoolID)
    }
}

struct ToolheadStateTests {
    private func state(_ index: Int, detect: [[String: Any]]? = nil) -> ToolheadState? {
        var status: [String: [String: Any]] = ["print_task_config": config()]
        if let detect { status["filament_detect"] = ["info": detect] }
        return ToolheadState.parse(index: index, status: status)
    }

    @Test func anEmptyToolheadHasNoData() throws {
        let toolhead = try #require(state(0))
        #expect(!toolhead.hasData)
        #expect(toolhead.source == .empty)
        #expect(toolhead.colorHexes.isEmpty)
        #expect(toolhead.name == "T1")
    }

    @Test func aSpoolmanToolheadParses() throws {
        let toolhead = try #require(state(3))
        #expect(toolhead.material == "PETG")
        #expect(toolhead.vendor == "AzureFilm")
        #expect(toolhead.subtype == nil)
        #expect(toolhead.colorHexes == ["E1E1E1"])
        #expect(toolhead.spoolID == 4)
        #expect(toolhead.isLoaded)
        #expect(toolhead.source == .spoolman)
    }

    @Test func noSuchToolheadIsNil() {
        #expect(state(4) == nil)
    }

    @Test func cardUIDIsZeroWithoutATag() {
        #expect(ToolheadState.uid(from: 0) == nil)
        #expect(ToolheadState.uid(from: [Int]()) == nil)
    }

    @Test func cardUIDBytesBecomeNormalisedHex() {
        #expect(ToolheadState.uid(from: [0x04, 0xE8, 0x15, 0x56, 0xC9, 0x2A, 0x81]) == "04E81556C92A81")
    }

    @Test func aPrintBlocksWrites() {
        #expect(PrinterActivity.parse(status: ["print_stats": ["state": "printing"], "virtual_sdcard": ["progress": 0.42]]) == .printing(percent: 42))
        #expect(PrinterActivity.parse(status: ["print_stats": ["state": "paused"]]).blocksWrites)
        #expect(PrinterActivity.parse(status: ["print_stats": ["state": "paused"], "virtual_sdcard": ["progress": 0.42]]) == .paused(percent: 42))
        #expect(!PrinterActivity.parse(status: ["print_stats": ["state": "standby"]]).blocksWrites)
    }

    @Test func activityPercentRoundsDownLikeTheU1() {
        #expect(PrinterActivity.parse(status: ["print_stats": ["state": "printing"], "virtual_sdcard": ["progress": 0.0296]]) == .printing(percent: 2))
    }
}

@MainActor
struct PrinterCommandsTests {
    @Test func aSpoolBecomesOneCommand() {
        let assignment = ToolheadAssignment(spool: spool(td: "5"), sendsSpoolID: true)
        #expect(PrinterCommands.assign(assignment, toolhead: 2, force: false)
            == #"SET_PRINT_FILAMENT_CONFIG CONFIG_EXTRUDER=2 VENDOR="Polar" FILAMENT_TYPE="PETG" FILAMENT_SUBTYPE="Transparent" COLOR_NUMS=1 COLORS=1A2B3C MULTI_MODE=0 ALPHA=94 FILAMENT_SPOOL_ID=9"#)
    }

    @Test func noSpoolIDWhenTheServersDiffer() {
        let text = PrinterCommands.assign(ToolheadAssignment(spool: spool(), sendsSpoolID: false), toolhead: 0, force: true)
        #expect(!text.contains("FILAMENT_SPOOL_ID"))
        #expect(text.hasSuffix("ALPHA=255 FORCE=1"))
    }

    @Test func textThatWouldEndTheCommandIsDropped() {
        #expect(PrinterCommands.sanitized("A\"B;C#D*E\\F\nG") == "ABCDEFG")
    }

    @Test func aMatchingToolheadConfirms() {
        let assignment = ToolheadAssignment(spool: spool(vendor: "Polar"), sendsSpoolID: true)
        var state = ToolheadState(index: 0, material: "petg", vendor: "POLAR", subtype: nil, colorHexes: ["1A2B3C"], alpha: 255, isLoaded: false, isOfficial: false, spoolID: 9)
        #expect(PrinterCommands.confirms(assignment, state: state))
        state.spoolID = nil
        #expect(!PrinterCommands.confirms(assignment, state: state))
        state.spoolID = 9
        state.colorHexes = ["FFFFFF"]
        #expect(!PrinterCommands.confirms(assignment, state: state))
    }
}

@MainActor
struct ToolheadMismatchTests {
    private let tag = ToolheadTagData(vendor: "Polar", material: "PETG", subtype: "Silk", colorHexes: ["1A2B3C"], alpha: 255)

    private func head(material: String = "PETG", colors: [String] = ["1A2B3C"], tag: ToolheadTagData?) -> ToolheadState {
        ToolheadState(index: 0, material: material, colorHexes: colors, alpha: 255, isLoaded: true, isOfficial: true, tag: tag)
    }

    @Test func noTagNoMismatch() {
        #expect(ToolheadMismatch.of(head(tag: nil), spool: spool()) == nil)
    }

    @Test func aMatchingToolheadIsQuiet() {
        #expect(ToolheadMismatch.of(head(tag: tag), spool: spool()) == nil)
    }

    @Test func aBlankedSubtypeIsNotAMismatch() {
        var state = head(tag: tag)
        state.subtype = nil
        #expect(ToolheadMismatch.of(state, spool: nil) == nil)
    }

    private let other = ToolheadTagData(vendor: "Polar", material: "PETG", subtype: nil, colorHexes: ["FF0000"], alpha: 255)

    @Test func noLibrarySpoolOnlyComparesThePrinter() {
        let mismatch = ToolheadMismatch.of(head(colors: ["FFFFFF"], tag: tag), spool: nil)
        #expect(mismatch == ToolheadMismatch(printerMatchesTag: false, printerMatchesLibrary: nil, libraryMatchesTag: nil))
        #expect(mismatch?.title == "Printer Doesn't Match the Tag")
    }

    /// The reported case: SpoolLink gave the printer the Library's data.
    @Test func thePrinterFollowingTheLibraryIsNamed() {
        let mismatch = ToolheadMismatch.of(head(tag: other), spool: spool())
        #expect(mismatch == ToolheadMismatch(printerMatchesTag: false, printerMatchesLibrary: true, libraryMatchesTag: false))
        #expect(mismatch?.message == "The printer is using the Library spool. The tag says otherwise.")
        #expect(mismatch?.title == "Tag and Library Don't Match")
        #expect(mismatch?.printerUsesNeither == false)
    }

    @Test func thePrinterFollowingTheTagIsNamed() {
        let mismatch = ToolheadMismatch.of(head(colors: ["FF0000"], tag: other), spool: spool())
        #expect(mismatch == ToolheadMismatch(printerMatchesTag: true, printerMatchesLibrary: false, libraryMatchesTag: false))
        #expect(mismatch?.message == "The printer is using the tag. The Library spool says otherwise.")
    }

    @Test func thePrinterUsingNeither() {
        let agreeing = ToolheadMismatch.of(head(material: "PLA", tag: tag), spool: spool())
        #expect(agreeing == ToolheadMismatch(printerMatchesTag: false, printerMatchesLibrary: false, libraryMatchesTag: true))
        #expect(agreeing?.printerUsesNeither == true)
        #expect(agreeing?.title == "Printer Doesn't Match the Tag")
        let allDiffer = ToolheadMismatch.of(head(colors: ["FFFFFF"], tag: other), spool: spool())
        #expect(allDiffer?.message == "The tag, the Library and the printer all differ.")
    }

    /// The U1 can't write tags (paxx12-24 has read, clear and query only), so
    /// the iPhone does, and only a tag it can write: the U1 reports "NTAG".
    @Test func onlyAnNTAGIsWrittenWithTheIPhone() {
        #expect(ToolheadMismatch.phoneWritesTag(tagType: "NTAG", deviceReadsNFC: true))
        #expect(ToolheadMismatch.phoneWritesTag(tagType: "ntag", deviceReadsNFC: true))
        // An iPad has no NFC to write it with.
        #expect(!ToolheadMismatch.phoneWritesTag(tagType: "NTAG", deviceReadsNFC: false))
        for other in [nil, "", "M1", "MIFARE", "Mifare Classic"] as [String?] {
            #expect(!ToolheadMismatch.phoneWritesTag(tagType: other, deviceReadsNFC: true))
        }
    }
}

@MainActor
struct FilamentCorrectionTests {
    private let tag = ToolheadTagData(vendor: "Snapmaker", material: "PLA", subtype: nil, colorHexes: ["F4C032"], alpha: 255)

    @Test func takesTheTagsMaterialAndColors() {
        let correction = FilamentCorrection.from(tag: tag, spool: spool(), spools: [spool()])
        #expect(correction.material == "PLA")
        #expect(correction.colorHexes == ["F4C032"])
        #expect(correction.note == nil)
    }

    /// Issue #30: the toolhead's alpha rides on the primary as RRGGBBAA.
    @Test func aTranslucentTagKeepsItsAlphaOnThePrimary() {
        let translucent = ToolheadTagData(vendor: "Snapmaker", material: "PETG", subtype: nil, colorHexes: ["F45900", "00FF00"], alpha: 179)
        #expect(FilamentCorrection.from(tag: translucent, spool: spool(), spools: [spool()]).colorHexes == ["F45900B3", "00FF00"])
    }

    @Test func countsOtherSpoolsOfTheFilament() {
        let spools = [spool(id: 9), spool(id: 10), spool(id: 11)]
        #expect(FilamentCorrection.from(tag: tag, spool: spool(id: 9), spools: spools).note
            == "Also changes 2 other spools of this filament.")
        #expect(FilamentCorrection.from(tag: tag, spool: spool(id: 9), spools: Array(spools.prefix(2))).note
            == "Also changes 1 other spool of this filament.")
    }
}

@MainActor
struct ToolheadManualEntryTests {
    private let empty = ToolheadState(index: 0, colorHexes: [], alpha: 255, isLoaded: false, isOfficial: false)
    private let tracked = ToolheadState(index: 0, material: "PLA", colorHexes: ["FFFFFF"], alpha: 255, isLoaded: true, isOfficial: false, spoolID: 4)

    private func entry(material: String = "PLA", colors: [String] = ["FF0000"], opacity: Double = 100, on head: ToolheadState) -> ToolheadAssignment? {
        ToolheadAssignment.byHand(material: material, vendor: "", subtype: "", colorHexes: colors, opacityPercent: opacity, replacing: head)
    }

    @Test func aMaterialAndAColorAreRequired() {
        #expect(entry(material: "  ", on: empty) == nil)
        #expect(entry(colors: ["nope"], on: empty) == nil)
    }

    @Test func aBlankVendorIsGeneric() {
        #expect(entry(on: empty)?.vendor == "Generic")
    }

    @Test func colorsAreCappedAtFive() {
        #expect(entry(colors: ["111111", "222222", "333333", "444444", "555555", "666666"], on: empty)?.colorHexes.count == 5)
    }

    @Test func noSpoolIDIsSentToAToolheadWithoutOne() {
        let assignment = entry(on: empty)
        #expect(assignment?.spoolID == nil)
    }

    @Test func aHandEntryDropsTheSpoolID() throws {
        let assignment = try #require(entry(on: tracked))
        #expect(PrinterCommands.assign(assignment, toolhead: 0, force: true).contains("FILAMENT_SPOOL_ID=0 FORCE=1"))
    }

    @Test func aDroppedSpoolIDConfirmsOnlyOnceGone() throws {
        let assignment = try #require(entry(on: tracked))
        var state = ToolheadState(index: 0, material: "PLA", vendor: "Generic", colorHexes: ["FF0000"], alpha: 255, isLoaded: true, isOfficial: false, spoolID: 4)
        #expect(!PrinterCommands.confirms(assignment, state: state))
        state.spoolID = nil
        #expect(PrinterCommands.confirms(assignment, state: state))
    }

    @Test(arguments: [(100.0, 255), (55.0, 140), (1.0, 3), (0.0, 3), (500.0, 255)])
    func opacityBecomesAlpha(percent: Double, alpha: Int) {
        #expect(ToolheadAssignment.alpha(opacityPercent: percent) == alpha)
    }

    @Test func aSpoolIDOrOfficialToolheadNeedsForce() {
        #expect(PrinterCommands.needsForce(tracked))
        #expect(!PrinterCommands.needsForce(empty))
    }

    @Test func useTagDataKeepsTheSpoolID() {
        let tag = ToolheadTagData(vendor: nil, material: "PLA", subtype: "Silk", colorHexes: ["CCBC55"], alpha: 255)
        let assignment = ToolheadAssignment(tag: tag, keepingSpoolID: 1)
        #expect(assignment.vendor == "Generic")
        #expect(assignment.subtype == "Silk")
        #expect(assignment.spoolID == 1)
    }
}

struct ToolheadTagDataTests {
    @Test func aDecodedTagParses() {
        let tag = ToolheadTagData.parse(["MAIN_TYPE": "PLA", "VENDOR": "AzureFilm", "SUB_TYPE": "Silk", "ALPHA": 255, "COLOR_NUMS": 2, "RGB_1": 13417557, "RGB_2": 255])
        #expect(tag == ToolheadTagData(vendor: "AzureFilm", material: "PLA", subtype: "Silk", colorHexes: ["CCBC55", "0000FF"], alpha: 255))
    }

    @Test func anEmptyReadIsNoTag() {
        #expect(ToolheadTagData.parse(["MAIN_TYPE": "NONE", "RGB_1": 16777215]) == nil)
        #expect(ToolheadTagData.parse(nil) == nil)
    }
}

struct ToolheadAssignmentWarningTests {
    private let builtIn = PrinterCapabilities.of(.extendedFirmware, readerMode: .builtIn, hasSpoolman: true)
    private let emptyHead = ToolheadState(index: 0, colorHexes: [], alpha: 255, isLoaded: false, isOfficial: false)
    private let polarHead = ToolheadState(index: 1, material: "PLA", vendor: "Polar", colorHexes: ["FF0000"], alpha: 255, isLoaded: true, isOfficial: false)
    private let spoolLinkHead = ToolheadState(index: 3, material: "PETG", colorHexes: ["E1E1E1"], alpha: 255, isLoaded: true, isOfficial: true, spoolID: 4)

    private func line(_ head: ToolheadState, _ tag: ToolheadAssignmentWarning.SpoolTag, otherSpoolman: Bool = false) -> String {
        ToolheadAssignmentWarning.line(toolhead: head, tag: tag, capabilities: builtIn, otherSpoolman: otherSpoolman).line
    }

    @Test func noTagIsKept() {
        #expect(line(emptyHead, .none) == "Kept when you load this spool.")
    }

    @Test func aTagThisReaderCannotReadIsKept() {
        #expect(line(emptyHead, .scanned(format: .tigerTag, differsAs: nil)) == "Kept when you load this spool.")
    }

    @Test func aReadableMatchingTagSetsIt() {
        #expect(line(emptyHead, .scanned(format: .openSpool, differsAs: nil)) == "Its tag sets this toolhead when you load it.")
    }

    @Test func aReadableDifferingTagReplacesIt() {
        #expect(line(emptyHead, .scanned(format: .openSpool, differsAs: "PLA FF0000"))
            == "Its tag will replace this with PLA FF0000 when loaded. Rewrite the tag first?")
    }

    @Test func anUnknownReaderAssumesTheTagIsRead() {
        let unknown = PrinterCapabilities.of(.extendedFirmware, readerMode: .unknown, hasSpoolman: true)
        let result = ToolheadAssignmentWarning.line(
            toolhead: emptyHead, tag: .scanned(format: .tigerTag, differsAs: nil), capabilities: unknown
        )
        #expect(result.line == "Its tag sets this toolhead when you load it.")
    }

    @Test func aLoadedToolheadSaysSo() {
        #expect(line(polarHead, .none) == "T2 holds Polar PLA. Unloading it will clear this.")
    }

    @Test func anOfficialToolheadNeedsForce() {
        let head = ToolheadState(index: 0, material: "PLA", vendor: "Snapmaker", colorHexes: ["FF0000"], alpha: 255, isLoaded: true, isOfficial: true)
        let result = ToolheadAssignmentWarning.line(toolhead: head, tag: .none, capabilities: builtIn)
        #expect(result.needsForce)
        #expect(result.line == "Replaces the Snapmaker spool's data.")
    }

    @Test func aTagSpoolLinkResolvesUsesSpoolmanData() {
        let readable = ToolheadAssignmentWarning.line(
            toolhead: emptyHead, tag: .scanned(format: .openSpool, differsAs: "PLA FF0000"), capabilities: builtIn, spoolLinkResolves: true
        )
        #expect(readable.line == "When you load it, the printer reads its tag and uses this spool's Spoolman data.")
        let picked = ToolheadAssignmentWarning.line(toolhead: emptyHead, tag: .unknownFormat, capabilities: builtIn, spoolLinkResolves: true)
        #expect(picked.line == "If the printer can read this spool's tag, it uses this spool's Spoolman data when you load it.")
    }

    @Test func aTagTheReaderCannotReadStaysKeptEvenWithSpoolLink() {
        let result = ToolheadAssignmentWarning.line(
            toolhead: emptyHead, tag: .scanned(format: .tigerTag, differsAs: nil), capabilities: builtIn, spoolLinkResolves: true
        )
        #expect(result.line == "Kept when you load this spool.")
    }

    @Test func anOpenSpoolTagIsNotCalledSnapmaker() {
        let head = ToolheadState(index: 0, material: "PLA", vendor: "AzureFilm", colorHexes: ["CCBC55"], alpha: 255, isLoaded: true, isOfficial: true, tagUID: "048D1356C92A81")
        let result = ToolheadAssignmentWarning.line(toolhead: head, tag: .none, capabilities: builtIn)
        #expect(result.needsForce)
        #expect(result.line == "Replaces what this toolhead's tag set.")
    }

    @Test func aSpoolLinkToolheadNamesItsSpool() {
        #expect(line(spoolLinkHead, .none) == "Replaces Spoolman spool #4 on T4.")
    }

    // The popup has room for one line: the most important wins (owner, 2026-12-06).

    @Test func aDifferingTagBeatsWhatItReplaces() {
        #expect(line(polarHead, .scanned(format: .openSpool, differsAs: "PLA FF0000"))
            == "Its tag will replace this with PLA FF0000 when loaded. Rewrite the tag first?")
    }

    @Test func whatItReplacesBeatsAnotherSpoolman() {
        #expect(line(spoolLinkHead, .none, otherSpoolman: true) == "Replaces Spoolman spool #4 on T4.")
    }

    @Test func anotherSpoolmanBeatsTheLoadLine() {
        #expect(line(emptyHead, .none, otherSpoolman: true)
            == "The printer uses a different Spoolman, so it gets the color and material but won't track this spool.")
    }

    @Test func unloadingIsNeverTheLine() {
        #expect(line(emptyHead, .none) != "Unloading clears the toolhead.")
    }
}

@MainActor
struct PrinterServiceTests {
    private func service(
        _ fake: FakeTransport, address: String = "http://10.0.0.5",
        sleep: @escaping (Duration) async -> Void = { _ in try? await Task.sleep(for: .seconds(3600)) }
    ) -> PrinterService {
        let defaults = UserDefaults(suiteName: UUID().uuidString)!
        fake.replies["printer.info"] = ["software_version": "2.0.0-paxx12-24"]
        fake.replies["printer.objects.list"] = ["objects": ["print_task_config"]]
        fake.replies["server.config"] = ["config": ["spoolman": ["server": "http://192.168.20.33:7912"]]]
        fake.replies["printer.objects.subscribe"] = ["status": ["print_task_config": config()]]
        fake.replies["printer.objects.query"] = ["status": ["print_task_config": config()]]
        return PrinterService(
            printer: .fixture(address: address), defaults: defaults, makeTransport: { _ in fake },
            fetchText: { _, _ in "[components]\nrfid: snapmaker" }, readCredentials: { nil }, writeCredentials: { _ in true }, pause: {}, sleep: sleep
        )
    }

    @Test func connectingReadsTheStackAndToolheads() async {
        let fake = FakeTransport()
        let printer = service(fake)
        await printer.connect()
        #expect(printer.connection == .online)
        #expect(printer.capabilities?.stack == .extendedFirmware)
        #expect(printer.capabilities?.tagFormatsRead == [.openSpool])
        #expect(printer.spoolmanServer == "http://192.168.20.33:7912")
        #expect(printer.spoolLinkTagStore == .cardUIDs)
        #expect(printer.toolheads.count == 4)
    }

    @Test func connectingReadsTheSpoolLinkTagStore() async {
        let fake = FakeTransport()
        let printer = service(fake)
        fake.replies["server.config"] = ["config": [
            "spoolman": ["server": "http://192.168.20.33:7912"],
            "spoollink": ["tag_store": "native"]
        ]]
        await printer.connect()
        #expect(printer.spoolLinkTagStore == .spoolmanTags)
    }

    private func connectedWithLiveObjects(_ fake: FakeTransport) async -> PrinterService {
        let printer = service(fake)
        fake.replies["printer.objects.list"] = ["objects": ["print_task_config", "extruder", "toolhead"]]
        fake.replies["printer.objects.subscribe"] = ["status": ["print_task_config": config(),
            "extruder": ["temperature": 32.0, "target": 0.0, "state": "PARKED"], "toolhead": ["extruder": "extruder"]]]
        await printer.connect()
        return printer
    }

    @Test func connectingSubscribesToTheLiveObjectsThePrinterHas() async {
        let fake = FakeTransport()
        let printer = await connectedWithLiveObjects(fake)
        #expect(fake.subscribedObjects?["extruder"] as? [String] == ["temperature", "target", "state", "nozzle_diameter"])
        #expect(fake.subscribedObjects?["extruder1"] == nil)
        #expect(fake.subscribedObjects?["print_task_config"] is NSNull)
        #expect(printer.live.extruders[0]?.temperature == 32)
        #expect(printer.live.activeToolhead == 0)
    }

    private static let aceObjects = ["print_task_config", "ace2k_units", "ace2k a", "ace2k_u1", "filament_feed left", "filament_feed right"]

    private static func aceLane(insert: Bool) -> [String: Any] {
        ["insert": insert, "mode": "idle", "tag": ["state": "unknown", "uid": NSNull()], "error": NSNull()]
    }

    private static func aceDryer(_ state: String) -> [String: Any] {
        ["state": state, "target": NSNull(), "remaining": NSNull(), "duration": NSNull(), "fault": NSNull(),
         "mode": "print", "humidity_allowed": false, "profile": ["temp": 45, "minutes": 360]]
    }

    private static func feedChannel(_ action: String) -> [String: Any] {
        ["channel_action_state": action, "channel_error": NSNull(), "filament_detected": true]
    }

    private func connectedToAce(_ fake: FakeTransport) async -> PrinterService {
        let printer = service(fake)
        fake.replies["printer.objects.list"] = ["objects": Self.aceObjects]
        fake.replies["printer.objects.subscribe"] = ["status": [
            "print_task_config": config(),
            "ace2k_units": ["units": ["ace2k a"]],
            "ace2k a": ["chamber": 25.8, "humidity": 16.8, "env_valid": true, "link_proven": true,
                        "dryer": Self.aceDryer("idle"), "lanes": (0..<4).map { Self.aceLane(insert: $0 == 0) }],
            "filament_feed left": ["extruder0": Self.feedChannel("load_finish")],
        ]]
        await printer.connect()
        return printer
    }

    @Test func connectingSubscribesToTheACEAndTheFeeders() async {
        let fake = FakeTransport()
        let printer = await connectedToAce(fake)
        for key in ["print_task_config", "ace2k_units", "ace2k a", "ace2k_u1", "filament_feed left", "filament_feed right"] {
            #expect(fake.subscribedObjects?[key] is NSNull)
        }
        #expect(printer.ace.units.count == 1)
    }

    @Test func aPrinterWithoutAnACEHasNoUnits() async {
        let fake = FakeTransport()
        let printer = service(fake)
        await printer.connect()
        #expect(printer.ace.units.isEmpty)
        #expect(fake.subscribedObjects?["ace2k_units"] == nil)
    }

    @Test func aDryerUpdateReachesAce() async {
        let fake = FakeTransport()
        let printer = await connectedToAce(fake)
        let bays = printer.ace.units[0].bays
        fake.onNotification?("notify_status_update", [["ace2k a": ["dryer": Self.aceDryer("heating")]], 1.0])
        #expect(printer.ace.units[0].dryer.state == .heating)
        #expect(printer.ace.units[0].bays == bays)
    }

    @Test func aFeedUpdateReachesFeed() async {
        let fake = FakeTransport()
        let printer = await connectedToAce(fake)
        fake.onNotification?("notify_status_update", [["filament_feed right": ["extruder3": Self.feedChannel("unload_doing")]], 1.0])
        #expect(printer.feed[3]?.phase == .unloading)
    }

    @Test func consoleLinesAreKept() async {
        let fake = FakeTransport()
        let printer = await connectedToAce(fake)
        fake.onNotification?("notify_gcode_response", ["// ace2k_u1: lane 4: the filament does not move"])
        #expect(printer.console.last?.text == "ace2k_u1: lane 4: the filament does not move")
        fake.onNotification?("notify_gcode_response", ["!! extruder[3]: state: load_feeding, error: distance"])
        #expect(printer.console.last?.text == "extruder[3]: state: load_feeding, error: distance")
        fake.onNotification?("notify_gcode_response", ["B:25.4 /0.0 C:25.7 /0.0 T0:27.1 /0.0"])
        #expect(printer.console.count == 2)
        for index in 0..<60 { fake.onNotification?("notify_gcode_response", ["// line \(index)"]) }
        #expect(printer.console.count == 50)
        #expect(printer.console.last?.text == "line 59")
    }

    @Test func latestConsoleLineTakesTheNewestMatchSinceThen() async {
        let fake = FakeTransport()
        let printer = await connectedToAce(fake)
        fake.onNotification?("notify_gcode_response", ["// lane 1: old"])
        fake.onNotification?("notify_gcode_response", ["// lane 1: new"])
        fake.onNotification?("notify_gcode_response", ["// other"])
        #expect(printer.latestConsoleLine(matching: { $0.hasPrefix("lane") }, since: .distantPast) == "lane 1: new")
        #expect(printer.latestConsoleLine(matching: { $0.hasPrefix("lane") }, since: .distantFuture) == nil)
        #expect(printer.latestConsoleLine(matching: { $0 == "nope" }, since: .distantPast) == nil)
    }

    @Test func consoleLinesDoNotSurviveAReconnect() async {
        let fake = FakeTransport()
        let printer = await connectedToAce(fake)
        fake.onNotification?("notify_gcode_response", ["// lane 1: before"])
        fake.onClosed?()
        #expect(printer.console.isEmpty)
        await printer.connect()
        #expect(printer.latestConsoleLine(matching: { _ in true }, since: .distantPast) == nil)
        fake.onNotification?("notify_gcode_response", ["// lane 1: after"])
        printer.disconnect()
        #expect(printer.console.isEmpty)
    }

    @Test func losingTheConnectionClearsAceAndFeed() async {
        let fake = FakeTransport()
        let printer = await connectedToAce(fake)
        #expect(!printer.ace.units.isEmpty)
        fake.onClosed?()
        #expect(printer.ace.units.isEmpty)
        #expect(printer.feed.isEmpty)
    }

    @Test func aTemperatureUpdateReachesLive() async {
        let fake = FakeTransport()
        let printer = await connectedWithLiveObjects(fake)
        fake.onNotification?("notify_status_update", [["extruder": ["temperature": 180.4]], 1.0])
        #expect(printer.live.extruders[0]?.temperature == 180)
        #expect(printer.live.extruders[0]?.target == 0)
    }

    /// A print pushes its progress four times a second. Every screen that uses the
    /// printer observes the service, and a redraw makes an open menu fade out and in.
    @Test func printProgressReachesLiveWithoutRepublishingTheService() async {
        let fake = FakeTransport()
        let printer = await connectedWithLiveObjects(fake)
        fake.onNotification?("notify_status_update", [["print_stats": ["state": "printing", "print_duration": 10.0]], 1.0])
        var serviceSends = 0
        let service = printer.objectWillChange.sink { serviceSends += 1 }
        let liveRedraws = OSAllocatedUnfairLock(initialState: 0)
        withObservationTracking { _ = printer.live } onChange: { liveRedraws.withLock { $0 += 1 } }
        fake.onNotification?("notify_status_update", [["print_stats": ["print_duration": 11.0], "virtual_sdcard": ["file_position": 900]], 2.0])
        service.cancel()
        #expect(printer.live.job?.printSeconds == 11)
        #expect(printer.live.job?.filePosition == 900)
        #expect(liveRedraws.withLock { $0 } == 1)
        #expect(serviceSends == 0)
    }

    /// A drying ACE reports a new temperature or humidity every few seconds.
    @Test func aceReadingsReachAceWithoutRepublishingTheService() async throws {
        let fake = FakeTransport()
        let printer = await connectedToAce(fake)
        let before = printer.ace
        var serviceSends = 0
        let service = printer.objectWillChange.sink { serviceSends += 1 }
        let aceRedraws = OSAllocatedUnfairLock(initialState: 0)
        withObservationTracking { _ = printer.ace } onChange: { aceRedraws.withLock { $0 += 1 } }
        fake.onNotification?("notify_status_update", [["ace2k a": ["chamber": 26.1]], 2.0])
        service.cancel()
        #expect(printer.ace != before)
        #expect(aceRedraws.withLock { $0 } == 1)
        #expect(serviceSends == 0)
    }

    @Test func losingTheConnectionClearsLiveData() async {
        let fake = FakeTransport()
        let printer = await connectedWithLiveObjects(fake)
        fake.onClosed?()
        #expect(printer.live == PrinterLiveStatus())
    }

    @Test func aPartialUpdateKeepsTheOtherFields() async {
        let fake = FakeTransport()
        let printer = service(fake)
        await printer.connect()
        fake.onNotification?("notify_status_update", [["print_task_config": ["filament_exist": [true, false, false, true]]], 1.0])
        #expect(printer.toolheads[0].isLoaded)
        #expect(printer.toolheads[3].material == "PETG")
    }

    @Test func pluginStateFollowsThePrintersObjectStatus() async {
        let fake = FakeTransport()
        let printer = service(fake)
        fake.replies["printer.objects.list"] = ["objects": ["print_task_config", "spoolkid_rfid"]]
        await printer.connect()
        #expect(printer.tagPlugin == .waiting)
        fake.onNotification?("notify_status_update", [[
            "spoolkid_rfid": ["api_version": 1, "plugin_version": "0.1.0", "ready": true, "not_ready_reason": "", "busy": false]
        ], 1.0])
        #expect(printer.tagPlugin == .ready(version: "0.1.0"))
    }

    @Test func noPluginObjectMeansNotInstalled() async {
        let fake = FakeTransport()
        let printer = service(fake)
        await printer.connect()
        #expect(printer.tagPlugin == .notInstalled)
    }

    @Test func aNoAnswerGoesOfflineAndKeepsLastState() async {
        let fake = FakeTransport()
        let printer = service(fake)
        await printer.connect()
        fake.onClosed?()
        #expect(printer.connection == .offline("Lost the connection to the printer."))
        #expect(printer.toolheads.count == 4)
    }

    @Test func anUnreachablePrinterIsOffline() async {
        let fake = FakeTransport()
        fake.failures["server.connection.identify"] = MoonrakerError.timedOut
        let printer = service(fake)
        await printer.connect()
        #expect(printer.connection == .offline("Can't reach the printer at http://10.0.0.5."))
    }

    @Test func aWriteThePrinterDoesNotShowIsNotSuccess() async {
        let fake = FakeTransport()
        let printer = service(fake)
        await printer.connect()
        let outcome = await printer.assign(ToolheadAssignment(spool: spool(vendor: "Polar"), sendsSpoolID: false), toolhead: 0, force: false)
        #expect(outcome == .notConfirmed)
        #expect(fake.scripts.count == 1)
    }

    @Test func aClearThatLandsLateIsStillConfirmed() async {
        let fake = FakeTransport()
        let printer = service(fake)
        await printer.connect()
        fake.queryReplies = [
            ["status": ["print_task_config": config()]],
            ["status": ["print_task_config": config(types: ["NONE", "NONE", "NONE", "NONE"])]]
        ]
        let outcome = await printer.clear(toolhead: 3)
        #expect(outcome == .confirmed)
    }

    @Test func aClearThatNeverLandsIsNotConfirmed() async {
        let fake = FakeTransport()
        let printer = service(fake)
        await printer.connect()
        let outcome = await printer.clear(toolhead: 3)
        #expect(outcome == .notConfirmed)
    }

    @Test func aRejectedCommandReportsWhy() async {
        let fake = FakeTransport()
        let printer = service(fake)
        await printer.connect()
        fake.failures["printer.gcode.script"] = MoonrakerError.rejected("Official filament")
        let outcome = await printer.assign(ToolheadAssignment(spool: spool(), sendsSpoolID: false), toolhead: 0, force: false)
        #expect(outcome == .failed("Official filament"))
    }

    @Test func nothingIsSentDuringAPrint() async {
        let fake = FakeTransport()
        let printer = service(fake)
        await printer.connect()
        fake.onNotification?("notify_status_update", [["print_stats": ["state": "printing"]], 1.0])
        let outcome = await printer.clear(toolhead: 0)
        #expect(outcome == .failed("The printer is busy with a print."))
        #expect(fake.scripts.isEmpty)
    }

    private func tagged() -> [String: Any] {
        ["info": [["CARD_UID": [4, 141]], ["CARD_UID": 0], ["CARD_UID": [4, 142]], ["CARD_UID": 0]]]
    }

    @Test func refreshReReadsOnlyToolheadsWithATag() async {
        let fake = FakeTransport()
        let printer = service(fake)
        await printer.connect()
        fake.onNotification?("notify_status_update", [["filament_detect": tagged()], 1.0])
        #expect(await printer.refresh() == nil)
        #expect(fake.scripts == ["FILAMENT_DT_UPDATE CHANNEL=0", "FILAMENT_DT_UPDATE CHANNEL=2"])
    }

    @Test func refreshNeverClears() async {
        let fake = FakeTransport()
        let printer = service(fake)
        await printer.connect()
        fake.onNotification?("notify_status_update", [["filament_detect": tagged()], 1.0])
        _ = await printer.refresh()
        #expect(!fake.scripts.contains { $0.contains("CLEAR") })
    }

    @Test func refreshSendsNothingDuringAPrint() async {
        let fake = FakeTransport()
        let printer = service(fake)
        await printer.connect()
        fake.onNotification?("notify_status_update", [["filament_detect": tagged(), "print_stats": ["state": "printing"]], 1.0])
        #expect(await printer.refresh() == nil)
        #expect(fake.scripts.isEmpty)
    }

    @Test func aRefusedReadIsReported() async {
        let fake = FakeTransport()
        let printer = service(fake)
        await printer.connect()
        fake.onNotification?("notify_status_update", [["filament_detect": tagged()], 1.0])
        fake.failures["printer.gcode.script"] = MoonrakerError.rejected("Busy")
        #expect(await printer.refresh() == "Busy")
    }

    @Test func refreshWhileOfflineReconnects() async {
        let fake = FakeTransport()
        let printer = service(fake)
        await printer.connect()
        fake.onClosed?()
        _ = await printer.refresh()
        #expect(printer.connection == .online)
    }

    @Test func bothPortsAreTriedOnlyWithoutOne() {
        #expect(PrinterService.candidateBases(for: "192.168.20.70") == ["http://192.168.20.70", "http://192.168.20.70:7125"])
        #expect(PrinterService.candidateBases(for: "http://192.168.20.70:8080") == ["http://192.168.20.70:8080"])
        #expect(PrinterService.candidateBases(for: "").isEmpty)
    }

    @Test func theSocketLivesAtWebsocket() {
        #expect(PrinterService.socketURL(base: "http://192.168.20.70:7125")?.absoluteString == "ws://192.168.20.70:7125/websocket")
    }

    @Test func spoolIDsNeedTheSameServer() {
        let target = "spoolman|\(ServerAddress.identity(of: "http://192.168.20.33:7912"))"
        #expect(PrinterService.sharesSpoolman(printerServer: "http://192.168.20.33:7912/", connectionTarget: target))
        #expect(!PrinterService.sharesSpoolman(printerServer: "http://192.168.20.31:7912", connectionTarget: target))
        #expect(!PrinterService.sharesSpoolman(printerServer: nil, connectionTarget: target))
        #expect(!PrinterService.sharesSpoolman(printerServer: "http://192.168.20.33:7912", connectionTarget: "local"))
    }

    // MARK: - ACE and feed actions

    private func connectedToU1(
        _ fake: FakeTransport, sleep: @escaping (Duration) async -> Void = { _ in try? await Task.sleep(for: .seconds(3600)) }
    ) async -> PrinterService {
        let printer = service(fake, sleep: sleep)
        fake.replies["printer.objects.list"] = ["objects": Self.aceObjects + ["print_stats"]]
        fake.replies["printer.objects.subscribe"] = ["status": [
            "print_task_config": config(),
            "ace2k_units": ["units": ["ace2k a"]],
            "ace2k a": ["chamber": 25.8, "humidity": 16.8, "env_valid": true, "link_proven": true,
                        "dryer": Self.aceDryer("idle"), "lanes": (0..<4).map { Self.aceLane(insert: $0 == 3) }],
            "filament_feed right": ["extruder3": Self.feedChannel("load_finish")],
        ]]
        await printer.connect()
        return printer
    }

    private func push(_ fake: FakeTransport, _ update: [String: Any]) {
        fake.onNotification?("notify_status_update", [update])
    }

    private func pushFeed(_ fake: FakeTransport, _ action: String, error: Any = NSNull()) {
        push(fake, ["filament_feed right": ["extruder3": [
            "channel_action_state": action, "channel_error": error, "filament_detected": true]]])
    }

    /// Lets a started action reach its send.
    private func waitForScripts(_ fake: FakeTransport, _ count: Int) async {
        for _ in 0..<200 where fake.scripts.count < count { await Task.yield() }
    }

    @Test func aLoadIsDoneOnlyAfterItFinishes() async {
        let fake = FakeTransport()
        let printer = await connectedToU1(fake)
        let load = Task { await printer.load(toolhead: 3) }
        await waitForScripts(fake, 1)
        #expect(fake.scripts.last == "AUTO_FEEDING EXTRUDER=3 LOAD=1")
        #expect(printer.runningFeed == [3])
        pushFeed(fake, "load_finish")
        await Task.yield()
        #expect(printer.runningFeed == [3])
        pushFeed(fake, "load_feeding")
        pushFeed(fake, "load_finish")
        #expect(await load.value == .done)
        #expect(printer.runningFeed.isEmpty)
    }

    /// Waits out a long sleep (the action timeout) but returns at once from a short one (a grace).
    private static let graceSleep: (Duration) async -> Void = { duration in
        if duration < .seconds(1) { await Task.yield() } else { try? await Task.sleep(for: .seconds(3600)) }
    }

    @Test func aFailedLoadCarriesTheConsoleReason() async {
        let fake = FakeTransport()
        let printer = await connectedToU1(fake, sleep: Self.graceSleep)
        let load = Task { await printer.load(toolhead: 3) }
        await waitForScripts(fake, 1)
        fake.onNotification?("notify_gcode_response", ["!! extruder[3]: state: load_feeding, error: general!raw msg:ace2k_u1: lane 4: no material set — set it with Edit spool: its load refused"])
        pushFeed(fake, "load_fail", error: "general")
        let outcome = await load.value
        guard case .failed(let reason) = outcome else { Issue.record("expected failed, got \(outcome)"); return }
        #expect(reason.contains("no material set"))
        #expect(printer.runningFeed.isEmpty)
    }

    @Test func aFailedLoadWithoutAConsoleLineCarriesTheCode() async {
        let fake = FakeTransport()
        let printer = await connectedToU1(fake, sleep: Self.graceSleep)
        let load = Task { await printer.load(toolhead: 3) }
        await waitForScripts(fake, 1)
        pushFeed(fake, "load_fail", error: "general")
        #expect(await load.value == .failed("general"))
    }

    @Test func aFailedLoadReportsTheNewestLineForItsOwnToolhead() async {
        let fake = FakeTransport()
        let printer = await connectedToU1(fake, sleep: Self.graceSleep)
        let load = Task { await printer.load(toolhead: 3) }
        await waitForScripts(fake, 1)
        fake.onNotification?("notify_gcode_response", ["!! extruder[3]: state: load_feeding, error: general!raw msg:ace2k_u1: lane 4: no material set"])
        fake.onNotification?("notify_gcode_response", ["// ace2k_u1: head 1: the push of 1 stopped blocked after 1 mm"])
        fake.onNotification?("notify_gcode_response", ["!! extruder[0]: state: load_feeding, error: distance"])
        pushFeed(fake, "load_fail", error: "general")
        guard case .failed(let reason) = await load.value else { Issue.record("expected failed"); return }
        #expect(reason.contains("no material set"))
    }

    @Test func aFailedLoadWaitsForTheConsoleLineThatArrivesJustAfter() async {
        let fake = FakeTransport()
        let printer = await connectedToU1(fake, sleep: { duration in
            if duration < .seconds(1) {
                fake.onNotification?("notify_gcode_response", ["// ace2k_u1: head 4: the push of 4 stopped blocked after 1 mm"])
            } else {
                try? await Task.sleep(for: .seconds(3600))
            }
        })
        let load = Task { await printer.load(toolhead: 3) }
        await waitForScripts(fake, 1)
        pushFeed(fake, "load_fail", error: "distance")
        guard case .failed(let reason) = await load.value else { Issue.record("expected failed"); return }
        #expect(reason.contains("stopped blocked after 1 mm"))
    }

    @Test func consoleLinesAreMatchedToTheirToolheadAndLanes() {
        func matches(_ text: String, toolhead: Int = 3, lanes: [Int] = [4]) -> Bool {
            PrinterService.consoleLine(text, concerns: toolhead, lanes: lanes)
        }
        #expect(matches("extruder[3]: state: load_feeding, error: distance!raw msg:ace2k_u1: lane 4 push to e3: distance"))
        #expect(matches("ace2k_u1: head 4: the push of 4 stopped blocked after 1 mm"))
        #expect(matches("ace2k_u1: lane 4: no material set"))
        #expect(matches("ace2k: lane 4 snag (feeding) — the tip caught"))
        #expect(!matches("extruder[0]: state: load_feeding, error: distance"))
        #expect(!matches("ace2k_u1: head 1: the push of 1 stopped blocked"))
        #expect(!matches("ace2k_u1: lane 1: no material set"))
        #expect(!matches("ace2k_u1: lane 14: no material set"))
        #expect(!matches("ace2k_u1: head 41: x"))
        #expect(!matches("lane 4: not from ace2k"))
        #expect(!matches("ace2k_u1: lane 4: no material set", lanes: []))
    }

    @Test func aRefusedCommandFails() async {
        let fake = FakeTransport()
        let printer = await connectedToU1(fake)
        fake.failures["printer.gcode.script"] = MoonrakerError.rejected("ace2k: dryer start refused: busy")
        let unit = printer.ace.units[0]
        #expect(await printer.startDrying(unit, tempC: 45, minutes: 360) == .failed("ace2k: dryer start refused: busy"))
        #expect(printer.dryerBusy.isEmpty)
    }

    @Test func aSecondFeedOnTheSameToolheadIsRefused() async {
        let fake = FakeTransport()
        let printer = await connectedToU1(fake)
        let load = Task { await printer.load(toolhead: 3) }
        await waitForScripts(fake, 1)
        let sent = fake.scripts.count
        guard case .failed = await printer.unload(toolhead: 3) else { Issue.record("expected failed"); return }
        #expect(fake.scripts.count == sent)
        #expect(printer.runningFeed == [3])
        load.cancel()
        pushFeed(fake, "load_feeding")
        pushFeed(fake, "load_finish")
        _ = await load.value
    }

    @Test func feedActionsAreRefusedWhilePrinting() async {
        let fake = FakeTransport()
        let printer = await connectedToU1(fake)
        push(fake, ["print_stats": ["state": "printing"]])
        #expect(await printer.load(toolhead: 3) == .failed(String(localized: "The printer is busy with a print.", comment: "Printer error: a toolhead can't be changed while a print runs.")))
        #expect(fake.scripts.isEmpty)
        let bay = printer.ace.units[0].bays[3]
        guard case .failed = await printer.eject(bay, of: printer.ace.units[0]) else { Issue.record("expected failed"); return }
        #expect(fake.scripts.isEmpty)

        let drying = Task { await printer.startDrying(printer.ace.units[0], tempC: 45, minutes: 360) }
        await waitForScripts(fake, 1)
        #expect(fake.scripts.count == 1)
        push(fake, ["ace2k a": ["dryer": Self.aceDryer("starting")]])
        #expect(await drying.value == .done)
    }

    @Test func aDroppedConnectionLeavesTheFeedNotConfirmed() async {
        let fake = FakeTransport()
        let printer = await connectedToU1(fake)
        let unload = Task { await printer.unload(toolhead: 3) }
        await waitForScripts(fake, 1)
        fake.onClosed?()
        let outcome = await unload.value
        #expect(outcome == .notConfirmed(String(localized: "Lost the connection to the printer.", comment: "Printer tab error: the connection to the printer dropped.")))
        #expect(printer.runningFeed.isEmpty)
    }

    @Test func ejectIsDoneWhenTheBayEmpties() async {
        let fake = FakeTransport()
        let printer = await connectedToU1(fake)
        let unit = printer.ace.units[0]
        let eject = Task { await printer.eject(unit.bays[3], of: unit) }
        await waitForScripts(fake, 1)
        #expect(fake.scripts.last == "ACEK_EJECT UNIT=a LANE=4 WAIT=0")
        var lanes = (0..<4).map { Self.aceLane(insert: $0 == 3) }
        lanes[3] = Self.aceLane(insert: false)
        push(fake, ["ace2k a": ["lanes": lanes]])
        #expect(await eject.value == .done)
    }

    @Test func aDroppedLinkIsNotAnEject() async {
        let fake = FakeTransport()
        let printer = await connectedToU1(fake)
        let unit = printer.ace.units[0]
        var settled = false
        let eject = Task {
            let outcome = await printer.eject(unit.bays[3], of: unit)
            settled = true
            return outcome
        }
        await waitForScripts(fake, 1)
        push(fake, ["ace2k a": ["link_proven": false, "lanes": (0..<4).map { _ in Self.aceLane(insert: false) }]])
        for _ in 0..<20 { await Task.yield() }
        #expect(!settled)
        push(fake, ["ace2k a": ["link_proven": true]])
        #expect(await eject.value == .done)
    }

    @Test func aDroppedLinkIsNotADryerChange() async {
        let fake = FakeTransport()
        let printer = await connectedToU1(fake)
        let unit = printer.ace.units[0]
        let start = Task { await printer.startDrying(unit, tempC: 45, minutes: 360) }
        await waitForScripts(fake, 1)
        push(fake, ["ace2k a": ["link_proven": false, "dryer": Self.aceDryer("starting")]])
        await Task.yield()
        #expect(printer.dryerBusy == ["ace2k a"])
        push(fake, ["ace2k a": ["link_proven": true]])
        #expect(await start.value == .done)
    }

    @Test func anEjectInFlightIsNotAFeedAndASecondTapIsRefused() async {
        let fake = FakeTransport()
        let printer = await connectedToU1(fake)
        let unit = printer.ace.units[0]
        let eject = Task { await printer.eject(unit.bays[3], of: unit) }
        await waitForScripts(fake, 1)
        #expect(printer.runningFeed.isEmpty)
        #expect(printer.ejecting.count == 1)
        guard case .failed = await printer.eject(unit.bays[3], of: unit) else { Issue.record("expected failed"); return }
        #expect(fake.scripts.count == 1)
        push(fake, ["ace2k a": ["lanes": (0..<4).map { _ in Self.aceLane(insert: false) }]])
        #expect(await eject.value == .done)
        #expect(printer.ejecting.isEmpty)
    }

    @Test func ejectNotSeenEmptyIsNotConfirmed() async {
        let fake = FakeTransport()
        let printer = await connectedToU1(fake, sleep: { _ in })
        let unit = printer.ace.units[0]
        guard case .notConfirmed = await printer.eject(unit.bays[3], of: unit) else { Issue.record("expected notConfirmed"); return }
    }

    @Test func stoppingALaneIsDoneOnceAccepted() async {
        let fake = FakeTransport()
        let printer = await connectedToU1(fake)
        let unit = printer.ace.units[0]
        #expect(await printer.stopLane(unit.bays[3], of: unit) == .done)
        #expect(fake.scripts.last == "ACEK_STOP UNIT=a LANE=4")
        fake.failures["printer.gcode.script"] = MoonrakerError.rejected("no")
        #expect(await printer.stopLane(unit.bays[3], of: unit) == .failed("no"))
    }

    @Test func aStopEndsAnEjectInFlightAsStopped() async {
        let fake = FakeTransport()
        let printer = await connectedToU1(fake)
        let unit = printer.ace.units[0]
        let eject = Task { await printer.eject(unit.bays[3], of: unit) }
        await waitForScripts(fake, 1)
        #expect(await printer.stopLane(unit.bays[3], of: unit) == .done)
        #expect(await eject.value == .stopped)
        #expect(printer.ejecting.isEmpty)
    }

    @Test func aStopOnAnotherBayLeavesTheEjectRunning() async {
        let fake = FakeTransport()
        let printer = await connectedToU1(fake)
        let unit = printer.ace.units[0]
        let eject = Task { await printer.eject(unit.bays[3], of: unit) }
        await waitForScripts(fake, 1)
        #expect(await printer.stopLane(unit.bays[0], of: unit) == .done)
        #expect(printer.ejecting.count == 1)
        push(fake, ["ace2k a": ["lanes": (0..<4).map { _ in Self.aceLane(insert: false) }]])
        #expect(await eject.value == .done)
    }

    @Test func ejectFromTheBayInALoadedToolheadIsRefusedWithNothingSent() async {
        let fake = FakeTransport()
        let printer = await connectedToU1(fake)
        let heads: [[[String: Any]]] = [[], [], [], [["unit": "a", "lane": 4]]]
        push(fake, [
            "ace2k_u1": ["heads": heads],
            "filament_feed right": ["extruder3": ["channel_state": "load_finish", "channel_action_state": "load_finish"]],
        ])
        let unit = printer.ace.units[0]
        #expect(unit.bays[3].toolhead == 3)
        guard case .failed = await printer.eject(unit.bays[3], of: unit) else { Issue.record("expected failed"); return }
        #expect(fake.scripts.isEmpty)
        #expect(printer.ejecting.isEmpty)
    }

    @Test func dryingIsDoneWhenTheStateChanges() async {
        let fake = FakeTransport()
        let printer = await connectedToU1(fake)
        let unit = printer.ace.units[0]
        let start = Task { await printer.startDrying(unit, tempC: 45, minutes: 360) }
        await waitForScripts(fake, 1)
        #expect(printer.dryerBusy == ["ace2k a"])
        push(fake, ["ace2k a": ["dryer": Self.aceDryer("starting")]])
        #expect(await start.value == .done)
        #expect(printer.dryerBusy.isEmpty)
    }

    @Test func dryingWithoutAChangeIsNotConfirmed() async {
        let fake = FakeTransport()
        let printer = await connectedToU1(fake, sleep: { _ in })
        let unit = printer.ace.units[0]
        guard case .notConfirmed = await printer.startDrying(unit, tempC: 45, minutes: 360) else { Issue.record("expected notConfirmed"); return }
        #expect(printer.dryerBusy.isEmpty)
    }

    /// Field case 2026-12-04: bed leveling at a print's start held Klipper's
    /// queue for 3.5 min; the dryer command ran only after it. Until the
    /// printer runs it, the change waits and no second one is sent.
    @Test func aDryerChangeWaitsWhileThePrinterHoldsItsQueue() async {
        let fake = FakeTransport()
        fake.holdsScripts = true
        let printer = await connectedToU1(fake, sleep: { _ in })
        let unit = printer.ace.units[0]
        let start = Task { await printer.startDrying(unit, tempC: 60, minutes: 360) }
        await waitForScripts(fake, 1)
        for _ in 0..<20 { await Task.yield() }
        #expect(printer.dryerBusy == ["ace2k a"])
        #expect(printer.dryerQueued == ["ace2k a"])
        guard case .failed = await printer.startDrying(unit, tempC: 60, minutes: 360) else { Issue.record("expected failed"); return }
        #expect(fake.scripts.count == 1)
        // The printer runs it and the unit reports the change with the reply
        // (the clock here is instant, so the limit would end it right after).
        fake.releaseScripts()
        push(fake, ["ace2k a": ["dryer": Self.aceDryer("starting")]])
        #expect(await start.value == .done)
        #expect(printer.dryerBusy.isEmpty)
        #expect(printer.dryerQueued.isEmpty)
    }

    @Test func aDryerChangeTheQueueRanIsNotConfirmedWithoutAChange() async {
        let fake = FakeTransport()
        fake.holdsScripts = true
        let printer = await connectedToU1(fake, sleep: { _ in })
        let unit = printer.ace.units[0]
        let stop = Task { await printer.stopDrying(unit) }
        await waitForScripts(fake, 1)
        fake.releaseScripts()
        guard case .notConfirmed = await stop.value else { Issue.record("expected notConfirmed"); return }
        #expect(printer.dryerBusy.isEmpty)
        #expect(printer.dryerQueued.isEmpty)
    }

    @Test func aDroppedConnectionEndsAQueuedDryerChange() async {
        let fake = FakeTransport()
        fake.holdsScripts = true
        let printer = await connectedToU1(fake)
        let unit = printer.ace.units[0]
        let start = Task { await printer.startDrying(unit, tempC: 60, minutes: 360) }
        await waitForScripts(fake, 1)
        fake.onClosed?()
        guard case .notConfirmed = await start.value else { Issue.record("expected notConfirmed"); return }
        #expect(printer.dryerBusy.isEmpty)
        #expect(printer.dryerQueued.isEmpty)
        fake.releaseScripts()
    }

    @Test func ejectOfAnEmptyBayFailsWithNothingSent() async {
        let fake = FakeTransport()
        let printer = await connectedToU1(fake)
        let unit = printer.ace.units[0]
        guard case .failed = await printer.eject(unit.bays[0], of: unit) else { Issue.record("expected failed"); return }
        #expect(fake.scripts.isEmpty)
        #expect(printer.runningFeed.isEmpty)
    }

    @Test func aLoadWhileAlreadyLoadingIsRefusedWithNothingSent() async {
        let fake = FakeTransport()
        let printer = await connectedToU1(fake)
        pushFeed(fake, "load_feeding")
        guard case .failed = await printer.load(toolhead: 3) else { Issue.record("expected failed"); return }
        guard case .failed = await printer.unload(toolhead: 3) else { Issue.record("expected failed"); return }
        #expect(fake.scripts.isEmpty)
    }

    @Test func aDryerActionForAMissingUnitFailsWithNothingSent() async {
        let fake = FakeTransport()
        let printer = await connectedToU1(fake)
        let unit = printer.ace.units[0]
        fake.onClosed?()
        guard case .failed = await printer.stopDrying(unit) else { Issue.record("expected failed"); return }
        #expect(fake.scripts.isEmpty)
        #expect(printer.dryerBusy.isEmpty)
    }

    @Test func stoppingStaysPendingThroughStartingAndHeating() async {
        let fake = FakeTransport()
        let printer = await connectedToU1(fake)
        let unit = printer.ace.units[0]
        let stop = Task { await printer.stopDrying(unit) }
        await waitForScripts(fake, 1)
        push(fake, ["ace2k a": ["dryer": Self.aceDryer("starting")]])
        push(fake, ["ace2k a": ["dryer": Self.aceDryer("heating")]])
        await Task.yield()
        #expect(printer.dryerBusy == ["ace2k a"])
        push(fake, ["ace2k a": ["dryer": Self.aceDryer("cooldown")]])
        #expect(await stop.value == .done)
    }

    @Test func aDryerModeIsNotDoneByAnotherMode() async {
        let fake = FakeTransport()
        let printer = await connectedToU1(fake)
        let unit = printer.ace.units[0]
        let change = Task { await printer.setDryerMode(unit, .humidity) }
        await waitForScripts(fake, 1)
        var dryer = Self.aceDryer("idle")
        dryer["mode"] = "manual"
        push(fake, ["ace2k a": ["dryer": dryer]])
        await Task.yield()
        #expect(printer.dryerBusy == ["ace2k a"])
        dryer["mode"] = "humidity"
        push(fake, ["ace2k a": ["dryer": dryer]])
        #expect(await change.value == .done)
    }

    @Test func aDryerModeIsDoneWhenTheModeChanges() async {
        let fake = FakeTransport()
        let printer = await connectedToU1(fake)
        let unit = printer.ace.units[0]
        let change = Task { await printer.setDryerMode(unit, .manual) }
        await waitForScripts(fake, 1)
        #expect(fake.scripts.last == "ACEK_DRY_MODE UNIT=a MODE=manual")
        var dryer = Self.aceDryer("idle")
        dryer["mode"] = "manual"
        push(fake, ["ace2k a": ["dryer": dryer]])
        #expect(await change.value == .done)
    }
}

@MainActor
struct ToolheadAssignmentWatchTests {
    private let sent = ToolheadAssignment(spool: spool(vendor: "Polar"), sendsSpoolID: false)

    private func state(material: String? = "PETG", colors: [String] = ["1A2B3C"], loaded: Bool = true, uid: String? = nil) -> ToolheadState {
        ToolheadState(index: 0, material: material, vendor: material == nil ? nil : "Polar", colorHexes: colors, alpha: 255, isLoaded: loaded, isOfficial: false, tagUID: uid)
    }

    @Test func unchangedHasNoNote() {
        #expect(ToolheadAssignmentWatch.note(for: sent, state: state()) == nil)
    }

    @Test func unloadingClears() {
        #expect(ToolheadAssignmentWatch.note(for: sent, state: state(material: nil, loaded: false)) == .clearedWhenUnloaded)
    }

    @Test func aClearWithFilamentStillThereIsNotAnUnload() {
        #expect(ToolheadAssignmentWatch.note(for: sent, state: state(material: nil, loaded: true)) == .clearedOnPrinter)
    }

    @Test func aTagReadReplaces() {
        #expect(ToolheadAssignmentWatch.note(for: sent, state: state(colors: ["FF0000"], uid: "04AA")) == .replacedByTag)
    }

    @Test func aChangeWithoutATagIsJustAChange() {
        #expect(ToolheadAssignmentWatch.note(for: sent, state: state(colors: ["FF0000"])) == .changedOnPrinter)
    }

    private func connected(_ fake: FakeTransport, defaults: UserDefaults, saved: SavedPrinter = .fixture(address: "http://10.0.0.5")) async -> PrinterService {
        fake.replies["printer.info"] = ["software_version": "2.0.0-paxx12-24"]
        fake.replies["printer.objects.subscribe"] = ["status": ["print_task_config": config()]]
        let printer = PrinterService(printer: saved, defaults: defaults, makeTransport: { _ in fake }, fetchText: { _, _ in nil }, readCredentials: { nil }, writeCredentials: { _ in true }, pause: {})
        await printer.connect()
        return printer
    }

    private func held() -> [String: Any] {
        var held = config(types: ["PETG", "NONE", "NONE", "NONE"], spoolIDs: [0, 0, 0, 0], official: [false, false, false, false])
        held["filament_vendor"] = ["Polar", "NONE", "NONE", "NONE"]
        held["filament_color_multi"] = [["nums": 1, "alpha": 255, "mode": 0, "colors": ["1A2B3C"]]]
            + (1..<4).map { _ in ["nums": 1, "alpha": 255, "mode": 0, "colors": ["FFFFFF"]] as [String: Any] }
        return held
    }

    @Test func anUnloadAfterAConfirmedAssignShowsANote() async {
        let fake = FakeTransport()
        let defaults = UserDefaults(suiteName: UUID().uuidString)!
        let printer = await connected(fake, defaults: defaults)
        fake.replies["printer.objects.query"] = ["status": ["print_task_config": held()]]
        #expect(await printer.assign(sent, toolhead: 0, force: false) == .confirmed)
        #expect(printer.notes.isEmpty)
        fake.onNotification?("notify_status_update", [["print_task_config": config(types: ["NONE", "NONE", "NONE", "NONE"])], 1.0])
        #expect(printer.notes[0] == .clearedWhenUnloaded)
        printer.acknowledgeNote(toolhead: 0)
        #expect(printer.notes.isEmpty)
    }

    @Test func aNoteSurvivesARestart() async {
        let defaults = UserDefaults(suiteName: UUID().uuidString)!
        let saved = SavedPrinter.fixture(address: "http://10.0.0.5")
        ToolheadAssignmentWatch(address: "http://10.0.0.5", assignments: [0: sent]).save(printerID: saved.id, to: defaults)
        let printer = await connected(FakeTransport(), defaults: defaults, saved: saved)
        #expect(printer.notes[0] == .clearedWhenUnloaded)
    }

    @Test func theUsersOwnClearLeavesNoNote() async {
        let fake = FakeTransport()
        let defaults = UserDefaults(suiteName: UUID().uuidString)!
        let saved = SavedPrinter.fixture(address: "http://10.0.0.5")
        ToolheadAssignmentWatch(address: "http://10.0.0.5", assignments: [3: sent]).save(printerID: saved.id, to: defaults)
        let printer = await connected(fake, defaults: defaults, saved: saved)
        fake.replies["printer.objects.query"] = ["status": ["print_task_config": config(types: ["NONE", "NONE", "NONE", "NONE"])]]
        #expect(await printer.clear(toolhead: 3) == .confirmed)
        #expect(printer.notes.isEmpty)
    }
}

/// A printer that wants a sign-in, per Moonraker's source: identify answers 401
/// without a valid token, and login and refresh work on the same socket.
@MainActor
private final class AuthFake: PrinterTransport {
    var onNotification: ((String, [Any]) -> Void)?
    var onClosed: (() -> Void)?
    var validToken = "good"
    var validKey = "key"
    var calls: [(String, [String: Any])] = []

    func call(_ method: String, params: [String: Any]) async throws -> MoonrakerValue {
        calls.append((method, params))
        switch method {
        case "server.connection.identify":
            guard params["access_token"] as? String == validToken || params["api_key"] as? String == validKey else {
                throw MoonrakerError.unauthorized("Unauthorized")
            }
            return MoonrakerValue(value: [String: Any]())
        case "access.login":
            guard params["password"] as? String == "secret" else { throw MoonrakerError.unauthorized("Invalid Password") }
            return MoonrakerValue(value: ["token": validToken, "refresh_token": "refresh"])
        case "access.refresh_jwt":
            guard params["refresh_token"] as? String == "refresh" else { throw MoonrakerError.unauthorized("Invalid Refresh Token") }
            return MoonrakerValue(value: ["token": validToken])
        case "printer.objects.subscribe":
            return MoonrakerValue(value: ["status": ["print_task_config": config()]])
        default:
            return MoonrakerValue(value: [String: Any]())
        }
    }

    func close() {}
}

@MainActor
private final class CredentialBox {
    var json: String?
    init(_ credentials: PrinterCredentials? = nil) { json = credentials?.encoded }
}

@MainActor
struct PrinterSignInTests {
    private let address = "http://10.0.0.5"

    private func service(_ fake: AuthFake, _ box: CredentialBox) -> PrinterService {
        let defaults = UserDefaults(suiteName: UUID().uuidString)!
        return PrinterService(
            printer: .fixture(address: address), defaults: defaults, makeTransport: { _ in fake }, fetchText: { _, _ in nil },
            readCredentials: { box.json }, writeCredentials: { box.json = $0; return true }, pause: {}
        )
    }

    @Test func aPrinterThatRefusesAsksForASignIn() async {
        let printer = service(AuthFake(), CredentialBox())
        await printer.connect()
        #expect(printer.connection == .needsSignIn)
    }

    @Test func signingInStoresTokensAndNeverThePassword() async {
        let box = CredentialBox()
        let printer = service(AuthFake(), box)
        await printer.connect()
        #expect(await printer.signIn(username: "marko", password: "secret") == nil)
        #expect(printer.connection == .online)
        #expect(box.json?.contains("good") == true)
        #expect(box.json?.contains("secret") == false)
    }

    @Test func aWrongPasswordSaysWhyAndStoresNothing() async {
        let box = CredentialBox()
        let printer = service(AuthFake(), box)
        await printer.connect()
        #expect(await printer.signIn(username: "marko", password: "nope") == "Invalid Password")
        #expect(box.json == nil)
    }

    @Test func anExpiredTokenIsRefreshedOnce() async {
        let fake = AuthFake()
        let box = CredentialBox(PrinterCredentials(address: address, token: "expired", refreshToken: "refresh"))
        let printer = service(fake, box)
        await printer.connect()
        #expect(printer.connection == .online)
        #expect(fake.calls.filter { $0.0 == "access.refresh_jwt" }.count == 1)
        #expect(box.json?.contains("good") == true)
    }

    @Test func aRefusedRefreshAsksForASignIn() async {
        let box = CredentialBox(PrinterCredentials(address: address, token: "expired", refreshToken: "stale"))
        let printer = service(AuthFake(), box)
        await printer.connect()
        #expect(printer.connection == .needsSignIn)
    }

    @Test func anAPIKeySignsIn() async {
        let box = CredentialBox()
        let printer = service(AuthFake(), box)
        await printer.connect()
        #expect(await printer.signIn(apiKey: " key ") == nil)
        #expect(printer.connection == .online)
    }

    @Test func aRefusedKeyIsNotKept() async {
        let box = CredentialBox()
        let printer = service(AuthFake(), box)
        await printer.connect()
        #expect(await printer.signIn(apiKey: "wrong") == "The printer refused this key.")
        #expect(box.json == nil)
    }

    @Test func anotherPrintersTokenIsNeverSent() async {
        let fake = AuthFake()
        let box = CredentialBox(PrinterCredentials(address: "http://10.0.0.9", token: "good"))
        let printer = service(fake, box)
        await printer.connect()
        #expect(printer.connection == .needsSignIn)
        #expect(fake.calls.allSatisfy { $0.1["access_token"] == nil })
    }

    @Test func signingOutForgetsTheCredentials() async {
        let box = CredentialBox(PrinterCredentials(address: address, token: "good"))
        let printer = service(AuthFake(), box)
        await printer.connect()
        await printer.signOut()
        #expect(box.json == nil)
        #expect(printer.connection == .needsSignIn)
    }

    @Test func aTokenBeatsAKeyAndHeadersFollow() {
        let both = PrinterCredentials(address: address, token: "t", apiKey: "k")
        #expect(both.identifyFields == ["access_token": "t"])
        #expect(both.httpHeaders == ["Authorization": "Bearer t"])
        #expect(PrinterCredentials(address: address, apiKey: "k").httpHeaders == ["X-Api-Key": "k"])
    }
}

struct AppTabRestoreTests {
    @Test func theLastTabReopens() {
        #expect(ContentView.startTab(uiStartOnSpoolman: false, restored: nil, saved: .printer, printerConfigured: true, tagsVisible: true) == .printer)
    }

    @Test func aRebuildBeatsTheSavedTab() {
        #expect(ContentView.startTab(uiStartOnSpoolman: false, restored: .home, saved: .printer, printerConfigured: true, tagsVisible: true) == .home)
    }

    @Test func theUITestArgumentStillWins() {
        #expect(ContentView.startTab(uiStartOnSpoolman: true, restored: nil, saved: .printer, printerConfigured: true, tagsVisible: true) == .spoolman)
    }

    /// The Printer tab is hidden until a printer is set up, so it can't open on it.
    @Test func aHiddenPrinterTabOpensHome() {
        #expect(ContentView.startTab(uiStartOnSpoolman: false, restored: nil, saved: .printer, printerConfigured: false, tagsVisible: true) == .home)
        #expect(ContentView.startTab(uiStartOnSpoolman: false, restored: .printer, saved: nil, printerConfigured: false, tagsVisible: true) == .home)
        #expect(ContentView.startTab(uiStartOnSpoolman: false, restored: nil, saved: .tags, printerConfigured: false, tagsVisible: true) == .tags)
    }

    @Test func readerAvailabilityNeedsASavedPrinter() {
        let none = ContentView.readerAvailability(
            deviceReadsNFC: false, printers: [], plugin: .ready(version: "1"), isOnline: true)
        #expect(!none.printerReadersConfigured)
        #expect(!none.printerReadersUsable)
        let saved = ContentView.readerAvailability(
            deviceReadsNFC: false, printers: [Self.printer(.snapmakerU1)], plugin: .ready(version: "1"), isOnline: true)
        #expect(saved.printerReadersConfigured)
        #expect(saved.printerReadersUsable)
    }

    @Test func aSavedPrinterIsConfiguredButNotUsableUntilReadyAndOnline() {
        let offline = ContentView.readerAvailability(
            deviceReadsNFC: false, printers: [Self.printer(.snapmakerU1)], plugin: .ready(version: "1"), isOnline: false)
        #expect(offline.printerReadersConfigured && !offline.printerReadersUsable)
        let missing = ContentView.readerAvailability(
            deviceReadsNFC: false, printers: [Self.printer(.snapmakerU1)], plugin: .notInstalled, isOnline: true)
        #expect(missing.printerReadersConfigured && !missing.printerReadersUsable)
        let launch = ContentView.readerAvailability(
            deviceReadsNFC: false, printers: [Self.printer(.snapmakerU1)], plugin: nil, isOnline: false)
        #expect(launch.printerReadersConfigured && !launch.printerReadersUsable)
    }

    /// Bambu and Prusa printers have no reader the app can use, so on a device
    /// without NFC they do not bring the Tags tab back; a U1 beside them does.
    @Test func onlyAPrinterWithTagReadersShowsTheTagsTab() {
        func showsTags(_ printers: [SavedPrinter]) -> Bool {
            ContentView.readerAvailability(
                deviceReadsNFC: false, printers: printers, plugin: nil, isOnline: false).showsTagsTab
        }
        #expect(!showsTags([Self.printer(.bambuLab)]))
        #expect(!showsTags([Self.printer(.prusa)]))
        #expect(!showsTags([Self.printer(.bambuLab), Self.printer(.prusa)]))
        #expect(showsTags([Self.printer(.bambuLab), Self.printer(.snapmakerU1)]))
    }

    private static func printer(_ model: PrinterModel) -> SavedPrinter {
        SavedPrinter(id: UUID(), name: "P", address: "http://p.test", model: model,
                     aceFirstSide: .left, aceFillOrder: .acrossFirst)
    }
}

/// Bespok3D's bridge writes `card_uids` as a JSON array (spec, "Tag links
/// written by Bespok3D").
struct CardUIDsBespok3DTests {
    @Test func theBridgesArrayFormParses() {
        #expect(CardUIDsCodec.parse("\"[\\\"04a1b2c3d4e5f6\\\"]\"") == ["04A1B2C3D4E5F6"])
    }

    @Test func aHexPrefixIsDropped() {
        #expect(CardUIDsCodec.parse("\"0x04a1b2c3d4e5f6\"") == ["04A1B2C3D4E5F6"])
    }
}

/// FilaMan's Moonraker component, from its README only (GPLv3, clean-room).
@MainActor
struct FilaManComponentTests {
    @Test func extruderNames() {
        #expect(PrinterCommands.extruderName(toolhead: 0) == "extruder")
        #expect(PrinterCommands.extruderName(toolhead: 3) == "extruder3")
    }

    @Test func theFilaManPath() {
        #expect(PrinterCommands.filamanSpoolPath(toolhead: 1, spoolID: 42) == "/server/filaman/spool_id?extruder=extruder1&spool_id=42")
    }

    private func service(status: Int?, posted: @escaping (URL) -> Void = { _ in }) -> PrinterService {
        let fake = FakeTransport()
        let defaults = UserDefaults(suiteName: UUID().uuidString)!
        fake.replies["printer.info"] = ["software_version": "2.0.0-paxx12-24"]
        fake.replies["printer.objects.list"] = ["objects": ["print_task_config"]]
        fake.replies["server.config"] = ["config": ["filaman": ["server": "http://192.168.20.40:8000", "api_key": "secret"]]]
        fake.replies["printer.objects.subscribe"] = ["status": ["print_task_config": config()]]
        return PrinterService(
            printer: .fixture(address: "http://10.0.0.5"), defaults: defaults, makeTransport: { _ in fake }, fetchText: { _, _ in nil },
            post: { url, _ in posted(url); return status },
            readCredentials: { nil }, writeCredentials: { _ in true }, pause: {}
        )
    }

    @Test func onlyTheComponentsServerIsRead() async {
        let printer = service(status: 200)
        await printer.connect()
        #expect(printer.filamanServer == "http://192.168.20.40:8000")
        #expect(printer.spoolmanServer == nil)
    }

    @Test func anAcceptedFilaManWriteIsConfirmed() async {
        var sent: URL?
        let printer = service(status: 200) { sent = $0 }
        await printer.connect()
        #expect(await printer.assignFilaManSpool(42, toolhead: 1) == .confirmed)
        #expect(sent?.absoluteString == "http://10.0.0.5/server/filaman/spool_id?extruder=extruder1&spool_id=42")
    }

    @Test func aRefusedFilaManWriteFails() async {
        let printer = service(status: 404)
        await printer.connect()
        guard case .failed = await printer.assignFilaManSpool(42, toolhead: 1) else {
            Issue.record("a 404 must not count as assigned")
            return
        }
    }

    @Test func noAnswerFails() async {
        let printer = service(status: nil)
        await printer.connect()
        guard case .failed = await printer.assignFilaManSpool(42, toolhead: 0) else {
            Issue.record("no reply must not count as assigned")
            return
        }
    }

    @Test func notConnectedFails() async {
        let printer = service(status: 200)
        guard case .failed = await printer.assignFilaManSpool(42, toolhead: 0) else {
            Issue.record("a write before connecting must fail")
            return
        }
    }
}

@Suite struct ToolheadTagActionsTests {
    private func toolhead(uid: String?, official: Bool = false) -> ToolheadState {
        ToolheadState(index: 1, colorHexes: [], alpha: 255, isLoaded: true, isOfficial: official, tagUID: uid)
    }
    private let ntag = "04A1B2C3D4E5F6"
    private let ready = PrinterTagPlugin.ready(version: "0.1.0")

    @Test func nothingWithoutAUsablePlugin() {
        for plugin in [PrinterTagPlugin.notInstalled, .notReady(reason: "x"), .needsAppUpdate(version: "2")] {
            let actions = ToolheadTagActions.available(
                connection: .online, plugin: plugin, toolhead: toolhead(uid: ntag), hasLibrarySpool: true, isPrinterBusy: false)
            #expect(actions.read == false)
            #expect(actions.write == .hidden)
        }
    }

    @Test func nothingUnlessThePrinterIsOnline() {
        for connection in [PrinterConnection.notConfigured, .connecting, .needsSignIn, .offline("x")] {
            let actions = ToolheadTagActions.available(
                connection: connection, plugin: ready, toolhead: toolhead(uid: ntag), hasLibrarySpool: true, isPrinterBusy: false)
            #expect(actions.read == false)
            #expect(actions.write == .hidden)
        }
    }

    @Test func nothingWithoutAReportedTag() {
        for uid in [nil, ""] as [String?] {
            let actions = ToolheadTagActions.available(
                connection: .online, plugin: ready, toolhead: toolhead(uid: uid), hasLibrarySpool: true, isPrinterBusy: false)
            #expect(actions.read == false)
            #expect(actions.write == .hidden)
        }
    }

    @Test func readIsOfferedForAnyReportedTag() {
        for (uid, official) in [(ntag, false), ("0A1B2C3D", true), ("0A1B2C3D", false)] {
            let actions = ToolheadTagActions.available(
                connection: .online, plugin: ready, toolhead: toolhead(uid: uid, official: official), hasLibrarySpool: false, isPrinterBusy: false)
            #expect(actions.read)
        }
    }

    @Test func writeIsHiddenWithoutALibrarySpool() {
        let actions = ToolheadTagActions.available(
            connection: .online, plugin: ready, toolhead: toolhead(uid: ntag), hasLibrarySpool: false, isPrinterBusy: false)
        #expect(actions.write == .hidden)
    }

    @Test func writeIsEnabledForAWritableTagWithASpool() {
        let actions = ToolheadTagActions.available(
            connection: .online, plugin: ready, toolhead: toolhead(uid: ntag), hasLibrarySpool: true, isPrinterBusy: false)
        #expect(actions.write == .enabled)
    }

    @Test func aSevenByteTagFlaggedOfficialIsStillWritable() {
        let actions = ToolheadTagActions.available(
            connection: .online, plugin: ready, toolhead: toolhead(uid: ntag, official: true), hasLibrarySpool: true, isPrinterBusy: false)
        #expect(actions.write == .enabled)
    }

    @Test func aSnapmakerTagIsDisabledWithItsReason() {
        let actions = ToolheadTagActions.available(
            connection: .online, plugin: ready, toolhead: toolhead(uid: "0A1B2C3D", official: true), hasLibrarySpool: true, isPrinterBusy: false)
        #expect(actions.write == .disabled(reason: TagReaderOption.snapmakerReason))
    }

    @Test func anotherFourByteTagIsDisabledWithTheOtherReason() {
        let actions = ToolheadTagActions.available(
            connection: .online, plugin: ready, toolhead: toolhead(uid: "0A1B2C3D"), hasLibrarySpool: true, isPrinterBusy: false)
        #expect(actions.write == .disabled(reason: TagReaderOption.unwritableReason))
    }

    @Test func aBusyPrinterDisablesWriteWithTheBusyNote() {
        let actions = ToolheadTagActions.available(
            connection: .online, plugin: ready, toolhead: toolhead(uid: ntag), hasLibrarySpool: true, isPrinterBusy: true)
        #expect(actions.write == .disabled(reason: TagReaderOption.busyNote))
        #expect(actions.read)
    }
}

@Suite struct PrinterTagPluginSettingsRowTests {
    @Test func showsTheStateOnlyWhileOnline() {
        #expect(PrinterTagPlugin.notInstalled.settingsRow(connection: .online) == "SpoolKid RFID Writer: not installed")
        #expect(PrinterTagPlugin.ready(version: "0.1.0").settingsRow(connection: .online) == "SpoolKid RFID Writer: ready (0.1.0)")
    }

    @Test func saysNothingWhenNotOnline() {
        for connection in [PrinterConnection.notConfigured, .connecting, .needsSignIn, .offline("x")] {
            #expect(PrinterTagPlugin.notInstalled.settingsRow(connection: connection) == nil)
            #expect(PrinterTagPlugin.ready(version: "0.1.0").settingsRow(connection: connection) == nil)
        }
    }
}

@Suite struct ToolheadTagActionsPrecedenceTests {
    private let ready = PrinterTagPlugin.ready(version: "0.1.0")

    @Test func busyWithNoMatchedSpoolStaysHidden() {
        let toolhead = ToolheadState(index: 0, colorHexes: [], alpha: 255, isLoaded: true, isOfficial: false, tagUID: "04A1B2C3D4E5F6")
        let actions = ToolheadTagActions.available(connection: .online, plugin: ready, toolhead: toolhead, hasLibrarySpool: false, isPrinterBusy: true)
        #expect(actions.write == .hidden)
    }

    @Test func busyWithASnapmakerTagReportsTheBusySentence() {
        let toolhead = ToolheadState(index: 0, colorHexes: [], alpha: 255, isLoaded: true, isOfficial: true, tagUID: "0A1B2C3D")
        let actions = ToolheadTagActions.available(connection: .online, plugin: ready, toolhead: toolhead, hasLibrarySpool: true, isPrinterBusy: true)
        #expect(actions.write == .disabled(reason: TagReaderOption.busyNote))
    }
}

// MARK: - Batch Load and Unload

/// The batch runs as the U1 screen ran it on 2026-12-02
/// (.planning/2026-12-02-batch-feed/u1-batch-protocol.md).
extension PrinterServiceTests {
    private static let start = "AUTO_FEEDING_BATCH ACTION=START"
    private static let stop = "AUTO_FEEDING_BATCH ACTION=STOP"

    /// Short waits (the wait to see whether the printer starts a step itself,
    /// the console grace) end at once; timeouts never do.
    private nonisolated static let batchSleep: @Sendable (Duration) async -> Void = { duration in
        if duration <= .seconds(1) { await Task.yield() } else { try? await Task.sleep(for: .seconds(3600)) }
    }

    /// A U1 with all four feed channels: 0 and 2 waiting at the feeder, 1 and 3 loaded.
    private func connectedForBatch(
        _ fake: FakeTransport, sleep: @escaping (Duration) async -> Void = PrinterServiceTests.batchSleep
    ) async -> PrinterService {
        let printer = service(fake, sleep: sleep)
        fake.replies["printer.objects.list"] = ["objects": Self.aceObjects + ["print_stats"]]
        fake.replies["printer.objects.subscribe"] = ["status": [
            "print_task_config": config(),
            "filament_feed left": ["extruder0": Self.feedChannel("unload_finish"), "extruder1": Self.feedChannel("load_finish")],
            "filament_feed right": ["extruder2": Self.feedChannel("unload_finish"), "extruder3": Self.feedChannel("load_finish")],
        ]]
        await printer.connect()
        return printer
    }

    private func pushChannel(_ fake: FakeTransport, _ toolhead: Int, _ action: String, error: Any = NSNull()) {
        let object = toolhead < 2 ? "filament_feed left" : "filament_feed right"
        let channel: [String: Any] = ["channel_action_state": action, "channel_error": error, "filament_detected": true]
        let update: [String: Any] = [object: ["extruder\(toolhead)": channel]]
        fake.onNotification?("notify_status_update", [update])
    }

    /// Lets the batch reach its next send.
    /// Real time, not yields: a later step waits out the printer-starts check
    /// first, which a busy parallel run can delay past any yield count.
    private func waitForBatchScripts(_ fake: FakeTransport, _ count: Int) async {
        for _ in 0..<500 where fake.scripts.count < count { try? await Task.sleep(for: .milliseconds(10)) }
    }

    private func load(_ fake: FakeTransport, _ toolhead: Int) {
        for action in ["load_picking", "load_feeding", "load_heating", "load_extruding", "load_flushing", "load_finish"] {
            pushChannel(fake, toolhead, action)
        }
    }

    @Test func aBatchLoadWalksEveryChosenToolhead() async {
        let fake = FakeTransport()
        let printer = await connectedForBatch(fake)
        let batch = Task { await printer.runBatch(.load, toolheads: [2, 0]) }
        await waitForBatchScripts(fake, 2)
        #expect(fake.scripts == [Self.start, "AUTO_FEEDING_BATCH ACTION=DOING EXTRUDER=0 NEXT_EXTRUDER=2 LOAD=1"])
        #expect(printer.batch?.current == 0)
        #expect(printer.runningFeed == [0, 2])
        load(fake, 0)
        await waitForBatchScripts(fake, 3)
        #expect(fake.scripts.last == "AUTO_FEEDING_BATCH ACTION=DOING EXTRUDER=2 LOAD=1")
        #expect(printer.batch?.finished == [0])
        load(fake, 2)
        #expect(await batch.value == .done)
        #expect(fake.scripts.last == Self.stop)
        #expect(fake.scripts.count == 4)
        #expect(printer.batch?.outcome == .done)
        #expect(printer.runningFeed.isEmpty)
        printer.dismissBatch()
        #expect(printer.batch == nil)
    }

    @Test func isBusyOnlyWhileABatchRuns() async {
        let fake = FakeTransport()
        let printer = await connectedForBatch(fake)
        #expect(!printer.isBusy)
        let batch = Task { await printer.runBatch(.load, toolheads: [0]) }
        await waitForBatchScripts(fake, 2)
        #expect(printer.isBusy)
        load(fake, 0)
        #expect(await batch.value == .done)
        #expect(!printer.isBusy)
    }

    @Test func aBatchUnloadSendsDoingAtHeatFinish() async {
        let fake = FakeTransport()
        let printer = await connectedForBatch(fake)
        let batch = Task { await printer.runBatch(.unload, toolheads: [3, 1]) }
        await waitForBatchScripts(fake, 2)
        #expect(fake.scripts.last == "AUTO_FEEDING_BATCH ACTION=DOING STAGE=prepare EXTRUDER=1 NEXT_EXTRUDER=3 UNLOAD=1")
        pushChannel(fake, 1, "unload_homing")
        pushChannel(fake, 1, "unload_heating")
        #expect(fake.scripts.count == 2)
        pushChannel(fake, 1, "unload_heat_finish")
        await waitForBatchScripts(fake, 3)
        #expect(fake.scripts.last == "AUTO_FEEDING_BATCH ACTION=DOING STAGE=doing EXTRUDER=1 UNLOAD=1")
        #expect(printer.batch?.finished == [])
        pushChannel(fake, 1, "unload_doing")
        pushChannel(fake, 1, "unload_finish")
        await waitForBatchScripts(fake, 4)
        #expect(fake.scripts.last == "AUTO_FEEDING_BATCH ACTION=DOING STAGE=prepare EXTRUDER=3 UNLOAD=1")
        #expect(printer.batch?.finished == [1])
        pushChannel(fake, 3, "unload_picking")
        pushChannel(fake, 3, "unload_heat_finish")
        await waitForBatchScripts(fake, 5)
        pushChannel(fake, 3, "unload_doing")
        pushChannel(fake, 3, "unload_finish")
        #expect(await batch.value == .done)
        #expect(fake.scripts.last == Self.stop)
    }

    /// Live pass 2026-12-03: the U1 screen sent the doing stage itself at
    /// heat_finish, the app sent it again, and the second one failed T1.
    @Test func aStepThePrinterStartsItselfIsNotSentAgain() async {
        let fake = FakeTransport()
        // No wait ever runs out: only the printer can start the doing stage.
        let printer = await connectedForBatch(fake, sleep: { _ in try? await Task.sleep(for: .seconds(3600)) })
        let batch = Task { await printer.runBatch(.unload, toolheads: [1]) }
        await waitForBatchScripts(fake, 2)
        pushChannel(fake, 1, "unload_heating")
        pushChannel(fake, 1, "unload_heat_finish")
        pushChannel(fake, 1, "unload_doing")
        try? await Task.sleep(for: .milliseconds(200))
        pushChannel(fake, 1, "unload_finish")
        #expect(await batch.value == .done)
        #expect(fake.scripts == [Self.start, "AUTO_FEEDING_BATCH ACTION=DOING STAGE=prepare EXTRUDER=1 UNLOAD=1", Self.stop])
    }

    @Test func unloadDoingWaitsForItsOwnFinish() async {
        let fake = FakeTransport()
        let printer = await connectedForBatch(fake)
        let batch = Task { await printer.runBatch(.unload, toolheads: [1]) }
        await waitForBatchScripts(fake, 2)
        pushChannel(fake, 1, "unload_heating")
        pushChannel(fake, 1, "unload_heat_finish")
        await waitForBatchScripts(fake, 3)
        // The same heat_finish again is not the doing step's activity.
        pushChannel(fake, 1, "unload_heat_finish")
        for _ in 0..<50 { await Task.yield() }
        #expect(printer.batch?.outcome == nil)
        pushChannel(fake, 1, "unload_doing")
        pushChannel(fake, 1, "unload_finish")
        #expect(await batch.value == .done)
    }

    @Test func loadStepIgnoresStaleFinish() async {
        let fake = FakeTransport()
        let printer = await connectedForBatch(fake)
        // Toolhead 1 is already load_finish: a re-sent load_finish is not this step's end.
        let batch = Task { await printer.runBatch(.load, toolheads: [1]) }
        await waitForBatchScripts(fake, 2)
        pushChannel(fake, 1, "load_finish")
        for _ in 0..<50 { await Task.yield() }
        #expect(printer.batch?.outcome == nil)
        load(fake, 1)
        #expect(await batch.value == .done)
    }

    @Test func aFailedStepStopsTheBatch() async {
        let fake = FakeTransport()
        let printer = await connectedForBatch(fake, sleep: Self.graceSleep)
        let batch = Task { await printer.runBatch(.load, toolheads: [0, 2]) }
        await waitForBatchScripts(fake, 2)
        pushChannel(fake, 0, "load_feeding")
        fake.onNotification?("notify_gcode_response", ["!! extruder[0]: state: load_feeding, error: general!raw msg:ace2k_u1: lane 1: no material set"])
        pushChannel(fake, 0, "load_fail", error: "general")
        let outcome = await batch.value
        guard case .failed(let toolhead, let reason) = outcome else { Issue.record("expected failed, got \(outcome)"); return }
        #expect(toolhead == 0)
        #expect(reason.contains("no material set"))
        #expect(fake.scripts.last == Self.stop)
        #expect(!fake.scripts.contains { $0.contains("EXTRUDER=2") && !$0.contains("NEXT") })
        #expect(printer.runningFeed.isEmpty)
    }

    @Test func cancelStopsAfterTheRunningStep() async {
        let fake = FakeTransport()
        let printer = await connectedForBatch(fake)
        let batch = Task { await printer.runBatch(.load, toolheads: [0, 2]) }
        await waitForBatchScripts(fake, 2)
        printer.cancelBatch()
        #expect(printer.batch?.stopping == true)
        load(fake, 0)
        #expect(await batch.value == .stopped(after: 0))
        #expect(fake.scripts == [Self.start, "AUTO_FEEDING_BATCH ACTION=DOING EXTRUDER=0 NEXT_EXTRUDER=2 LOAD=1", Self.stop])
    }

    @Test func cancelBetweenUnloadStagesFinishesTheToolhead() async {
        let fake = FakeTransport()
        let printer = await connectedForBatch(fake)
        let batch = Task { await printer.runBatch(.unload, toolheads: [1, 3]) }
        await waitForBatchScripts(fake, 2)
        printer.cancelBatch()
        pushChannel(fake, 1, "unload_heating")
        pushChannel(fake, 1, "unload_heat_finish")
        await waitForBatchScripts(fake, 3)
        #expect(fake.scripts.last == "AUTO_FEEDING_BATCH ACTION=DOING STAGE=doing EXTRUDER=1 UNLOAD=1")
        pushChannel(fake, 1, "unload_doing")
        pushChannel(fake, 1, "unload_finish")
        #expect(await batch.value == .stopped(after: 1))
        #expect(fake.scripts.last == Self.stop)
    }

    @Test func cancelDuringTheLastStepStillFinishes() async {
        let fake = FakeTransport()
        let printer = await connectedForBatch(fake)
        let batch = Task { await printer.runBatch(.load, toolheads: [0]) }
        await waitForBatchScripts(fake, 2)
        printer.cancelBatch()
        load(fake, 0)
        #expect(await batch.value == .done)
    }

    @Test func aBatchLocksEveryChosenToolhead() async {
        let fake = FakeTransport()
        let printer = await connectedForBatch(fake)
        let batch = Task { await printer.runBatch(.load, toolheads: [0, 2]) }
        await waitForBatchScripts(fake, 2)
        let refused = await printer.load(toolhead: 2)
        guard case .failed = refused else { Issue.record("expected a refusal, got \(refused)"); return }
        #expect(fake.scripts.count == 2)
        let second = await printer.runBatch(.unload, toolheads: [3])
        guard case .failed(nil, _) = second else { Issue.record("expected a refusal, got \(second)"); return }
        #expect(fake.scripts.count == 2)
        load(fake, 0)
        await waitForBatchScripts(fake, 3)
        load(fake, 2)
        #expect(await batch.value == .done)
    }

    @Test func aDroppedBatchSendsStopAfterReconnect() async {
        let fake = FakeTransport()
        let printer = await connectedForBatch(fake)
        let batch = Task { await printer.runBatch(.load, toolheads: [0, 2]) }
        await waitForBatchScripts(fake, 2)
        fake.onClosed?()
        #expect(await batch.value == .interrupted)
        #expect(!fake.scripts.contains(Self.stop))
        #expect(printer.runningFeed.isEmpty)
        await printer.connect()
        #expect(fake.scripts.last == Self.stop)
        await printer.connect()
        #expect(fake.scripts.filter { $0 == Self.stop }.count == 1)
    }

    @Test func aRejectedDoingFailsTheBatch() async {
        let fake = FakeTransport()
        fake.rejectScript = { $0.contains("ACTION=DOING") ? MoonrakerError.rejected("Printer busy") : nil }
        let printer = await connectedForBatch(fake)
        let outcome = await printer.runBatch(.load, toolheads: [0, 2])
        guard case .failed(let toolhead, let reason) = outcome else { Issue.record("expected failed, got \(outcome)"); return }
        #expect(toolhead == 0)
        #expect(reason.contains("Printer busy"))
        #expect(fake.scripts.last == Self.stop)
    }

    @Test func aRejectedStartSendsNothingElse() async {
        let fake = FakeTransport()
        fake.rejectScript = { $0 == Self.start ? MoonrakerError.rejected("Unknown command") : nil }
        let printer = await connectedForBatch(fake)
        let outcome = await printer.runBatch(.load, toolheads: [0])
        // Nothing ran on T1, so the failure names no toolhead.
        guard case .failed(nil, _) = outcome else { Issue.record("expected failed with no toolhead, got \(outcome)"); return }
        #expect(fake.scripts == [Self.start])
    }

    @Test func aRefusedToolheadBeforeStartNamesNoToolhead() async {
        let fake = FakeTransport()
        let printer = await connectedForBatch(fake)
        pushChannel(fake, 2, "load_feeding")
        let outcome = await printer.runBatch(.load, toolheads: [0, 2])
        guard case .failed(nil, let reason) = outcome else { Issue.record("expected failed with no toolhead, got \(outcome)"); return }
        #expect(!reason.isEmpty)
        #expect(fake.scripts.isEmpty)
        #expect(printer.batch == nil)
    }

    @Test func refreshSendsNothingDuringABatch() async {
        let fake = FakeTransport()
        let printer = await connectedForBatch(fake)
        fake.onNotification?("notify_status_update", [["filament_detect": tagged()], 1.0])
        let batch = Task { await printer.runBatch(.load, toolheads: [0]) }
        await waitForBatchScripts(fake, 2)
        _ = await printer.refresh()
        #expect(fake.scripts.count == 2)
        load(fake, 0)
        #expect(await batch.value == .done)
    }

    @Test func aPrintStartingMidBatchStopsIt() async {
        let fake = FakeTransport()
        let printer = await connectedForBatch(fake)
        let batch = Task { await printer.runBatch(.load, toolheads: [0, 2]) }
        await waitForBatchScripts(fake, 2)
        fake.onNotification?("notify_status_update", [["print_stats": ["state": "printing"]], 1.0])
        load(fake, 0)
        let outcome = await batch.value
        guard case .failed(nil, _) = outcome else { Issue.record("expected failed with no toolhead, got \(outcome)"); return }
        #expect(!fake.scripts.contains("AUTO_FEEDING_BATCH ACTION=DOING EXTRUDER=2 LOAD=1"))
    }

    @Test func theScreenStaysAwakeOnlyWhileABatchRuns() async {
        let fake = FakeTransport()
        var awake: [Bool] = []
        let printer = await connectedForBatch(fake)
        printer.keepAwake = { awake.append($0) }
        let batch = Task { await printer.runBatch(.load, toolheads: [0]) }
        await waitForBatchScripts(fake, 2)
        #expect(awake == [true])
        load(fake, 0)
        _ = await batch.value
        #expect(awake == [true, false])
    }
}

/// Bespok3d's Spoolman plugin keeps a tool's spool in `gcode_macro Tn` `spool_id`
/// and rewrites the toolhead itself after a change (read from a U1, 2026-12-23).
@MainActor
struct Bespok3dSpoolLinkTests {
    private static let macros = (0..<4).map { "gcode_macro T\($0)" }
    private static let server = "http://192.168.20.33:7912"

    private func head(_ alpha: Int = 255, type: String = "PETG", colors: String = "1A2B3C", vendor: String = "Polar", link: Any = "") -> [String: Any] {
        var task = config(types: [type, "NONE", "NONE", "NONE"], spoolIDs: [0, 0, 0, 0], official: [false, false, false, false])
        task["filament_vendor"] = [type == "NONE" ? "NONE" : vendor, "NONE", "NONE", "NONE"]
        task["filament_color_multi"] = (0..<4).map { _ in ["nums": 1, "alpha": alpha, "mode": 0, "colors": [colors]] as [String: Any] }
        return ["status": ["print_task_config": task, Self.macros[0]: ["spool_id": link]]]
    }

    private func connected(_ fake: FakeTransport, link: Any = "", macros: Bool = true, spoolman: Bool = true) async -> PrinterService {
        fake.replies["printer.info"] = ["software_version": "2.2.0.262_20261207151246"]
        fake.replies["printer.objects.list"] = ["objects": ["print_task_config"] + (macros ? Self.macros : [])]
        var server: [String: Any] = ["files": [["filename": "bespok3d/moonraker/main.cfg"]]]
        if spoolman { server["config"] = ["spoolman": ["server": Self.server]] }
        fake.replies["server.config"] = server
        var status = head(link: link)["status"] as? [String: Any] ?? [:]
        for macro in Self.macros.dropFirst() { status[macro] = ["spool_id": ""] }
        if !macros { Self.macros.forEach { status[$0] = nil } }
        fake.replies["printer.objects.subscribe"] = ["status": status]
        let printer = PrinterService(
            printer: .fixture(address: "http://10.0.0.5"), defaults: UserDefaults(suiteName: UUID().uuidString)!, makeTransport: { _ in fake },
            fetchText: { _, _ in nil }, readCredentials: { nil }, writeCredentials: { _ in true }, pause: {}
        )
        await printer.connect()
        return printer
    }

    /// Alpha 6, as a clear filament has.
    private var assignment: ToolheadAssignment {
        var result = ToolheadAssignment(spool: spool(vendor: "Polar"), sendsSpoolID: true)
        result.alpha = 6
        return result
    }

    private let link = "SET_GCODE_VARIABLE MACRO=T0 VARIABLE=spool_id VALUE=9"
    private let unlink = "SET_GCODE_VARIABLE MACRO=T0 VARIABLE=spool_id VALUE=None"

    @Test func bespok3dWithItsSpoolmanPluginAssignsSpools() async {
        let printer = await connected(FakeTransport(), link: 54)
        #expect(printer.capabilities?.stack == .bespok3d)
        #expect(printer.capabilities?.assignsSpoolID == true)
        #expect(printer.capabilities?.linksSpoolByTool == true)
        #expect(printer.capabilities?.cannotTrackSpools == false)
        #expect(printer.toolheads[0].spoolID == 54)
        #expect(printer.toolheads[0].source == .spoolman)
        #expect(printer.toolheads[1].spoolID == nil)
    }

    @Test(arguments: [(false, true), (true, false)])
    func withoutThePluginNoSpoolIsTracked(macros: Bool, spoolman: Bool) async {
        let printer = await connected(FakeTransport(), macros: macros, spoolman: spoolman)
        #expect(printer.capabilities?.assignsSpoolID == false)
        #expect(printer.capabilities?.cannotTrackSpools == true)
    }

    @Test func theExtendedFirmwareIsUnchanged() {
        for hasSpoolman in [true, false] {
            let capabilities = PrinterCapabilities.of(.extendedFirmware, readerMode: .builtIn, hasSpoolman: hasSpoolman, toolsHoldSpoolID: true)
            #expect(capabilities.assignsSpoolID == hasSpoolman)
            #expect(!capabilities.linksSpoolByTool)
            #expect(!capabilities.cannotTrackSpools)
        }
    }

    @Test func aNullLinkIsNoSpool() async {
        let printer = await connected(FakeTransport(), link: NSNull())
        #expect(printer.toolheads[0].spoolID == nil)
        #expect(printer.capabilities?.linksSpoolByTool == true)
    }

    @Test func assignLinksFirstThenSetsTheFilamentWithoutASpoolParameter() async {
        let fake = FakeTransport()
        let printer = await connected(fake)
        fake.replies["printer.objects.query"] = head(6, link: 9)
        #expect(await printer.assign(assignment, toolhead: 0, force: false) == .confirmed)
        #expect(fake.scripts.count == 2)
        #expect(fake.scripts.first == link)
        #expect(fake.scripts.last?.contains("ALPHA=6") == true)
        #expect(fake.scripts.last?.contains("FILAMENT_SPOOL_ID") == false)
    }

    @Test func whatBespok3dOverwritesIsSentAgain() async {
        let fake = FakeTransport()
        let printer = await connected(fake)
        // Linked, set, still set, then Bespok3d's opaque write.
        fake.queryReplies = [head(link: 9), head(6, link: 9), head(6, link: 9), head(255, link: 9)]
        fake.replies["printer.objects.query"] = head(6, link: 9)
        #expect(await printer.assign(assignment, toolhead: 0, force: false) == .confirmed)
        #expect(fake.scripts.count == 3)
        #expect(printer.toolheads[0].alpha == 6)
    }

    @Test func aWriteThatNeverStaysIsNotConfirmed() async {
        let fake = FakeTransport()
        let printer = await connected(fake)
        fake.replies["printer.objects.query"] = head(255, link: 9)
        #expect(await printer.assign(assignment, toolhead: 0, force: false) == .notConfirmed)
    }

    @Test func aLinkThatDoesNotShowStopsTheAssign() async {
        let fake = FakeTransport()
        let printer = await connected(fake)
        fake.replies["printer.objects.query"] = head(6)
        #expect(await printer.assign(assignment, toolhead: 0, force: false) == .notConfirmed)
        #expect(fake.scripts == [link])
    }

    @Test func anUnchangedLinkIsNotSentAgain() async {
        let fake = FakeTransport()
        let printer = await connected(fake, link: 9)
        fake.replies["printer.objects.query"] = head(6, link: 9)
        #expect(await printer.assign(assignment, toolhead: 0, force: true) == .confirmed)
        #expect(fake.scripts.count == 1)
        #expect(fake.scripts.first?.hasPrefix("SET_PRINT_FILAMENT_CONFIG") == true)
    }

    @Test(arguments: [nil, 0] as [Int?])
    func anotherFilamentDropsTheOldLink(spoolID: Int?) async {
        let fake = FakeTransport()
        let printer = await connected(fake, link: 54)
        var other = assignment
        other.spoolID = spoolID
        fake.replies["printer.objects.query"] = head(6, link: NSNull())
        #expect(await printer.assign(other, toolhead: 0, force: true) == .confirmed)
        #expect(fake.scripts.first == unlink)
        #expect(printer.toolheads[0].spoolID == nil)
    }

    @Test func clearDropsTheLinkAndOutlastsBespok3dsWrite() async {
        let fake = FakeTransport()
        let printer = await connected(fake, link: 54)
        fake.queryReplies = [head(link: NSNull()), head(type: "NONE", link: NSNull()), head(link: NSNull())]
        fake.replies["printer.objects.query"] = head(type: "NONE", link: NSNull())
        #expect(await printer.clear(toolhead: 0) == .confirmed)
        #expect(fake.scripts == [unlink, "FILAMENT_DT_CLEAR CHANNEL=0", "FILAMENT_DT_CLEAR CHANNEL=0"])
        #expect(!printer.toolheads[0].hasData)
    }

    @Test func aClearThatIsRefilledEveryTimeIsNotSuccess() async {
        let fake = FakeTransport()
        let printer = await connected(fake, link: 54)
        let filled = head(link: NSNull()), empty = head(type: "NONE", link: NSNull())
        fake.queryReplies = [filled, empty, filled, empty, filled, empty, filled]
        fake.replies["printer.objects.query"] = filled
        #expect(await printer.clear(toolhead: 0) == .notConfirmed)
        #expect(fake.scripts.count == 4)
        #expect(printer.toolheads[0].spoolID == nil)
    }

    @Test func onlyAnUntrackedSpoolGetsTheNote() {
        let stock = PrinterCapabilities.of(.stock, readerMode: .unknown, hasSpoolman: false)
        let linked = PrinterCapabilities.of(.bespok3d, readerMode: .unknown, hasSpoolman: true, toolsHoldSpoolID: true)
        func note(_ capabilities: PrinterCapabilities, route: PrinterUsageRoute? = nil, bind: MultiAceBindPlan = .none, onDevice: Bool = false) -> String? {
            ToolheadAssignmentWarning.untrackedNote(capabilities: capabilities, route: route, bind: bind, isOnDeviceStorage: onDevice)
        }
        #expect(note(stock) != nil)
        #expect(note(linked) == nil)
        #expect(note(stock, route: .filaman) == nil)
        #expect(note(stock, bind: .bind(target: .bay(ace: 0, slot: 0), existingID: nil, clearFirst: nil)) == nil)
        #expect(note(stock, onDevice: true) == nil)
    }
}
