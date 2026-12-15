//
//  SlotTagPayloadTests.swift
//  SpoolKidTests
//
//  Purpose: The Bambu slot tag's own record. Like the location tag it sits
//  outside the filament formats, and decoding is strict so a foreign or
//  malformed payload is never read as a slot.
//

import Foundation
import Testing
@testable import SpoolKid

struct SlotTagPayloadTests {
    private let serial = "00M00A391800001"

    @Test func roundTripsAnAMSSlot() throws {
        let payload = SlotTagPayload(serial: serial, slot: BambuSlot(ams: 0, tray: 2), name: "AMS 1 · Slot 3")

        let data = try #require(payload.encoded())
        let decoded = try #require(SlotTagPayload.decode(payload: data, mimeType: SlotTagPayload.mimeType))

        #expect(decoded == payload)
    }

    @Test func roundTripsTheExternalHolder() throws {
        let payload = SlotTagPayload(serial: serial, slot: .external, name: "External")

        let data = try #require(payload.encoded())
        let decoded = try #require(SlotTagPayload.decode(payload: data, mimeType: SlotTagPayload.mimeType))

        #expect(decoded == payload)
        #expect(decoded.slot.isExternal)
    }

    @Test func textRecordNamesTheSlot() {
        let payload = SlotTagPayload(serial: serial, slot: .external, name: "External")
        #expect(payload.textRecordString == "SpoolKid slot: External")
    }

    @Test func refusesMalformed() {
        let mime = SlotTagPayload.mimeType
        let good = #"{"protocol":"spoolkid-slot","version":1,"serial":"S1","ams":0,"tray":1,"name":"x"}"#

        #expect(SlotTagPayload.decode(payload: Data(good.utf8), mimeType: mime) != nil)
        #expect(SlotTagPayload.decode(payload: Data(good.utf8), mimeType: "application/json") == nil)
        #expect(SlotTagPayload.decode(payload: Data(good.utf8), mimeType: nil) == nil)
        #expect(SlotTagPayload.decode(payload: Data("not json".utf8), mimeType: mime) == nil)

        let wrongProtocol = #"{"protocol":"spoolkid-location","version":1,"serial":"S1","ams":0,"tray":1,"name":"x"}"#
        #expect(SlotTagPayload.decode(payload: Data(wrongProtocol.utf8), mimeType: mime) == nil)

        let wrongVersion = #"{"protocol":"spoolkid-slot","version":2,"serial":"S1","ams":0,"tray":1,"name":"x"}"#
        #expect(SlotTagPayload.decode(payload: Data(wrongVersion.utf8), mimeType: mime) == nil)

        let emptySerial = #"{"protocol":"spoolkid-slot","version":1,"serial":"","ams":0,"tray":1,"name":"x"}"#
        #expect(SlotTagPayload.decode(payload: Data(emptySerial.utf8), mimeType: mime) == nil)

        for tray in [-1, 4] {
            let outOfRange = #"{"protocol":"spoolkid-slot","version":1,"serial":"S1","ams":0,"tray":\#(tray),"name":"x"}"#
            #expect(SlotTagPayload.decode(payload: Data(outOfRange.utf8), mimeType: mime) == nil)
        }
    }

    @Test func isNotALocationTag() throws {
        let slot = try #require(SlotTagPayload(serial: serial, slot: .external, name: "External").encoded())
        let location = try #require(LocationTagPayload(uuid: UUID(), name: "Shelf A").encoded())

        #expect(LocationTagPayload.decode(payload: slot, mimeType: SlotTagPayload.mimeType) == nil)
        #expect(SlotTagPayload.decode(payload: location, mimeType: LocationTagPayload.mimeType) == nil)
    }
}
