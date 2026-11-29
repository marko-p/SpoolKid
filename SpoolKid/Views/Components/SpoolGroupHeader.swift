//
//  SpoolGroupHeader.swift
//  SpoolKid
//
//  Purpose: The header of one group in the grouped spool list. Its body opens
//  the group's subject (a filament, manufacturer, material, color family or location) and its
//  chevron collapses the group. The two are separate buttons so a List row keeps
//  both independently tappable. Header text is composed here from pure helpers;
//  the totals come from SpoolListGrouping (conventions A2/A3).
//

//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

import SwiftUI

extension EnvironmentValues {
    /// True in the wide Library's sidebar, which the system holds near 320 pt:
    /// group headers put the count under the title there, not beside it.
    @Entry var isNarrowListColumn: Bool = false
}

struct SpoolGroupHeader: View {
    @Environment(\.isNarrowListColumn) private var isNarrow
    let group: SpoolGroup
    let mode: SpoolGrouping
    let isCollapsed: Bool
    /// True while a search holds the group open (`SpoolGroup.forcedOpen`): the
    /// chevron is disabled, because toggling it would do nothing.
    let isForcedOpen: Bool
    /// Spools the user has selected inside this group. Shown in the caption so a
    /// collapsed group does not hide a selection.
    let selectedCount: Int
    /// Nil when the group has no screen of its own to open; the body then toggles
    /// the group, so the whole header still does something.
    let onOpen: (() -> Void)?
    let onToggle: () -> Void

    init(group: SpoolGroup, mode: SpoolGrouping, isCollapsed: Bool, isForcedOpen: Bool = false,
         selectedCount: Int = 0, onOpen: (() -> Void)?, onToggle: @escaping () -> Void) {
        self.group = group
        self.mode = mode
        self.isCollapsed = isCollapsed
        self.isForcedOpen = isForcedOpen
        self.selectedCount = selectedCount
        self.onOpen = onOpen
        self.onToggle = onToggle
    }

    var body: some View {
        HStack(spacing: 8) {
            Button(action: onOpen ?? onToggle) {
                if isNarrow { narrowLabel } else { compactLabel }
            }
            .buttonStyle(.borderless)
            .frame(maxWidth: .infinity, alignment: .leading)

            if Self.showsChevron(for: group) {
                Button(action: onToggle) {
                    Image(systemName: "chevron.down")
                        .foregroundStyle(Color.secondary)
                        .rotationEffect(.degrees(isCollapsed ? -90 : 0))
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                        // Fixed colours do not dim with `.disabled`, so say it.
                        .opacity(isForcedOpen ? 0.3 : 1)
                }
                .buttonStyle(.borderless)
                .disabled(isForcedOpen)
                .accessibilityLabel(Self.chevronLabel(for: group, isCollapsed: isCollapsed))
                .accessibilityHint(Self.chevronHint(isForcedOpen: isForcedOpen) ?? "")
            }
        }
    }

    /// Title and totals side by side: the compact Library's header.
    private var compactLabel: some View {
        HStack(spacing: 10) {
            if mode == .filament, let filament = group.filament {
                swatch(for: filament)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        // Leading: a title that wraps inside a Button label
                        // is centred otherwise.
                        Text(group.title)
                            .font(.headline)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                        if let material = SpoolUsageRow.material(of: filament) {
                            materialChip(material)
                        }
                    }
                    Text(Self.filamentSubtitle(filament))
                        .font(.subheadline)
                        .foregroundStyle(Color.secondary)
                        .lineLimit(1)
                }
            } else {
                if mode == .color, let family = group.colorFamily {
                    FilamentSwatch(colors: FilamentColors(hexes: family.swatchHexes), size: 30)
                }
                Text(group.title)
                    .font(.headline)
                    .italic(group.isNoneGroup)
                    .foregroundStyle(group.isNoneGroup ? AnyShapeStyle(Color.secondary) : AnyShapeStyle(Color.primary))
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
            }

            Spacer(minLength: 8)

            VStack(alignment: .trailing, spacing: 2) {
                if let total = Self.totalText(for: group) {
                    Text(total)
                        .font(.subheadline)
                }
                Text(Self.caption(for: group, selectedCount: selectedCount))
                    .font(.subheadline)
                    .foregroundStyle(Color.secondary)
            }
            // The title gives up room before the total and count do.
            .fixedSize()

