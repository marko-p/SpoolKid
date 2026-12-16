//
//  AceUnitCards.swift
//  SpoolKid
//
//  Purpose: The ACE 2 Pro units at the top of the Printer tab: one card per
//  unit (chamber readings, dryer line with Dry… or Stop, and the four bays with
//  the toolhead each feeds). Each card folds on its own; folded, it shows its
//  title and one summary line. Render-only: the tab supplies the data and every
//  action.
//

//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

import SwiftUI

/// The ACE units as a stack of cards, each folded or open by its own chevron.
/// Which cards are open persists under `AppConfig.aceOpenedUnitsKey`; cards start folded.
struct AceUnitCards: View {
    let units: [AceUnit]
    let isOnline: Bool
    /// The Library spool a bay's tag is linked to, if any.
    let spool: (AceBay) -> Spool?
    /// The feed phase of the toolhead a bay is in, so a Load or Unload shows on its bay.
    let headPhase: (AceBay) -> FeedPhase?
    /// Units (`AceUnit.object`) whose dryer is waiting for a change to show.
    let busyUnits: Set<String>
    let openDryer: (AceUnit) -> Void
    let openBay: (AceUnit, AceBay) -> Void
    let stopDrying: (AceUnit) -> Void

    @AppStorage private var stored: String

    /// `defaults` is for previews, so they never touch the real fold choice.
    init(
        units: [AceUnit], isOnline: Bool, spool: @escaping (AceBay) -> Spool?,
        headPhase: @escaping (AceBay) -> FeedPhase? = { _ in nil },
        busyUnits: Set<String> = [],
        openDryer: @escaping (AceUnit) -> Void,
        openBay: @escaping (AceUnit, AceBay) -> Void,
        stopDrying: @escaping (AceUnit) -> Void,
        defaults: UserDefaults = .standard
    ) {
        self.units = units
        self.isOnline = isOnline
        self.spool = spool
        self.headPhase = headPhase
        self.busyUnits = busyUnits
        self.openDryer = openDryer
        self.openBay = openBay
        self.stopDrying = stopDrying
        _stored = AppStorage(wrappedValue: "", AppConfig.aceOpenedUnitsKey, store: defaults)
    }

    private var folds: AceFoldState { AceFoldState(stored: stored) }

    var body: some View {
        VStack(spacing: 8) {
            ForEach(units) { unit in
                AceUnitCard(
                    unit: unit,
                    title: AceText.title(unit, unitCount: units.count),
                    isFolded: folds.isFolded(unit.object),
                    isOnline: isOnline,
                    spool: spool,
                    headPhase: headPhase,
                    isStopping: busyUnits.contains(unit.object),
                    toggleFold: { toggle(unit) },
                    openDryer: { openDryer(unit) },
                    openBay: { openBay(unit, $0) },
                    stopDrying: { stopDrying(unit) }
                )
            }
        }
    }

    private func toggle(_ unit: AceUnit) {
        var state = folds
        withAnimation(.snappy) {
            state.toggle(unit.object)
            stored = state.stored
        }
    }
}

private struct AceUnitCard: View {
    let unit: AceUnit
    let title: String
    let isFolded: Bool
    let isOnline: Bool
    let spool: (AceBay) -> Spool?
    let headPhase: (AceBay) -> FeedPhase?
    let isStopping: Bool
    let toggleFold: () -> Void
    let openDryer: () -> Void
    let openBay: (AceBay) -> Void
    let stopDrying: () -> Void

