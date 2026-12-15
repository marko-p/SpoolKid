//
//  PrusaConnectModels.swift
//  SpoolKid
//
//  Purpose: What Prusa Connect Local (PCL) and its Spoolman Connect extension
//  send, as far as SpoolKid reads it. Written from PCL's /openapi.json, its
//  docs and replies recorded from a live server (clean room: no PCL source).
//  Keys are spelled out: the state tree's keys are paths such as
//  "/tools/0/nozzle_temp", which a snake-case decoding strategy would rewrite.
//

//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

import Foundation

/// One value of the printer's flat state tree.
nonisolated enum PCLValue: Decodable, Equatable, Sendable {
    case string(String)
    case number(Double)
    case bool(Bool)
    case null

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let bool = try? container.decode(Bool.self) {
            self = .bool(bool)
        } else if let number = try? container.decode(Double.self) {
            self = .number(number)
        } else if let string = try? container.decode(String.self) {
            self = .string(string)
        } else {
            // Objects and lists are not leaves SpoolKid reads.
            self = .null
        }
    }

    var string: String? { if case .string(let value) = self { value } else { nil } }
    var number: Double? { if case .number(let value) = self { value } else { nil } }
    var bool: Bool? { if case .bool(let value) = self { value } else { nil } }
}

nonisolated struct PCLHealth: Decodable, Equatable, Sendable {
    let status: String
    let version: String
    let instanceID: String?

    enum CodingKeys: String, CodingKey {
        case status, version
        case instanceID = "instance_id"
    }
}

nonisolated struct PCLSetup: Decodable, Equatable, Sendable {
    /// `required`: every caller presents a credential; `open`: none is needed.
    let mode: String?
}

nonisolated struct PCLPairing: Decodable, Equatable, Sendable {
    let deviceCode: String
    let userCode: String
    let verificationURI: String
    let verificationURIComplete: String?
    let expiresIn: Int
    let interval: Int

    enum CodingKeys: String, CodingKey {
        case deviceCode = "device_code"
        case userCode = "user_code"
        case verificationURI = "verification_uri"
        case verificationURIComplete = "verification_uri_complete"
        case expiresIn = "expires_in"
        case interval
    }
}

/// One poll of an app pairing.
nonisolated enum PCLPairingPoll: Equatable, Sendable {
    case pending
    /// Polled too soon: wait the interval plus five seconds.
    case slowDown
    case approved(token: String)
    case denied
    /// Expired, collected already, or unknown: start again.
    case expired
}

nonisolated struct PCLDeviceList: Decodable, Sendable {
    let items: [PCLDevice]
}

nonisolated struct PCLDevice: Decodable, Equatable, Sendable, Identifiable {
    /// PCL's own id, stable across the printer's reconnections.
    let id: String
    let name: String
    let model: String?
    let serial: String?
    let firmware: String?
    let connected: Bool
    let state: [String: PCLValue]
    let tools: PCLToolTree?
    /// The commands this caller may send to this printer.
    let verbs: [String]?

    enum CodingKeys: String, CodingKey {
        case id, name, model, serial, firmware, connected, state, tools, verbs
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        name = try container.decodeIfPresent(String.self, forKey: .name) ?? ""
        model = try container.decodeIfPresent(String.self, forKey: .model)
        serial = try container.decodeIfPresent(String.self, forKey: .serial)
        firmware = try container.decodeIfPresent(String.self, forKey: .firmware)
        connected = try container.decodeIfPresent(Bool.self, forKey: .connected) ?? false
        state = try container.decodeIfPresent([String: PCLValue].self, forKey: .state) ?? [:]
        tools = try container.decodeIfPresent(PCLToolTree.self, forKey: .tools)
        verbs = try container.decodeIfPresent([String].self, forKey: .verbs)
    }

    init(id: String, name: String, model: String?, serial: String?, firmware: String?, connected: Bool,
         state: [String: PCLValue], tools: PCLToolTree?, verbs: [String]?) {
        self.id = id
        self.name = name
        self.model = model
        self.serial = serial
        self.firmware = firmware
        self.connected = connected
        self.state = state
        self.tools = tools
        self.verbs = verbs
    }

    /// `/state`, such as IDLE or PRINTING.
    var printerState: String? { state["/state"]?.string }

    func allows(_ verb: String) -> Bool { verbs?.contains(verb) ?? true }
}