            if !Self.showsChevron(for: group) {
                // Holds the chevron's slot, so "No spools" lines up with the
                // other headers' counts. Inside the label, so the whole row
                // still opens the page. 42: the chevron's 44 and the outer
                // stack's 8 pt gap, less this stack's 10 pt gap.
                Color.clear
                    .frame(width: 42, height: 44)
                    .accessibilityHidden(true)
            }
        }
        .contentShape(Rectangle())
        // Fixed colours: a List button tints its label and the hierarchical
        // styles resolve against that tint.
        .foregroundStyle(Color.primary)
    }

    /// The wide Library's sidebar, which the system holds near 320 pt: the
    /// count and total go under the title instead of beside it, so the title,
    /// material chip and manufacturer get the whole width.
    private var narrowLabel: some View {
        HStack(spacing: 10) {
            if mode == .filament, let filament = group.filament {
                swatch(for: filament)
            } else if mode == .color, let family = group.colorFamily {
                FilamentSwatch(colors: FilamentColors(hexes: family.swatchHexes), size: 30)
            }
            VStack(alignment: .leading, spacing: 2) {
                if mode == .filament, let filament = group.filament {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(group.title)
                            .font(.headline)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                        if let material = SpoolUsageRow.material(of: filament) {
                            // The title wraps before the chip does.
                            materialChip(material).fixedSize()
                        }
                    }
                    Text(Self.filamentSubtitle(filament))
                        .font(.subheadline)
                        .foregroundStyle(Color.secondary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                } else {
                    Text(group.title)
                        .font(.headline)
                        .italic(group.isNoneGroup)
                        .foregroundStyle(group.isNoneGroup ? AnyShapeStyle(Color.secondary) : AnyShapeStyle(Color.primary))
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                }
                Text(Self.narrowCaption(for: group, selectedCount: selectedCount))
                    .font(.caption)
                    .foregroundStyle(Color.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            if !Self.showsChevron(for: group) {
                // The chevron's slot (44 less the 8 pt outer gap and this stack's 10), kept empty.
                Color.clear
                    .frame(width: 42, height: 44)
                    .accessibilityHidden(true)
            }
        }
        .contentShape(Rectangle())
        .foregroundStyle(Color.primary)
    }

    private func swatch(for filament: Filament) -> some View {
        FilamentSwatch(colors: filament.colors, size: 30)
    }

    private func materialChip(_ material: String) -> some View {
        Text(material)
            .font(.caption.weight(.semibold))
            .foregroundStyle(Color.secondary)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(RoundedRectangle(cornerRadius: 5).fill(Color.secondary.opacity(0.15)))
    }

    // MARK: - Copy

    /// "Collapse Original WHITE" / "Expand Original WHITE": the chevron names its
    /// group, since a list of them reads as a row of identical buttons.
    static func chevronLabel(for group: SpoolGroup, isCollapsed: Bool) -> String {
        isCollapsed
            ? String(localized: "Expand \(group.title)", comment: "VoiceOver label of a spool group's chevron while it is collapsed. %@ is the group name, such as a filament or a location.")
            : String(localized: "Collapse \(group.title)", comment: "VoiceOver label of a spool group's chevron while it is expanded. %@ is the group name, such as a filament or a location.")
    }

    /// A group with no rows (a filament or manufacturer with no spools) has
    /// nothing to collapse, so it shows no chevron at all rather than a control
    /// that does nothing (A6).
    static func showsChevron(for group: SpoolGroup) -> Bool {
        !group.entries.isEmpty
    }

    /// Why a disabled chevron is disabled; nil when it is not.
    static func chevronHint(isForcedOpen: Bool) -> String? {
        isForcedOpen ? String(localized: "The group stays open while searching.", comment: "VoiceOver hint of a spool group's chevron that is disabled while a search is running.") : nil
    }

    /// "3 spools · 2 selected". With no active spool the caption says why: "No spools"
    /// when the group has no rows at all, "Archived only" when every spool is archived.
    static func caption(for group: SpoolGroup, selectedCount: Int) -> String {
        let noActiveSpoolsText = group.entries.isEmpty
            ? SpoolUsage.noSpoolsText
            : String(localized: "Archived only", comment: "Caption of a spool group header when every spool in it is archived.")
        let text = group.spoolCount == 0 ? noActiveSpoolsText : SpoolUsage.spoolCountText(group.spoolCount)
        guard selectedCount > 0 else { return text }
        return String(localized: "\(text) · \(selectedCount) selected", comment: "Caption of a spool group header while selecting. First %@ is the spool count such as \"3 spools\", %lld is how many are selected.")
    }

    /// The sidebar's one caption line: "1 spool · 750 g", "No spools",
    /// "Archived only", with " · 2 selected" while selecting.
    static func narrowCaption(for group: SpoolGroup, selectedCount: Int) -> String {
        let counted = caption(for: group, selectedCount: 0)
        let text = totalText(for: group).map { "\(counted) · \($0)" } ?? counted
        guard selectedCount > 0 else { return text }
        return String(localized: "\(text) · \(selectedCount) selected", comment: "Caption of a spool group header while selecting. First %@ is the spool count such as \"3 spools\", %lld is how many are selected.")
    }

    /// The group's remaining weight, or nil when no active spool is left to weigh
    /// or none of them states a weight.
    static func totalText(for group: SpoolGroup) -> String? {
        guard group.spoolCount > 0, let remaining = group.remaining else { return nil }
        return SpoolUsage.weightText(remaining)
    }

    /// "AzureFilm · 1.75 mm": the vendor and diameter, whichever are known.
    static func filamentSubtitle(_ filament: Filament) -> String {
        let vendor = filament.vendor?.name.trimmingCharacters(in: .whitespacesAndNewlines)
        return [vendor, filament.diameterText]
            .compactMap { $0 }
            .filter { !$0.isEmpty }
            .joined(separator: " · ")
    }
}
