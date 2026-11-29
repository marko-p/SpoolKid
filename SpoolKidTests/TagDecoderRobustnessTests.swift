//
//  TagDecoderRobustnessTests.swift
//  SpoolKidTests
//
//  Every decoder a scan runs on bytes read off a tag must answer nil for
//  bytes it does not understand, never trap: a trap on CoreNFC's queue takes
//  the app down mid-scan ("Crashed after scanning rfid tag", 0.34 on an
//  iPhone Duo, 2026-11-26). Seeded, so a failure reproduces.
//

import Testing
import Foundation
import CoreNFC
@testable import SpoolKid

/// Written on the decoding thread before it signals, read after the wait.
private final class DecodeResults: @unchecked Sendable {
    var isNil: [Bool] = []
}

struct TagDecoderRobustnessTests {

    /// SplitMix64: deterministic, so a crashing input comes back every run.
    private struct SeededGenerator: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
    }

    private static let mimeTypes: [String?] = [
        nil, "application/json", "application/opentag3d", "application/vnd.openprinttag",
        LocationTagPayload.mimeType
    ]

    private func randomBytes(_ count: Int, _ rng: inout SeededGenerator) -> [UInt8] {
        (0..<count).map { _ in UInt8.random(in: 0...255, using: &rng) }
    }

    /// Runs every decoder the unified read and the hub call on raw bytes.
    private func decodeEverything(_ bytes: [UInt8]) {
        let data = Data(bytes)
        for mime in Self.mimeTypes {
            _ = TagFormatService.shared.decodeDetectingFormat(payload: data, mimeType: mime)
            _ = LocationTagPayload.decode(payload: data, mimeType: mime)
        }
        _ = OpenPrintTagPayload.decode(from: data)
        _ = OpenTag3DPayload.decode(from: data)
        _ = TagFormatService.shared.decodeAnycubicACE(pages: bytes)
        _ = TagFormatService.shared.decodeElegoo(pages: bytes)
        _ = TagFormatService.shared.decodeTigerTag(dataFromPage4: bytes)
        _ = TigerTagPayload.variant(of: bytes)
        _ = Type5Format.isBlank(memory: bytes)
        _ = TagDumpDecode.isBlank(in: bytes, from: 0)
        if let text = String(bytes: bytes, encoding: .utf8) {
            _ = BackendLabel.parse(text, spoolmanURL: "http://10.0.0.1:7912", filamanURL: "http://10.0.0.2")
        }
    }

    @Test func randomBytesNeverTrapAnyDecoder() {
        var rng = SeededGenerator(state: 0x5EED_0034)
        for _ in 0..<4_000 {
            decodeEverything(randomBytes(Int.random(in: 0...600, using: &rng), &rng))
        }
    }

    /// CBOR heads that start a map, array, byte string or text string, each
    /// with every width of length argument, followed by random bytes — the
    /// shapes a random fuzz rarely reaches.
    @Test func cborHeadsWithEveryArgumentWidthNeverTrap() {
        var rng = SeededGenerator(state: 0xC0B0_0034)
        for major: UInt8 in [2, 3, 4, 5] {
            for additional: UInt8 in [24, 25, 26, 27, 31] {
                for _ in 0..<200 {
                    let head = (major << 5) | additional
                    decodeEverything([head] + randomBytes(Int.random(in: 0...40, using: &rng), &rng))
                    // The same head as the value of key 0 inside a one-entry map.
                    decodeEverything([0xA1, 0x00, head] + randomBytes(Int.random(in: 0...40, using: &rng), &rng))
                }
            }
        }
    }

    /// A byte or text string whose 8-byte length does not fit `Int`: the CBOR
    /// reader converted it with `Int(len)`, which traps.
    @Test func cborStringLengthBeyondIntIsRejected() {
        for head: UInt8 in [0x5B, 0x7B] {
            let length: [UInt8] = [0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF]
            #expect(OpenPrintTagPayload.decode(from: Data([head] + length + [0x41, 0x42])) == nil)
            // Inside the main map, under the material-name key.
            #expect(OpenPrintTagPayload.decode(from: Data([0xA1, 0x0A, head] + length)) == nil)
        }
    }

    /// A length that fits `Int` but overflows when added to the offset.
    @Test func cborStringLengthNearIntMaxIsRejected() {
        for head: UInt8 in [0x5B, 0x7B] {
            let length: [UInt8] = [0x7F, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF]
            #expect(OpenPrintTagPayload.decode(from: Data([0xA1, 0x0A, head] + length)) == nil)
        }
    }

    /// Nesting as deep as the largest NTAG216 payload allows, decoded on a
    /// thread with a background queue's 512 KB stack, as CoreNFC's is.
    @Test func cborNestingAsDeepAsATagHoldsDecodesOnABackgroundStack() {
        let depth = 900
        let payloads: [[UInt8]] = [
            [0xA1, 0x0A] + [UInt8](repeating: 0x81, count: depth) + [0x00],
            [0xA1, 0x0A] + [UInt8](repeating: 0x9F, count: depth) + [UInt8](repeating: 0xFF, count: depth),
        ]
        let done = DispatchSemaphore(value: 0)
        let decoded = DecodeResults()
        let thread = Thread {
            for payload in payloads {
                decoded.isNil.append(OpenPrintTagPayload.decode(from: Data(payload)) == nil)
            }
            done.signal()
        }
        thread.stackSize = 512 * 1024
        thread.start()
        #expect(done.wait(timeout: .now() + 30) == .success)
        // Past the nesting cap the material name is unreadable, so neither decodes.
        #expect(decoded.isNil == [true, true])
    }

    /// The cap is `CBORReader.maxNestingDepth` levels of `readValue`, the
    /// leaf included: 16 nested items read, 17 do not.
    @Test func cborNestingAtTheCapReadsAndOnePastItIsRejected() {
        func nested(_ levels: Int) -> Data {
            Data([UInt8](repeating: 0x81, count: levels - 1) + [0x00])
        }
        var atCap = CBORReader(nested(CBORReader.maxNestingDepth))
        #expect(atCap.readValue() != nil)
        var pastCap = CBORReader(nested(CBORReader.maxNestingDepth + 1))
        #expect(pastCap.readValue() == nil)
    }

    /// A Text record's text reaches the CBOR decoder with no MIME type, so
    /// ordinary text starting with "{" or "[" then a non-ASCII character is
    /// the shape a real tag can carry.
    @Test func textRecordStartingWithBraceAndNonASCIIDoesNotTrap() {
        for text in ["{ÿÿÿÿÿÿÿÿ", "[éèàùçñ€✓", "{€€€"] {
            let payload = Data(text.utf8)
            _ = TagFormatService.shared.decodeDetectingFormat(payload: payload, mimeType: nil)
        }
    }

    /// What a corrupted tag can hand over in each numeric field: a CBOR float
    /// is +inf or 1e30, a CBOR int is Int.min or Int.max.
    private static func corruptedTagData(double: Double, int: Int) -> FilamentTagData {
        FilamentTagData(
            name: "X", material: "PLA", brand: "Prusament", colorHex: "3D3E3D",
            minNozzleTemp: int, maxNozzleTemp: int, minBedTemp: int, maxBedTemp: int,
            density: double, diameter: double, transmissionDistance: double,
            manufacturedDateUnix: int, preheatTemp: int, dryingTemp: int, dryingTime: int,
            nominalNetWeight: double, actualNetWeight: double, emptyContainerWeight: double,
            consumedWeight: double, colorAlpha: int
        )
    }

    /// A scan's data is sanitized once (`clamped()`, applied by every
    /// decoder); after that, the hub's Write Tag and its capacity gauge
    /// encode it in any format. An out-of-range number trapped in the
    /// encoder's integer conversion.
    @Test(arguments: [Double.infinity, -Double.infinity, 1e30, -1e30, 1e300])
    func corruptedNumbersEncodeAfterClampingWithoutTrapping(double: Double) {
        for int in [Int.max, Int.min, Int(Int32.max), -1] {
            let data = Self.corruptedTagData(double: double, int: int).clamped()
            for format in TagFormat.allCases {
                _ = TagFormatService.shared.encode(data: data, format: format)
                _ = TagCapacityEstimator.breakdown(for: data, format: format, urlString: "https://example.com")
            }
            _ = data.fullWeightOnTag
            _ = data.remainingOnTag
            _ = FilamentMatchService.scoreFilament(
                tag: data, name: "X", material: "PLA", brand: "Prusament", colorHexes: ["3D3E3D"]
            )
        }
    }

    /// An OpenPrintTag whose nominal weight is a half-float +inf: no
    /// weight is stated, rather than an infinite one.
    @Test func openPrintTagInfiniteWeightDecodesAsUnstated() {
        // { 10: "PLA", 16: +inf (half float) }
        let payload = Data([0xA2, 0x0A, 0x63, 0x50, 0x4C, 0x41, 0x10, 0xF9, 0x7C, 0x00])
        let decoded = TagFormatService.shared.decode(payload: payload, mimeType: "application/vnd.openprinttag")
        #expect(decoded?.material == "PLA")
        #expect(decoded?.nominalNetWeight == nil)
    }

    /// Truncations and single-byte corruptions of real fixtures: the bytes a
    /// tag pulled away mid-read, or a worn tag, hands over.
    @Test func mutatedFixturesNeverTrap() {
        var rng = SeededGenerator(state: 0xF1C5_0034)
        var fixtures: [[UInt8]] = []
        let sample = FilamentTagData(
            name: "Galaxy Black", material: "PLA", brand: "Prusament", colorHex: "3D3E3D",
            minNozzleTemp: 205, maxNozzleTemp: 225, minBedTemp: 50, maxBedTemp: 60,
            density: 1.24, diameter: 1.75, nominalNetWeight: 1000, actualNetWeight: 1012,
            emptyContainerWeight: 193
        )
        for format in TagFormat.allCases {
            if let encoded = TagFormatService.shared.encode(data: sample, format: format) {
                fixtures.append([UInt8](encoded))
            }
        }
        #expect(!fixtures.isEmpty)
        for fixture in fixtures {
            for cut in 0...fixture.count { decodeEverything(Array(fixture.prefix(cut))) }
            for _ in 0..<400 {
                var mutated = fixture
                for _ in 0..<Int.random(in: 1...4, using: &rng) where !mutated.isEmpty {
                    mutated[Int.random(in: 0..<mutated.count, using: &rng)] = UInt8.random(in: 0...255, using: &rng)
                }
                decodeEverything(mutated)
            }
        }
    }
}