nonisolated struct PCLToolTree: Decodable, Equatable, Sendable {
    /// Keyed by tool id: "0", "1" for heads, "0.2" for slot 2 of head 0's feeder. A disabled tool is null.
    let tools: [String: PCLTool?]
}

nonisolated struct PCLTool: Decodable, Equatable, Sendable {
    let type: String?
    let active: Bool?
    let nozzleDiameter: Double?
    let feederSlotCount: Int?
    let material: String?
    let nozzleTemp: Double?
    let nozzleTargetTemp: Double?

    enum CodingKeys: String, CodingKey {
        case type, active, features, feeder
        case materialPackageInstance = "material_package_instance"
        case nozzleTemp = "nozzle_temp"
        case nozzleTargetTemp = "nozzle_target_temp"
    }

    private struct Features: Decodable {
        let nozzleDiameter: Double?
        enum CodingKeys: String, CodingKey { case nozzleDiameter = "nozzle_diameter" }
    }

    private struct Feeder: Decodable {
        let slotCount: Int?
        enum CodingKeys: String, CodingKey { case slotCount = "slot_count" }
    }

    private struct Instance: Decodable {
        struct Package: Decodable {
            struct Material: Decodable { let abbreviation: String? }
            let material: Material?
        }
        let package: Package?
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        type = try container.decodeIfPresent(String.self, forKey: .type)
        active = try container.decodeIfPresent(Bool.self, forKey: .active)
        nozzleDiameter = try container.decodeIfPresent(Features.self, forKey: .features)?.nozzleDiameter
        feederSlotCount = try container.decodeIfPresent(Feeder.self, forKey: .feeder)?.slotCount
        let abbreviation = try container.decodeIfPresent(Instance.self, forKey: .materialPackageInstance)?.package?.material?.abbreviation
        material = abbreviation.flatMap { $0.trimmingCharacters(in: .whitespaces).isEmpty ? nil : $0 }
        nozzleTemp = try container.decodeIfPresent(Double.self, forKey: .nozzleTemp)
        nozzleTargetTemp = try container.decodeIfPresent(Double.self, forKey: .nozzleTargetTemp)
    }

    init(type: String?, active: Bool?, nozzleDiameter: Double?, feederSlotCount: Int?, material: String?,
         nozzleTemp: Double?, nozzleTargetTemp: Double?) {
        self.type = type
        self.active = active
        self.nozzleDiameter = nozzleDiameter
        self.feederSlotCount = feederSlotCount
        self.material = material
        self.nozzleTemp = nozzleTemp
        self.nozzleTargetTemp = nozzleTargetTemp
    }
}

/// One row of Spoolman Connect's assignment record: which spool is at one tool.
nonisolated struct PCLPosition: Decodable, Equatable, Sendable {
    let device: String
    let tool: String
    /// 0 when nothing is assigned.
    let spoolID: Int
    /// Sent back with a change; each change bumps it.
    let version: Int
    let printing: Bool
    let connected: Bool
    let pendingSpoolID: Int

    enum CodingKeys: String, CodingKey {
        case device, tool, version, printing, connected
        case spoolID = "spool_id"
        case pendingSpoolID = "pending_spool_id"
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        device = try container.decode(String.self, forKey: .device)
        tool = try container.decode(String.self, forKey: .tool)
        spoolID = try container.decodeIfPresent(Int.self, forKey: .spoolID) ?? 0
        version = try container.decodeIfPresent(Int.self, forKey: .version) ?? 0
        printing = try container.decodeIfPresent(Bool.self, forKey: .printing) ?? false
        connected = try container.decodeIfPresent(Bool.self, forKey: .connected) ?? false
        pendingSpoolID = try container.decodeIfPresent(Int.self, forKey: .pendingSpoolID) ?? 0
    }

    init(device: String, tool: String, spoolID: Int, version: Int, printing: Bool = false, connected: Bool = true, pendingSpoolID: Int = 0) {
        self.device = device
        self.tool = tool
        self.spoolID = spoolID
        self.version = version
        self.printing = printing
        self.connected = connected
        self.pendingSpoolID = pendingSpoolID
    }

    var assignedSpoolID: Int? { spoolID > 0 ? spoolID : nil }
}

