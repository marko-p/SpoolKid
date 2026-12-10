//
//  FeedBatchSelection.swift
//  SpoolKid
//
//  Purpose: The Printer tab's batch Load and Unload mode: which toolheads are
//  ticked, what the mark under each toolhead shows, and the mode's text.
//  Pure, so the tab only routes.
//

//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

import Foundation

/// The toolheads ticked for a batch that has not started.
nonisolated struct FeedBatchSelection: Equatable, Sendable {
    let kind: FeedBatchKind
    private(set) var chosen: Set<Int> = []

    init(kind: FeedBatchKind) {
        self.kind = kind
    }

    /// Ticks or unticks a toolhead; one that can't take part is left alone.
    mutating func toggle(_ toolhead: Int, eligible: Set<Int>) {
        if chosen.contains(toolhead) {
            chosen.remove(toolhead)
        } else if eligible.contains(toolhead) {
            chosen.insert(toolhead)
        }
    }

    /// Unticks the toolheads that no longer qualify (filament pulled, a print started).
    mutating func keep(only eligible: Set<Int>) {
        chosen.formIntersection(eligible)
    }

    var sorted: [Int] { chosen.sorted() }
}

/// The mark under a toolhead while the tab picks or runs a batch.
nonisolated enum FeedBatchMarkerState: Equatable, Sendable {
    case unavailable, unticked, ticked
    case waiting
    /// Under way; the step's short label when the channel names one.
    case active(String?)
    case done, failed
    /// The batch ended (Cancel or a failure) before reaching this toolhead.
    case skipped

    /// Nil outside the mode, and during a run for a toolhead not in it.
    static func state(
        toolhead: Int, selection: FeedBatchSelection?, run: FeedBatchRun?, eligible: Set<Int>, liveAction: String?
    ) -> FeedBatchMarkerState? {
        if let run {
            guard run.toolheads.contains(toolhead) else { return nil }
            if run.finished.contains(toolhead) { return .done }
            if case .failed(let failed, _)? = run.outcome, failed == toolhead { return .failed }
            if run.outcome != nil { return .skipped }
            if run.current == toolhead { return .active(liveAction.flatMap(FeedBatch.stepLabel)) }
            return .waiting
        }
        guard let selection else { return nil }
        if selection.chosen.contains(toolhead) { return .ticked }
        return eligible.contains(toolhead) ? .unticked : .unavailable
    }
}

/// What the mode says. Toolheads are named T1…T4, as the printer does.
nonisolated enum FeedBatchText {
    static func name(_ toolhead: Int) -> String { "T\(toolhead + 1)" }

    static func names(_ toolheads: [Int]) -> String {
        toolheads.map(name).formatted(.list(type: .and))
    }

    static func prompt(_ kind: FeedBatchKind) -> String {
        switch kind {
        case .load: String(localized: "Select toolheads to load", comment: "Printer tab, batch Load: the line above the bottom bar while the user ticks toolheads.")
        case .unload: String(localized: "Select toolheads to unload", comment: "Printer tab, batch Unload: the line above the bottom bar while the user ticks toolheads.")
        }
    }

    /// The bar's run button: the count once something is ticked.
    static func runButton(_ kind: FeedBatchKind, count: Int) -> String {
        switch (kind, count) {
        case (.load, 0): String(localized: "Load", comment: "Printer tab, batch Load: the bottom bar's run button before any toolhead is ticked (disabled).")
        case (.unload, 0): String(localized: "Unload", comment: "Printer tab, batch Unload: the bottom bar's run button before any toolhead is ticked (disabled).")
        case (.load, _): String(localized: "Load \(count)", comment: "Printer tab, batch Load: the bottom bar's run button. The number is how many toolheads are ticked.")
        case (.unload, _): String(localized: "Unload \(count)", comment: "Printer tab, batch Unload: the bottom bar's run button. The number is how many toolheads are ticked.")
        }
    }

    static func confirmTitle(_ kind: FeedBatchKind, toolheads: [Int]) -> String {
        let list = names(toolheads)
        return switch kind {
        case .load: String(localized: "Load \(list)?", comment: "Printer tab, batch Load confirmation title. The placeholder lists toolheads, such as T2 and T3.")
        case .unload: String(localized: "Unload \(list)?", comment: "Printer tab, batch Unload confirmation title. The placeholder lists toolheads, such as T2 and T3.")
        }
    }

    static func confirmMessage(_ kind: FeedBatchKind) -> String {
        switch kind {
        case .load: String(localized: "Each toolhead heats, loads and purges in turn. Keep SpoolKid open until it finishes.", comment: "Printer tab, batch Load confirmation message.")
        case .unload: String(localized: "Each toolhead heats and unloads in turn. Keep SpoolKid open until it finishes.", comment: "Printer tab, batch Unload confirmation message.")
        }
    }

    /// The line above the bar while a batch runs or after it ended.
    static func status(run: FeedBatchRun, liveAction: String?) -> String {
        if let outcome = run.outcome { return ended(run, outcome) }
        guard let current = run.current else { return "" }
        let toolhead = name(current)
        if run.stopping {
            return String(localized: "Stopping after \(toolhead)…", comment: "Printer tab, batch Load or Unload: Cancel was tapped; the toolhead under way finishes first. The placeholder is a toolhead such as T2.")
        }
        guard let label = liveAction.flatMap(FeedBatch.stepLabel) else {
            return String(localized: "Waiting for \(toolhead)…", comment: "Printer tab, batch Load or Unload: the step was sent and the printer has not reported the toolhead moving yet. The placeholder is a toolhead such as T2.")
        }
        return String(localized: "\(toolhead) – \(label)…", comment: "Printer tab, batch Load or Unload: the toolhead under way and its step. First placeholder is a toolhead such as T2, second a step such as Heating.")
    }

    private static func ended(_ run: FeedBatchRun, _ outcome: FeedBatchOutcome) -> String {
        switch outcome {
        case .done:
            let list = names(run.toolheads)
            return run.kind == .load
                ? String(localized: "Loaded \(list).", comment: "Printer tab, batch Load finished. The placeholder lists toolheads, such as T2 and T3.")
                : String(localized: "Unloaded \(list).", comment: "Printer tab, batch Unload finished. The placeholder lists toolheads, such as T2 and T3.")
        case .stopped(let after?):
            return String(localized: "Stopped after \(name(after)).", comment: "Printer tab, batch Load or Unload ended by Cancel after this toolhead. The placeholder is a toolhead such as T2.")
        case .stopped(nil):
            return String(localized: "Stopped.", comment: "Printer tab, batch Load or Unload ended by Cancel before any toolhead finished.")
        case .failed(let toolhead?, let reason):
            let failed = name(toolhead)
            return run.kind == .load
                ? String(localized: "\(failed) couldn't load: \(reason)", comment: "Printer tab, batch Load failed. First placeholder is a toolhead such as T2, second the printer's reason.")
                : String(localized: "\(failed) couldn't unload: \(reason)", comment: "Printer tab, batch Unload failed. First placeholder is a toolhead such as T2, second the printer's reason.")
        case .failed(nil, let reason):
            return reason
        case .interrupted:
            return String(localized: "Lost the printer during the batch. Check the printer's screen.", comment: "Printer tab, batch Load or Unload: the connection dropped while it ran.")
        }
    }
}
