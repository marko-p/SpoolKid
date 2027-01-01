//
//  KlipperServiceTests.swift
//  SpoolKidTests
//
//  A Klipper printer that isn't a U1: telling the two apart, its extruders,
//  chamber sensor and cameras, and what the info card says.
//

import Foundation
import Testing
@testable import SpoolKid

@Suite struct KlipperObjectsTests {
    @Test func aReadyPrinterSaysWhatItIs() {
        #expect(KlipperObjects.model(objects: ["extruder", "print_task_config"], state: "ready") == .snapmakerU1)
        #expect(KlipperObjects.model(objects: ["extruder", "toolhead"], state: "ready") == .klipper)
    }

    /// With a config error Klipper lists only what it got to, so a U1 would pass for another printer.
    @Test func aPrinterThatIsNotReadyDecidesNothing() {
        #expect(KlipperObjects.model(objects: ["webhooks", "configfile"], state: "error") == nil)
        #expect(KlipperObjects.model(objects: ["extruder"], state: "startup") == nil)
        #expect(KlipperObjects.model(objects: ["extruder"], state: nil) == nil)
        #expect(KlipperObjects.model(objects: [], state: "ready") == nil)
    }

    @Test func countsExtrudersWithoutGaps() {
        #expect(KlipperObjects.extruderCount(["toolhead", "extruder", "extruder_stepper belted"]) == 1)
        #expect(KlipperObjects.extruderCount(["extruder2", "extruder", "extruder1"]) == 3)
        #expect(KlipperObjects.extruderCount(["extruder", "extruder2"]) == 1)
        #expect(KlipperObjects.extruderCount(["toolhead"]) == 0)
    }

    @Test func findsTheChamberSensor() {
        #expect(KlipperObjects.chamberSensor(["temperature_sensor Chamber_Temp", "extruder"]) == "temperature_sensor Chamber_Temp")
        #expect(KlipperObjects.chamberSensor(["temperature_sensor chamber", "heater_generic chamber"]) == "heater_generic chamber")
        #expect(KlipperObjects.chamberSensor(["temperature_sensor mcu", "gcode_macro HEAT_CHAMBER"]) == nil)
    }

    @Test func localhostIsThePrinter() {
        let base = "http://192.168.1.20:7125"
        #expect(KlipperObjects.spoolmanServer("http://localhost:7912", base: base) == "http://192.168.1.20:7912")
        #expect(KlipperObjects.spoolmanServer("http://127.0.0.1:7912/", base: base) == "http://192.168.1.20:7912")
        #expect(KlipperObjects.spoolmanServer("http://10.0.0.9:7912", base: base) == "http://10.0.0.9:7912")
        #expect(KlipperObjects.spoolmanServer(nil, base: base) == nil)
    }
}

@MainActor
@Suite struct KlipperServiceTests {
    private static let klipperObjects = ["toolhead", "extruder", "heater_bed", "print_stats", "virtual_sdcard", "webhooks"]

    private func service(
        saved model: PrinterModel, objects: [String], state: String = "ready",
        status: [String: Any] = [:], extra: (FakeTransport) -> Void = { _ in }
    ) -> (PrinterService, FakeTransport) {
        let transport = FakeTransport()
        transport.replies["printer.info"] = ["software_version": "v0.12.0-300", "state": state]
        transport.replies["printer.objects.list"] = ["objects": objects]
        transport.replies["printer.objects.subscribe"] = ["status": status]
        extra(transport)
        let printer = SavedPrinter(id: UUID(), name: "P", address: "http://192.168.1.20", model: model,
                                   aceFirstSide: .left, aceFillOrder: .acrossFirst)
        let service = PrinterService(
            printer: printer, defaults: UserDefaults(suiteName: UUID().uuidString)!, makeTransport: { _ in transport },
            fetchText: { _, _ in nil }, readCredentials: { nil }, writeCredentials: { _ in true }, pause: {}
        )
        return (service, transport)
    }

    @Test func klipperSavedAsU1BecomesKlipper() async {
        let (service, _) = service(saved: .snapmakerU1, objects: Self.klipperObjects)
        var told: [PrinterModel] = []
        service.onModelDetected = { told.append($0) }
        await service.connect()
        #expect(service.connection == .online)
        #expect(service.model == .klipper)
        #expect(told == [.klipper])
        // A U1's firmware and toolheads are not claimed for it.
        #expect(service.capabilities == nil)
        #expect(service.toolheads.isEmpty)
    }

