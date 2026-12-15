//
//  BambuAmsCards.swift
//  SpoolKid
//
//  Purpose: The AMS units of a Bambu printer on the Printer tab, built like the ACE cards: one foldable card per unit with its four slots side by side, then the external spool holder. A tap on a slot opens its sheet. Render-only; greyed while the printer cannot be read.
//

//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//


import SwiftUI

/// The AMS unit cards and the External card for one Bambu printer.
/// Which cards are open persists under `AppConfig.bambuAmsCardsOpenedKey`; cards start folded.
struct BambuAmsCards: View {
    let cards: [BambuAmsCardDisplay]
    let isOnline: Bool
    /// Whether a card offers the Dry button.
    var showsDryer = true
    /// While Load is picking: the slots that can be picked. Cards show open, those slots are marked and the rest are dimmed and inert. Nil outside a pick.
    var pickable: Set<BambuSlot>? = nil
    /// A bar command or a Mount runs: slots (outside a Load pick) and Dry… do nothing.
    var isBusy = false
    let onDry: (Int) -> Void
    let onSlot: (BambuSlot) -> Void

    @AppStorage(AppConfig.bambuAmsCardsOpenedKey) private var stored = ""

    private var folds: AceFoldState { AceFoldState(stored: stored) }

    var body: some View {
        VStack(spacing: 8) {
            ForEach(cards) { card in
                BambuAmsCard(
                    card: card, isFolded: folds.isFolded(card.id) && pickable == nil, isOnline: isOnline, showsDryer: showsDryer,
                    pickable: pickable, isBusy: isBusy,
                    toggleFold: { toggle(card.id) },
                    onDry: { if let unit = card.unitID { onDry(unit) } },
                    onSlot: onSlot)
            }
        }
    }

    private func toggle(_ id: String) {
        var state = folds
        withAnimation(.snappy) {
            state.toggle(id)
            stored = state.stored
        }
    }
}

private struct BambuAmsCard: View {
    let card: BambuAmsCardDisplay
    let isFolded: Bool
    let isOnline: Bool
    let showsDryer: Bool
    let pickable: Set<BambuSlot>?
    let isBusy: Bool
    let toggleFold: () -> Void
    let onDry: () -> Void
    let onSlot: (BambuSlot) -> Void

    private var readings: String? {
        let parts = [card.humidity.map { "💧 \($0)" }, isFolded ? nil : card.temperature].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: "  ")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            titleRow
            if isFolded {
                swatchStrip
            } else {
                HStack(alignment: .top, spacing: 4) {
                    ForEach(card.slots) { slotButton($0) }
                }
                .padding(.top, 4)
                .disabled(!isOnline)
            }
        }
        .padding(12)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .opacity(isOnline ? 1 : 0.5)
    }

    private var titleRow: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .center, spacing: 8) {
                foldButton.layoutPriority(1)
                Spacer(minLength: 0)
                if let readings { readingsText(readings).lineLimit(1) }
                trailing
            }
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .center, spacing: 8) {
                    foldButton
                    Spacer(minLength: 0)
                    trailing
                }
                if let readings { readingsText(readings) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder
    private var trailing: some View {
        if let dryer = card.drying, dryer.isDrying {
            StatusBadge(label: dryingLabel(dryer), tint: .accentColor)
        } else if showsDryer, card.canDry, !isFolded {
            Button(action: onDry) { Text("Dry…") }
                .buttonStyle(.bordered)
                .controlSize(.large)
                .lineLimit(1)
                .fixedSize()
                .layoutPriority(1)
                .disabled(!isOnline || isBusy)
        }
    }

    private func dryingLabel(_ dryer: BambuDryer) -> String {
        let base = String(localized: "Drying", comment: "Printer tab: the ACE 2 Pro dryer is drying and the temperature is not known. Also the ACE card's status badge while the dryer runs.")
        guard let minutes = dryer.minutesLeft else { return base }
        let left = Duration.seconds(minutes * 60).formatted(.units(allowed: [.hours, .minutes], width: .narrow))
        return "\(base) · \(left)"
    }

    private var foldButton: some View {
        Button(action: toggleFold) {
            HStack(spacing: 8) {
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .rotationEffect(.degrees(isFolded ? 0 : 90))
                    .frame(width: 16)
                Text(verbatim: card.title)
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

    private func readingsText(_ text: String) -> some View {
        Text(verbatim: text).font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
    }

    /// The folded card's strip of slot colors.
    private var swatchStrip: some View {
        HStack(spacing: 6) {
            ForEach(card.slots) { slot in
                AceBaySwatch(colors: colors(slot), hasFilament: !slot.isEmpty, needsAttention: false)
                    .scaleEffect(0.7)
                    .frame(width: 26, height: 26)
            }
        }
        .accessibilityHidden(true)
    }

    private func colors(_ slot: BambuSlotDisplay) -> FilamentColors {
        FilamentColors(hexes: slot.colorHex.map { [$0] } ?? [])
    }

    private func slotButton(_ slot: BambuSlotDisplay) -> some View {
        Button { onSlot(slot.slot) } label: {
            VStack(spacing: 2) {
                AceBaySwatch(colors: colors(slot), hasFilament: !slot.isEmpty, needsAttention: false)
                if slot.isEmpty {
                    Text("Empty").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                } else {
                    Text(verbatim: slot.material ?? "").font(.caption.weight(.semibold)).lineLimit(1)
                    Text(verbatim: slot.detail ?? " ").font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                    Text(verbatim: slot.remaining ?? " ").font(.caption2.monospacedDigit()).foregroundStyle(.secondary).lineLimit(1)
                }
                // Keeps the slots level; the marker shows on the loaded one.
                Image(systemName: "play.fill").font(.caption2).foregroundStyle(Color.accentColor)
                    .opacity(slot.isLoaded ? 1 : 0)
            }
            .frame(maxWidth: .infinity, minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .overlay {
            if pickable?.contains(slot.slot) == true {
                RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.accentColor, lineWidth: 2)
            }
        }
        .opacity(pickable.map { $0.contains(slot.slot) ? 1 : 0.35 } ?? 1)
        .disabled(pickable.map { !$0.contains(slot.slot) } ?? isBusy)
        .accessibilityLabel(Text(verbatim: accessibilityLabel(slot)))
    }

    private func accessibilityLabel(_ slot: BambuSlotDisplay) -> String {
        var parts = [slot.isEmpty ? String(localized: "Empty") : [slot.material, slot.detail].compactMap { $0 }.joined(separator: " ")]
        if let remaining = slot.remaining { parts.append(remaining) }
        if slot.isLoaded { parts.append(String(localized: "Loaded")) }
        return parts.joined(separator: ", ")
    }
}