    private var dryerButton: (title: LocalizedStringKey, isStop: Bool)? { AceDryerControl.action(for: unit.dryer.state) }
    private var isFaulted: Bool { unit.isLinked && unit.dryer.state == .fault }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            titleRow
            if !isFolded {
                expandedContent
                    .disabled(!isOnline)
            }
        }
        .padding(12)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .opacity(isOnline ? 1 : 0.5)
    }

    @ViewBuilder
    private var expandedContent: some View {
        if unit.isLinked {
            dryerRow
        } else {
            Text(AceText.summary(unit))
                .font(.subheadline).foregroundStyle(.secondary)
        }
        HStack(alignment: .top, spacing: 4) {
            ForEach(unit.bays) { bay in
                bayButton(bay)
            }
        }
        .padding(.top, 4)
    }

    /// The fold button (title with its chevron) and, on the right, the summary
    /// line when folded or the readings when open; either drops under the title
    /// when there is no room.
    @ViewBuilder
    private var titleRow: some View {
        let trailing = isFolded ? AceText.summary(unit) : (unit.isLinked ? AceText.readings(unit) : nil)
        let badge = AceText.badge(unit).map { StatusBadge(label: $0, tint: .accentColor) }
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .center, spacing: 8) {
                foldButton.layoutPriority(1)
                Spacer(minLength: 0)
                if let trailing { readingsText(trailing).lineLimit(1) }
                badge
            }
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .center, spacing: 8) {
                    foldButton
                    Spacer(minLength: 0)
                    badge
                }
                if let trailing { readingsText(trailing) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var foldButton: some View {
        Button(action: toggleFold) {
            HStack(spacing: 8) {
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .rotationEffect(.degrees(isFolded ? 0 : 90))
                    .frame(width: 16)
                Text(title)
                    .font(.headline)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityValue(isFolded
            ? Text("Collapsed", comment: "VoiceOver value of the ACE 2 Pro unit card on the Printer tab: the unit is folded to its summary line.")
            : Text("Expanded", comment: "VoiceOver value of the ACE 2 Pro unit card on the Printer tab: the unit is unfolded and shows its bays."))
        .accessibilityAddTraits(.isToggle)
    }

    private func readingsText(_ readings: String) -> some View {
        Text(readings)
            .font(.subheadline.monospacedDigit())
            .foregroundStyle(isFolded && isFaulted ? Color.orange : Color.secondary)
    }

    private var dryerRow: some View {
        HStack(spacing: 8) {
            Button(action: openDryer) {
                Text(AceText.dryerLine(unit.dryer))
                    .font(.subheadline)
                    .foregroundStyle(unit.dryer.state == .fault ? Color.orange : Color.primary)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if let action = dryerButton {
                Button(action.title, action: action.isStop ? stopDrying : openDryer)
                    .buttonStyle(.bordered)
                    .controlSize(.large)
                    .lineLimit(1)
                    .fixedSize()
                    .layoutPriority(1)
                    .disabled(action.isStop && isStopping)
            }
        }
    }

    private func bayButton(_ bay: AceBay) -> some View {
        let state = AceText.bayState(bay, headPhase: headPhase(bay))
        let needsAttention = bay.isBlocked || bay.error != nil
        return Button { openBay(bay) } label: {
            VStack(spacing: 4) {
                AceBaySwatch(colors: AceBayColors.colors(for: bay, spool: spool(bay)), hasFilament: bay.hasFilament, needsAttention: needsAttention)
                Text(state)
                    .font(.caption)
                    .foregroundStyle(needsAttention ? Color.orange : Color.secondary)
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
                // Keeps the bays level when only some of them feed a toolhead.
                Text(verbatim: bay.toolhead.map { "T\($0 + 1)" } ?? " ")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!unit.isLinked)
        .opacity(unit.isLinked ? 1 : 0.4)
        .accessibilityLabel(AceBayText.accessibilityLabel(bay, state: state))
    }
}

/// The dryer button the card and the strip share.
enum AceDryerControl {
    static func action(for state: AceDryerState) -> (title: LocalizedStringKey, isStop: Bool)? {
        switch state {
        case .idle: ("Dry…", false)
        case .starting, .heating, .drying, .other: ("Stop", true)
        case .cooldown, .fault: nil
        }
    }
}

enum AceBayText {
    static func accessibilityLabel(_ bay: AceBay, state: String) -> String {
        if let toolhead = bay.toolhead {
            let name = "T\(toolhead + 1)"
            return String(localized: "Bay \(bay.lane), \(state), feeds \(name)", comment: "VoiceOver label of an ACE 2 Pro bay button on the Printer tab. Placeholders in order: the bay number 1 to 4, its state such as Ready or Empty, and the toolhead it feeds such as T2.")
        }
        return String(localized: "Bay \(bay.lane), \(state)", comment: "VoiceOver label of an ACE 2 Pro bay button on the Printer tab when it feeds no toolhead. Placeholders in order: the bay number 1 to 4, and its state such as Ready or Empty.")
    }
}

enum AceBayColors {
    /// The Library spool's colors, else the tag's, else none (a neutral swatch).
    static func colors(for bay: AceBay, spool: Spool?) -> FilamentColors {
        if let spool { return spool.filament.colors }
        if let hex = bay.tagColorHex { return FilamentColors(hexes: [hex]) }
        return FilamentColors(hexes: [])
    }
}

/// A 28 pt swatch in a fixed 36 pt frame, so an orange attention ring never
/// changes a bay's size. An empty bay is a dashed outline.
struct AceBaySwatch: View {
    let colors: FilamentColors
    let hasFilament: Bool
    let needsAttention: Bool

    var body: some View {
        ZStack {
            if hasFilament {
                FilamentSwatch(colors: colors, size: 28)
            } else {
                Circle()
                    .strokeBorder(Color.swatchBorder, style: StrokeStyle(lineWidth: 1.5, dash: [3, 3]))
                    .frame(width: 28, height: 28)
            }
            if needsAttention {
                Circle().stroke(Color.orange, lineWidth: 2.5).frame(width: 35, height: 35)
            }
        }
        .frame(width: 36, height: 36)
    }
}

// MARK: - Previews

#if DEBUG
enum AcePreviewData {
    static func bay(_ lane: Int, filament: Bool = true, hex: String? = nil, toolhead: Int? = nil, blocked: Bool = false, motion: AceBayMotion = .idle) -> AceBay {
        AceBay(lane: lane, hasFilament: filament, motion: motion, isBlocked: blocked, error: nil, tagUID: nil, tagMaterial: nil, tagBrand: nil, tagColorHex: hex, materialSet: nil, toolhead: toolhead)
    }

    static func dryer(_ state: AceDryerState, target: Int? = nil, left: Int? = nil) -> AceDryer {
        AceDryer(state: state, targetC: target, remainingMinutes: left, durationMinutes: nil, fault: nil, mode: .manual, humidityAllowed: false, lastTempC: 45, lastMinutes: 360)
    }

    static let bays = [
        bay(1, hex: "E53935", toolhead: 0), bay(2, hex: "1E88E5", toolhead: 1),
        bay(3, filament: false, toolhead: 2), bay(4, hex: "FDD835", toolhead: 3),
    ]

    static func unit(_ name: String?, linked: Bool = true, dryer: AceDryer = dryer(.idle), bays: [AceBay] = bays) -> AceUnit {
        AceUnit(object: name.map { "ace2k \($0)" } ?? "ace2k", name: name, isLinked: linked,
                chamberC: linked ? 25.8 : nil, humidity: linked ? 17 : nil, dryer: dryer, bays: bays)
    }

    static func cards(_ units: [AceUnit], defaults: UserDefaults = .standard) -> some View {
        ScrollView {
            AceUnitCards(units: units, isOnline: true, spool: { _ in nil }, openDryer: { _ in }, openBay: { _, _ in }, stopDrying: { _ in }, defaults: defaults)
                .padding()
        }
        .background(Color(.systemGroupedBackground))
    }
}

#Preview("Idle unit") { AcePreviewData.cards([AcePreviewData.unit(nil)]) }

#Preview("Heating, blocked bay") {
    AcePreviewData.cards([AcePreviewData.unit("a", dryer: AcePreviewData.dryer(.heating, target: 55, left: 134), bays: [
        AcePreviewData.bay(1, hex: "E53935", toolhead: 0, blocked: true),
        AcePreviewData.bay(2, hex: "1E88E5", toolhead: 1, motion: .feeding),
        AcePreviewData.bay(3, filament: false),
        AcePreviewData.bay(4, hex: nil),
    ])])
}

#Preview("Two units") { AcePreviewData.cards([AcePreviewData.unit("a"), AcePreviewData.unit("b", dryer: AcePreviewData.dryer(.drying, target: 45, left: 74))]) }

#Preview("Unlinked unit") { AcePreviewData.cards([AcePreviewData.unit("a", linked: false)]) }

#Preview("One open") {
    let defaults = UserDefaults(suiteName: "AceUnitCardsPreview") ?? .standard
    defaults.set("ace2k a", forKey: AppConfig.aceOpenedUnitsKey)
    return AcePreviewData.cards([AcePreviewData.unit("a", dryer: AcePreviewData.dryer(.drying, target: 45, left: 74)), AcePreviewData.unit("b")], defaults: defaults)
}
#endif