    @Test func u1SavedAsKlipperBecomesU1() async {
        let (service, _) = service(
            saved: .klipper, objects: Self.klipperObjects + ["print_task_config"],
            status: ["print_task_config": ["filament_type": ["PLA", "NONE", "NONE", "NONE"]]])
        await service.connect()
        #expect(service.model == .snapmakerU1)
        #expect(service.toolheads.count == 4)
        #expect(service.capabilities?.stack == .stock)
    }

    @Test func configErrorKeepsTheModel() async {
        let (service, _) = service(saved: .snapmakerU1, objects: ["webhooks", "configfile"], state: "error")
        var told: [PrinterModel] = []
        service.onModelDetected = { told.append($0) }
        await service.connect()
        #expect(service.model == .snapmakerU1)
        #expect(told.isEmpty)
    }

    @Test func klipperHasNoBuiltInCamera() async {
        let (service, _) = service(saved: .klipper, objects: Self.klipperObjects)
        await service.connect()
        #expect(service.cameras.isEmpty)
    }

    @Test func klipperShowsTheCamerasMoonrakerLists() async {
        let (service, _) = service(saved: .klipper, objects: Self.klipperObjects) {
            $0.replies["server.webcams.list"] = ["webcams": [[
                "name": "cam", "uid": "u", "service": "mjpegstreamer", "enabled": true,
                "stream_url": "/webcam/?action=stream", "snapshot_url": "/webcam/?action=snapshot"
            ]]]
        }
        await service.connect()
        #expect(service.cameras.map(\.name) == ["cam"])
        #expect(service.cameras.first?.streamPath == "/webcam/?action=stream")
    }

    @Test func twoExtrudersAndTheChamberAreRead() async {
        let (service, transport) = service(
            saved: .klipper, objects: Self.klipperObjects + ["extruder1", "temperature_sensor chamber"],
            status: [
                "extruder": ["temperature": 214.8, "target": 215.0], "extruder1": ["temperature": 24.1, "target": 0.0],
                "toolhead": ["extruder": "extruder1"], "temperature_sensor chamber": ["temperature": 41.0]
            ])
        await service.connect()
        #expect(transport.subscribedObjects?["extruder1"] != nil)
        #expect(service.live.extruders.count == 2)
        #expect(service.live.extruders[0]?.target == 215)
        #expect(service.live.activeToolhead == 1)
        #expect(service.live.chamber == 41)
    }

    @Test func spoolmanOnThePrinterItselfIsFound() async {
        let (service, _) = service(saved: .klipper, objects: Self.klipperObjects) {
            $0.replies["server.config"] = ["config": ["spoolman": ["server": "http://localhost:7912"]]]
        }
        await service.connect()
        #expect(PrinterService.sharesSpoolman(printerServer: service.spoolmanServer, connectionTarget: "spoolman|http://192.168.1.20:7912"))
    }
}

@Suite struct KlipperInfoCardTests {
    private func tiles(extruders: [Int: ExtruderState], active: Int?, activity: PrinterActivity) -> [PrinterInfoCardDisplay.Tile] {
        var live = PrinterLiveStatus()
        live.extruders = extruders
        live.activeToolhead = active
        live.bed = HeaterReading(temperature: 60, target: 60)
        return PrinterInfoCardDisplay.make(
            connection: .online, activity: activity, live: live, capabilities: nil,
            profile: .klipper, address: "http://192.168.1.20", file: nil, now: Date()
        ).tiles
    }

    @Test func showsTheNozzleOfTheHeadInUse() {
        let one = tiles(extruders: [0: ExtruderState(temperature: 214, target: 215)], active: 0, activity: .printing(percent: 1))
        #expect(one.map(\.kind) == [.nozzle, .bed])
        #expect(one.first?.value.contains("214") == true)

        let two = tiles(extruders: [0: ExtruderState(temperature: 30, target: 0), 1: ExtruderState(temperature: 240, target: 240)],
                        active: 1, activity: .printing(percent: 1))
        #expect(two.map(\.kind) == [.nozzle, .bed, .active])
        #expect(two.first?.value.contains("240") == true)
        #expect(two.last?.value == "T1")
    }

    @Test func theAddressStandsAlone() {
        let display = PrinterInfoCardDisplay.make(
            connection: .online, activity: .idle, live: PrinterLiveStatus(), capabilities: nil,
            profile: .klipper, address: "http://192.168.1.20", file: nil, now: Date())
        #expect(display.model == "Klipper")
        #expect(display.detail == "192.168.1.20")
    }
}
