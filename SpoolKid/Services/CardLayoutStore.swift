//
//  CardLayoutStore.swift
//  SpoolKid
//
//  Purpose: In-app card visibility (show/hide, fixed order) for a screen of
//  cards: Home's dashboard and the Printer tab. UserDefaults-backed, following
//  the FieldVisibilityStore pattern. Persists a per-kind override map under the
//  kind's own key; absent entries fall back to `kind.defaultVisible`.
//

//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

import Foundation

/// A card a screen lets the user show or hide.
nonisolated protocol CustomizableCard: CaseIterable, Identifiable, Sendable where AllCases: RandomAccessCollection {
    var rawValue: String { get }
    var title: String { get }
    var defaultVisible: Bool { get }
    /// The `AppConfig` key the screen's overrides are stored under.
    static var storageKey: String { get }
}

nonisolated enum DashboardCardKind: String, CustomizableCard {
    case tagCoverage, reorderSoon, colors, materialStats, totalValue, locations
    var id: String { rawValue }
    static let storageKey = AppConfig.dashboardHiddenCardsKey
    var title: String {
        switch self {
        case .tagCoverage: String(localized: "Tag coverage", comment: "Name of a Home dashboard card, in the Customize Dashboard list and as the card title.")
        case .reorderSoon: String(localized: "Reorder soon", comment: "Name of a Home dashboard card, in the Customize Dashboard list and as the card title.")
        case .colors: String(localized: "Colors", comment: "Name of a Home dashboard card, in the Customize Dashboard list and as the card title.")
        case .materialStats: String(localized: "Material statistics", comment: "Name of a Home dashboard card, in the Customize Dashboard list and as the card title.")
        case .totalValue: String(localized: "Total value", comment: "Name of a Home dashboard card, in the Customize Dashboard list and as the card title.")
        case .locations: String(localized: "Locations", comment: "Name of a Home dashboard card, in the Customize Dashboard list and as the card title.")
        }
    }
    /// Off by default: plenty of users never organize by shelf, and a card
    /// reading "0 locations" is noise to them. One toggle away in Customize
    /// for the users who do.
    var defaultVisible: Bool { self != .totalValue && self != .locations }
}

/// The Printer tab's optional cards. The toolheads are always shown.
nonisolated enum PrinterCardKind: String, CustomizableCard {
    case status, ace, camera
    var id: String { rawValue }
    static let storageKey = AppConfig.printerHiddenCardsKey
    var title: String {
        switch self {
        case .status: String(localized: "Printer status", comment: "Name of a Printer tab card, in its Customize list: the card with the printer's name, state and print progress.")
        case .ace: String(localized: "ACE 2 Pro units", comment: "Name of a Printer tab card, in its Customize list: the cards of the ACE 2 Pro filament units. ACE 2 Pro is a product name.")
        case .camera: String(localized: "Camera", comment: "Name of a Printer tab card, in its Customize list and as the card title: the printer's camera and screen pictures.")
        }
    }
    var defaultVisible: Bool { true }
}

/// A Bambu printer's Printer tab cards: its info card and the AMS units with the external holder.
nonisolated enum BambuPrinterCardKind: String, CustomizableCard {
    case status, ams
    var id: String { rawValue }
    static let storageKey = AppConfig.bambuPrinterHiddenCardsKey
    var title: String {
        switch self {
        case .status: String(localized: "Printer status", comment: "Name of a Printer tab card, in its Customize list: the card with the printer's name, state and print progress.")
        case .ams: String(localized: "AMS units", comment: "Name of a Bambu printer's Printer tab cards, in its Customize list: the AMS filament units and the external spool holder. AMS is Bambu Lab's product name.")
        }
    }
    var defaultVisible: Bool { true }
}

/// A Prusa printer's Printer tab cards: its info card and camera. The heads are always shown.
nonisolated enum PrusaPrinterCardKind: String, CustomizableCard {
    case status, camera
    var id: String { rawValue }
    static let storageKey = AppConfig.prusaPrinterHiddenCardsKey
    var title: String {
        switch self {
        case .status: String(localized: "Printer status", comment: "Name of a Printer tab card, in its Customize list: the card with the printer's name, state and print progress.")
        case .camera: String(localized: "Camera", comment: "Name of a Printer tab card, in its Customize list and as the card title: the printer's camera and screen pictures.")
        }
    }
    var defaultVisible: Bool { true }
}

/// A Klipper printer's Printer tab cards: its info card, camera and multi-material units. The heads are always shown.
nonisolated enum KlipperPrinterCardKind: String, CustomizableCard {
    case status, camera, units
    var id: String { rawValue }
    static let storageKey = AppConfig.klipperPrinterHiddenCardsKey
    var title: String {
        switch self {
        case .status: String(localized: "Printer status", comment: "Name of a Printer tab card, in its Customize list: the card with the printer's name, state and print progress.")
        case .camera: String(localized: "Camera", comment: "Name of a Printer tab card, in its Customize list and as the card title: the printer's camera and screen pictures.")
        case .units: String(localized: "Multi-material units", comment: "Name of a Klipper printer's Printer tab cards, in its Customize list: the units run by Happy Hare, such as an ERCF, each with its gates.")
        }
    }
    var defaultVisible: Bool { true }
}

/// Card visibility for one screen, keyed by `Kind.storageKey`.
nonisolated struct CardLayoutStore<Kind: CustomizableCard> {
    private let userDefaults: UserDefaults
    init(userDefaults: UserDefaults = .standard) { self.userDefaults = userDefaults }

    private var overrides: [String: Bool] {
        get { userDefaults.data(forKey: Kind.storageKey).flatMap { try? JSONDecoder().decode([String: Bool].self, from: $0) } ?? [:] }
        nonmutating set { userDefaults.set(try? JSONEncoder().encode(newValue), forKey: Kind.storageKey) }
    }

    func isVisible(_ kind: Kind) -> Bool { overrides[kind.rawValue] ?? kind.defaultVisible }

    func setVisible(_ visible: Bool, for kind: Kind) {
        var o = overrides
        o[kind.rawValue] = visible
        overrides = o
    }
}

typealias DashboardLayoutStore = CardLayoutStore<DashboardCardKind>
typealias PrinterLayoutStore = CardLayoutStore<PrinterCardKind>
typealias BambuPrinterLayoutStore = CardLayoutStore<BambuPrinterCardKind>
typealias PrusaPrinterLayoutStore = CardLayoutStore<PrusaPrinterCardKind>
typealias KlipperPrinterLayoutStore = CardLayoutStore<KlipperPrinterCardKind>