/// A spool as Spoolman Connect lists it from its Spoolman.
nonisolated struct PCLSpool: Decodable, Equatable, Sendable {
    let id: Int
    let filamentName: String?
    let material: String?
    let colorHex: String?
    let vendor: String?

    enum CodingKeys: String, CodingKey { case id, filament }

    private struct Filament: Decodable {
        struct Vendor: Decodable { let name: String? }
        let name: String?
        let material: String?
        let colorHex: String?
        let vendor: Vendor?
        enum CodingKeys: String, CodingKey {
            case name, material, vendor
            case colorHex = "color_hex"
        }
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(Int.self, forKey: .id)
        let filament = try container.decodeIfPresent(Filament.self, forKey: .filament)
        filamentName = filament?.name
        material = filament?.material
        colorHex = filament?.colorHex
        vendor = filament?.vendor?.name
    }

    init(id: Int, filamentName: String?, material: String?, colorHex: String?, vendor: String?) {
        self.id = id
        self.filamentName = filamentName
        self.material = material
        self.colorHex = colorHex
        self.vendor = vendor
    }
}

/// An installed extension (a "sink" resource).
nonisolated struct PCLResource: Decodable, Equatable, Sendable {
    let type: String
    let namespace: String?
    let enabled: Bool
    let state: String?

    enum CodingKeys: String, CodingKey { case type, namespace, enabled, status }

    private struct Status: Decodable { let state: String? }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        type = try container.decodeIfPresent(String.self, forKey: .type) ?? ""
        namespace = try container.decodeIfPresent(String.self, forKey: .namespace)
        enabled = try container.decodeIfPresent(Bool.self, forKey: .enabled) ?? false
        state = try container.decodeIfPresent(Status.self, forKey: .status)?.state
    }

    init(type: String, namespace: String?, enabled: Bool, state: String?) {
        self.type = type
        self.namespace = namespace
        self.enabled = enabled
        self.state = state
    }

    /// Spoolman Connect, whichever way it was installed: its type ends in this.
    static let spoolmanConnectSuffix = "/spoolman-connect"

    var isSpoolmanConnect: Bool { type.hasSuffix(Self.spoolmanConnectSuffix) }
    var isRunning: Bool { enabled && state == "ready" }
}

nonisolated struct PCLResourceList: Decodable, Sendable {
    let items: [PCLResource]
}

nonisolated struct PCLCamera: Decodable, Equatable, Sendable {
    let name: String
    let deviceID: String?
    let snapshot: Bool?
    let stream: Bool?

    enum CodingKeys: String, CodingKey {
        case name, snapshot, stream
        case deviceID = "device_id"
    }
}

nonisolated struct PCLCameraList: Decodable, Sendable {
    let items: [PCLCamera]
}

nonisolated struct PCLCommandReply: Decodable, Equatable, Sendable {
    let ok: Bool
    let commandID: String?
    let answer: String?

    enum CodingKeys: String, CodingKey {
        case ok, answer
        case commandID = "command_id"
    }
}

/// PCL's RFC 9457 problem document: branch on `code`, never on `detail`.
nonisolated struct PCLProblem: Decodable, Sendable {
    let code: String?
    let traceID: String?

    enum CodingKeys: String, CodingKey {
        case code
        case traceID = "trace_id"
    }
}
