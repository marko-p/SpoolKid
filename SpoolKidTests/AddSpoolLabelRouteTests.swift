//
//  AddSpoolLabelRouteTests.swift
//  SpoolKidTests
//
//  Scan Label inside Add Spool: what a scanned label does to the filament
//  search, and when the camera button shows.
//

import Foundation
import Testing
@testable import SpoolKid

struct AddSpoolLabelRouteTests {

    private static let tagData = FilamentTagData(
        name: "Matte Charcoal", material: "PLA", brand: "Bambu", colorHex: "2B2B2B",
        minNozzleTemp: 190, maxNozzleTemp: 220, minBedTemp: 45, maxBedTemp: 60
    )

    private static func label(_ origin: BackendLabel.Origin, _ record: BackendLabel.Record) -> BackendLabel {
        BackendLabel(origin: origin, record: record)
    }

    @Test func ocrWithAMatchSelectsThatFilament() {
        let route = AddSpoolLabelRoute.decide(
            ocrTagData: Self.tagData, existingMatchID: 7, backendLabel: nil, activeBackend: .spoolman)
        #expect(route == .selectFilament(7))
    }

    @Test func ocrWithoutAMatchCreatesAFilament() {
        let route = AddSpoolLabelRoute.decide(
            ocrTagData: Self.tagData, existingMatchID: nil, backendLabel: nil, activeBackend: nil)
        guard case .createFilament(let data) = route else {
            Issue.record("expected createFilament, got \(route)")
            return
        }
        #expect(data.brand == "Bambu")
    }

    @Test func aFilamentLabelOfTheActiveBackendSelectsIt() {
        let route = AddSpoolLabelRoute.decide(
            ocrTagData: nil, existingMatchID: nil,
            backendLabel: Self.label(.spoolman, .filament(12)), activeBackend: .spoolman)
        #expect(route == .selectFilament(12))
    }

    @Test func foreignBackendFilamentLabelIsNotUsed() {
        let route = AddSpoolLabelRoute.decide(
            ocrTagData: nil, existingMatchID: nil,
            backendLabel: Self.label(.filaman, .filament(3)), activeBackend: .spoolman)
        #expect(route == .notAFilamentLabel)
    }

    @Test func spoolLabelIsNotAFilamentLabel() {
        let route = AddSpoolLabelRoute.decide(
            ocrTagData: nil, existingMatchID: nil,
            backendLabel: Self.label(.spoolman, .spool(5)), activeBackend: .spoolman)
        #expect(route == .notAFilamentLabel)
    }

    @Test func onDeviceLibraryRefusesEveryBackendLabel() {
        let route = AddSpoolLabelRoute.decide(
            ocrTagData: nil, existingMatchID: nil,
            backendLabel: Self.label(.spoolman, .filament(1)), activeBackend: nil)
        #expect(route == .notAFilamentLabel)
    }

    @Test func aWebURLOrUnparseableQRIsNotAFilamentLabel() {
        #expect(AddSpoolLabelRoute.decide(
            ocrTagData: nil, existingMatchID: nil,
            backendLabel: nil, activeBackend: .spoolman) == .notAFilamentLabel)
        #expect(AddSpoolLabelRoute.decide(
            ocrTagData: nil, existingMatchID: nil,
            backendLabel: nil, activeBackend: .filaman) == .notAFilamentLabel)
    }

    @Test func ocrCandidateBecomesTagDataWithTheTagsTabDefaults() {
        let empty = OCRParsedCandidate(
            material: nil, subtype: nil, brand: nil, filamentName: nil, colorHex: nil,
            serialNumber: nil, diameterMM: nil, netWeightG: 750,
            minNozzleTemp: nil, maxNozzleTemp: nil, minBedTemp: nil, maxBedTemp: nil,
            isBedTempInferred: false, wasNozzleExplicitlyLabeled: false, wasBedExplicitlyLabeled: false,
            confidenceByField: [:], rawLines: [], rawLineBoxes: [])
        let data = ScanResolutionService.tagData(from: empty)
        #expect(data.material == "PLA")
        #expect(data.brand == "Unknown")
        #expect(data.colorHex == "FFFFFF")
        #expect(data.minNozzleTemp == 200 && data.maxNozzleTemp == 220)
        #expect(data.minBedTemp == 60 && data.maxBedTemp == 60)
        #expect(data.nominalNetWeight == 750)
    }

    @Test func aLabelWithAnUnreadMaterialOrColorIsNotMatchedSilently() {
        func candidate(material: String?, colorHex: String?) -> OCRParsedCandidate {
            OCRParsedCandidate(
                material: material, subtype: nil, brand: "Polymaker", filamentName: nil, colorHex: colorHex,
                serialNumber: nil, diameterMM: nil, netWeightG: nil,
                minNozzleTemp: nil, maxNozzleTemp: nil, minBedTemp: nil, maxBedTemp: nil,
                isBedTempInferred: false, wasNozzleExplicitlyLabeled: false, wasBedExplicitlyLabeled: false,
                confidenceByField: [:], rawLines: [], rawLineBoxes: [])
        }
        #expect(AddSpoolLabelRoute.canMatchExisting(candidate(material: "PETG", colorHex: "FFFFFF")))
        #expect(!AddSpoolLabelRoute.canMatchExisting(candidate(material: nil, colorHex: "FFFFFF")))
        #expect(!AddSpoolLabelRoute.canMatchExisting(candidate(material: "PETG", colorHex: nil)))
    }

    @Test func theCameraButtonNeedsAnActionAndACamera() {
        #expect(FilamentSelectionView.showsScanLabel(hasAction: true, cameraAvailable: true))
        #expect(!FilamentSelectionView.showsScanLabel(hasAction: true, cameraAvailable: false))
        #expect(!FilamentSelectionView.showsScanLabel(hasAction: false, cameraAvailable: true))
    }
}
