//
//  AssignAllStrip.swift
//  SpoolKid
//
//  Purpose: The Printer tab's strip above the toolheads, shown while ACE
//  bays have found spools their toolheads don't hold, and its Assign All
//  popup: one confirmation, then every spool in toolhead order (`AssignAll`).
//  The popup and the failure alert hang off the tab, never the strip: the
//  strip goes as soon as the last spool is assigned.
//

//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

import SwiftUI

struct AssignAllStrip: View {
    let items: [AssignAllItem]
    let spoolman: Bool
    let start: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Label(AssignAll.stripText(count: items.count, spoolman: spoolman), systemImage: "tag")
                .font(.subheadline.weight(.medium))
                .frame(maxWidth: .infinity, alignment: .leading)
            Button(String(localized: "Assign All", comment: "Printer tab: button on the strip above the toolheads, and the title of its popup; assigns every spool the ACE bays found to the toolheads they feed."), action: start)
                .buttonStyle(.borderedProminent)
                .accessibilityIdentifier("printer.assignAll")
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 14).fill(Color(uiColor: .secondarySystemGroupedBackground)))
    }
}

extension View {
    /// Asks once, then assigns every spool the ACE bays found; `working` is
    /// true while they are sent.
    func assignAllConfirmation(isPresented: Binding<Bool>, working: Binding<Bool>) -> some View {
        modifier(AssignAllConfirmation(isPresented: isPresented, working: working))
    }
}

private struct AssignAllConfirmation: ViewModifier {
    @Binding var isPresented: Bool
    @Binding var working: Bool
    @EnvironmentObject private var printer: PrinterService
    @EnvironmentObject private var store: SpoolDataStore
    @State private var failures: String?

    func body(content: Content) -> some View {
        let items = AssignAll.items(printer: printer, store: store)
        content
            // A centred alert, as the single Assign's (`AssignSpoolConfirmation`).
            .alert(
                String(localized: "Assign All", comment: "Printer tab: button on the strip above the toolheads, and the title of its popup; assigns every spool the ACE bays found to the toolheads they feed."),
                isPresented: $isPresented
            ) {
                if !items.isEmpty {
                    Button(String(localized: "Assign \(items.count) Spools", comment: "Printer tab, Assign All popup button. %lld is the number of spools assigned.")) {
                        assign()
                    }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text(AssignAll.confirmationLines(items) { warning(for: $0)?.line })
            }
            .alert(
                Text("Couldn't Assign", comment: "Alert title: a spool could not be assigned to a printer toolhead."),
                isPresented: Binding(get: { failures != nil }, set: { if !$0 { failures = nil } })
            ) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(failures ?? "")
            }
    }

    private func warning(for item: AssignAllItem) -> (line: String, needsForce: Bool)? {
        guard let toolhead = printer.toolheads.first(where: { $0.index == item.toolhead }) else { return nil }
        return ToolheadImportAssignment.warning(spool: item.spool, tag: ToolheadAssignmentWarning.pickedTag(for: item.spool),
                                                toolhead: toolhead, printer: printer, store: store)
    }

    private func assign() {
        // Read again at the tap: a print may have started, or an offer gone.
        guard !printer.activity.blocksWrites, !working else { return }
        let items = AssignAll.items(printer: printer, store: store)
        guard !items.isEmpty else { return }
        let forced = Dictionary(uniqueKeysWithValues: items.map { ($0.toolhead, warning(for: $0)?.needsForce ?? false) })
        working = true
        Task {
            let failed = await AssignAll.run(items) { item in
                await ToolheadImportAssignment.assignConfirmed(item.spool, toolhead: item.toolhead, force: forced[item.toolhead] ?? false,
                                                               printer: printer, store: store)
            }
            working = false
            if !failed.isEmpty {
                failures = failed.map { "T\($0.item.toolhead + 1): \($0.message)" }.joined(separator: "\n")
            }
        }
    }
}
