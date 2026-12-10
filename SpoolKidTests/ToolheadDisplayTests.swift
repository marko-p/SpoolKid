//
//  ToolheadDisplayTests.swift
//  SpoolKidTests
//
//  What each toolhead shows and says: filament, live lines, source badge.
//

import Testing
import Foundation
@testable import SpoolKid

private func head(_ index: Int = 3, material: String? = "PLA", subtype: String? = "Silk", vendor: String? = "AzureFilm", loaded: Bool = true) -> ToolheadState {
    ToolheadState(index: index, material: material, vendor: vendor, subtype: subtype, colorHexes: material == nil ? [] : ["8B1A3A", "F0A010", "2A35B5"], alpha: 255, isLoaded: loaded, isOfficial: false)
}

@Test func thePrintingToolheadShowsEverything() {
    let d = ToolheadDisplay.make(toolhead: head(), extruder: ExtruderState(temperature: 215, target: 215, isParked: false, nozzleDiameter: 0.4, filamentDetected: true),
                                 activeToolhead: 3, activity: .printing(percent: 31), weightLeftText: "738 g", attention: [])
    #expect(d.number == 4 && d.isActive && d.activity == .printing && d.glow == .full)
    #expect(d.filamentLabel == "PLA Silk" && d.brand == "AzureFilm" && d.emptyText == nil)
    #expect(d.temperatureText == "215 / 215 °C" && d.compactTemperatureText == "215°")
    #expect(d.loadText == "Loaded" && d.nozzleText == nil && d.weightLeftText == "738 g")
    #expect(d.accessibilityLabel == "T4, PLA Silk, AzureFilm, \(d.sourceLabel ?? "?"), Printing, 215 / 215 °C, 738 g left, Loaded")
}
@Test func theActiveToolheadWhileIdleIsActiveNotPrinting() {
    let d = ToolheadDisplay.make(toolhead: head(), extruder: nil, activeToolhead: 3, activity: .idle, weightLeftText: nil, attention: [])
    #expect(d.activity == .active)
}
@Test func aCoolingParkedToolheadGlowsFaintly() {
    let d = ToolheadDisplay.make(toolhead: head(2), extruder: ExtruderState(temperature: 170, target: 0, isParked: true, nozzleDiameter: 0.4, filamentDetected: nil),
                                 activeToolhead: 3, activity: .printing(percent: 31), weightLeftText: nil, attention: [])
    #expect(d.activity == .parked && d.glow == .faint && d.temperatureText == "170 °C")
}
@Test func belowFiftyDegreesTheNozzleIsDark() {
    let e = ExtruderState(temperature: 49, target: 0, isParked: true, nozzleDiameter: 0.4, filamentDetected: nil)
    #expect(ToolheadDisplay.make(toolhead: head(), extruder: e, activeToolhead: nil, activity: .idle, weightLeftText: nil, attention: []).glow == .none)
}
@Test func anEmptyToolheadShowsEmptyAndItsNozzle() {
    let d = ToolheadDisplay.make(toolhead: head(0, material: nil, subtype: nil, vendor: nil, loaded: false),
                                 extruder: ExtruderState(temperature: 32, target: 0, isParked: true, nozzleDiameter: 0.4, filamentDetected: false),
                                 activeToolhead: 3, activity: .idle, weightLeftText: nil, attention: [])
    #expect(d.fill == nil && d.filamentLabel == nil && d.emptyText == "Empty")
    #expect(d.loadText == "No filament" && d.nozzleText == "0.4 mm")
}
@Test func loadedWithoutDataIsUnknownFilament() {
    let d = ToolheadDisplay.make(toolhead: head(0, material: nil, subtype: nil, vendor: nil, loaded: true), extruder: nil, activeToolhead: nil, activity: .idle, weightLeftText: nil, attention: [])
    #expect(d.emptyText == "Unknown filament")
}
@Test func noExtruderDataShowsNoLiveLines() {
    let d = ToolheadDisplay.make(toolhead: head(), extruder: nil, activeToolhead: nil, activity: .idle, weightLeftText: nil, attention: [])
    #expect(d.temperatureText == nil && d.compactTemperatureText == nil && d.activity == nil && d.glow == .none && d.nozzleText == nil)
}
@Test func withoutASensorNotLoadedComesFromThePrinterConfig() {
    let d = ToolheadDisplay.make(toolhead: head(loaded: false), extruder: nil, activeToolhead: nil, activity: .idle, weightLeftText: nil, attention: [])
    #expect(d.loadText == "Not loaded")
}
@Test func detailFollowsTheToolheadsWidth() {
    #expect(ToolheadDisplay.Detail.forWidth(119) == .compact)
    #expect(ToolheadDisplay.Detail.forWidth(120) == .full)
}
@Test func aZeroNozzleDiameterIsNotShown() {
    let d = ToolheadDisplay.make(toolhead: head(0, material: nil, subtype: nil, vendor: nil, loaded: false),
                                 extruder: ExtruderState(temperature: 32, target: 0, isParked: true, nozzleDiameter: 0, filamentDetected: false),
                                 activeToolhead: nil, activity: .idle, weightLeftText: nil, attention: [])
    #expect(d.nozzleText == nil)
}
@Test func theSourceIsShownAndSpokenRightAfterTheBrand() {
    let toolhead = head()
    let d = ToolheadDisplay.make(toolhead: toolhead, extruder: nil, activeToolhead: nil, activity: .idle, weightLeftText: nil, attention: [])
    let source = toolhead.source.label
    #expect(source != nil && d.sourceLabel == source)
    #expect(d.accessibilityLabel == "T4, PLA Silk, AzureFilm, \(source ?? "?"), Loaded")
}
@Test func spoolFoundReplacesTheSourceLabel() {
    let d = ToolheadDisplay.make(toolhead: head(), extruder: nil, activeToolhead: nil, activity: .idle, weightLeftText: nil, attention: [], spoolFound: true)
    #expect(d.sourceLabel == "Spool found" && d.sourceIsCue)
    #expect(d.accessibilityLabel.contains("Spool found"))
}
@Test func sourceOverrideIsShown() {
    let d = ToolheadDisplay.make(toolhead: head(), extruder: nil, activeToolhead: nil, activity: .idle, weightLeftText: nil, attention: [], source: .aceTag)
    #expect(d.sourceLabel == "ACE tag" && !d.sourceIsCue)
    #expect(d.accessibilityLabel.contains("ACE tag"))
}
@Test func informationalNotesDontWarn() {
    let d = ToolheadDisplay.make(toolhead: head(), extruder: nil, activeToolhead: nil, activity: .idle, weightLeftText: nil,
                                 attention: [], notes: [ToolheadNote.clearedWhenUnloaded.message, ToolheadNote.replacedByTag.message])
    #expect(!d.showsWarning)
    #expect(d.notes.count == 2)
    #expect(d.accessibilityLabel.contains(ToolheadNote.clearedWhenUnloaded.message))
}
@Test func attentionWarns() {
    let d = ToolheadDisplay.make(toolhead: head(), extruder: nil, activeToolhead: nil, activity: .idle, weightLeftText: nil,
                                 attention: ["Tag not in Library"], notes: [ToolheadNote.changedOnPrinter.message])
    #expect(d.showsWarning)
}
