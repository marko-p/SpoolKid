//
//  LibraryDetailChannel.swift
//  SpoolKid
//
//  Purpose: What the wide Library's right column and the pages in it tell each
//  other. Present in the environment only there; the compact Library leaves it
//  nil, so its pages keep pushing and popping as before.
//  - A page at the column's root cannot `dismiss()` (nothing is pushed under
//    it), so it asks the column to close instead (`PageExit`).
//  - Pages push through the column's one path (`push`, `PushLink`), so choosing
//    another item in the sidebar can empty it; the compact Library keeps each
//    page's own `navigationDestination`.
//  - A page that holds the screen (an open edit form, an unsaved weighing
//    reading) says so, and the sidebar list and Library bar wait for it.
//

//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

import SwiftUI

@Observable
final class LibraryDetailChannel {
    /// Returns the column to its placeholder. Set by the Library tab.
    @ObservationIgnored var close: () -> Void = {}
    /// Pushes a page onto the column's one path, so a new sidebar selection can
    /// empty it. Set by the Library tab.
    @ObservationIgnored var push: (LibraryPush) -> Void = { _ in }
    /// Where a filament's manufacturer picker, pushed as its own page, sends the
    /// pick: the filament page registers here by filament id.
    @ObservationIgnored var manufacturerPicks: [Int: (ManufacturerChoice) -> Void] = [:]
    /// Who holds the screen right now, by token, so two holders in one column
    /// (a page pushed over an editing page) cannot release each other.
    private(set) var holders: Set<UUID> = []

    var isHeld: Bool { !holders.isEmpty }

    func set(_ token: UUID, holding: Bool) {
        if holding { holders.insert(token) } else { holders.remove(token) }
    }

    /// For a layout or page change, which cannot leave a hold behind.
    func releaseAll() { holders = [] }
}

extension EnvironmentValues {
    @Entry var libraryDetail: LibraryDetailChannel? = nil
}

/// Leaves the current page: pops it, or, at the root of the wide Library's
/// right column, where there is nothing to pop to, closes the column.
struct PageExit: DynamicProperty {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.isPresented) private var isPushed
    @Environment(\.libraryDetail) private var detail

    func callAsFunction() {
        if let detail, !isPushed { detail.close() } else { dismiss() }
    }
}

private struct HoldsLibraryDetail: ViewModifier {
    let holds: Bool
    @Environment(\.libraryDetail) private var detail
    @State private var token = UUID()

    func body(content: Content) -> some View {
        content
            .onAppear { detail?.set(token, holding: holds) }
            .onChange(of: holds) { _, now in detail?.set(token, holding: now) }
            // Gone with the page, so the hold cannot outlive what set it.
            .onDisappear { detail?.set(token, holding: false) }
    }
}

extension View {
    /// Marks this page as holding the wide Library's screen while `holds`.
    func holdsLibraryDetail(_ holds: Bool) -> some View {
        modifier(HoldsLibraryDetail(holds: holds))
    }
}

/// A row that opens `push` in the wide Library's right column (on the column's
/// path) and `local` everywhere else, so the compact Library is unchanged.
struct PushLink<Label: View, Local: View>: View {
    let push: LibraryPush
    @ViewBuilder let local: () -> Local
    @ViewBuilder let label: () -> Label
    @Environment(\.libraryDetail) private var detail

    var body: some View {
        if detail != nil {
            NavigationLink(value: push, label: label)
        } else {
            NavigationLink(destination: local, label: label)
        }
    }
}
