//
//  PrinterService+MultiAce.swift
//  SpoolKid
//
//  Purpose: Load, Unload and batch Load/Unload for a U1 running multiACE. The
//  printer answers a command at once, so each waiter decides by state, as the
//  ace2k path does: `head_loading` and `head_source` of the `ace` object, the
//  feed channel, and the console lines that say why a load failed.
//

//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

import Foundation

extension PrinterService {
    private static var multiAceUnknownBayMessage: String {
        String(localized: "SpoolKid can't tell which ACE bay feeds this toolhead. Load it from the bay instead.", comment: "Printer error: a Load was tapped on a toolhead when the printer's multiACE does not say which ACE unit and bay feed it.")
    }

    /// Whether an ACE feeds this toolhead, so Load and Unload go to
    /// `ACE_LOAD_HEAD` / `ACE_UNLOAD_HEAD`. A manual or feeder head, or any head in
    /// normal mode (stock feeders), keeps the non-ACE path; so does a printer
    /// without multiACE.
    func multiAceFeeds(_ toolhead: Int) -> Bool {
        guard let multi = ace.multiAce else { return false }
        if multi.headSource[toolhead] != nil { return true }
        return multi.mode != "normal" && !multi.headManual.contains(toolhead) && !multi.headFeeder.contains(toolhead)
    }

    /// `bay`: the bay the user loads from, which names its unit and slot; else
    /// the bay the status says feeds the head.
    func multiAceLoad(toolhead: Int, from bay: AceBayKey? = nil) async -> PrinterActionOutcome {
        if let refused = feedRefusal(toolhead: toolhead) { return refused }
        guard let gcode = multiAceLoadScript(toolhead: toolhead, from: bay) else { return .failed(Self.multiAceUnknownBayMessage) }
        beginFeed(toolhead)
        defer { endFeed(toolhead) }
        return await multiAceFeed(.load, toolhead: toolhead, gcode: gcode)
    }

    func multiAceUnload(toolhead: Int) async -> PrinterActionOutcome {
        if let refused = feedRefusal(toolhead: toolhead) { return refused }
        beginFeed(toolhead)
        defer { endFeed(toolhead) }
        return await multiAceFeed(.unload, toolhead: toolhead, gcode: PrinterCommands.multiAceUnload(head: toolhead))
    }

    /// The Load command for the bay that feeds `toolhead`; nil when the status
    /// does not say which unit and slot that is.
    private func multiAceLoadScript(toolhead: Int, from bay: AceBayKey? = nil) -> String? {
        guard let key = bay ?? ace.feeder(of: toolhead),
              let unit = ace.units.first(where: { $0.object == key.unit }),
              let index = unit.multiAce?.index,
              let slot = unit.bays.first(where: { $0.lane == key.lane })?.slot else { return nil }
        return PrinterCommands.multiAceLoad(head: toolhead, ace: index, slot: slot)
    }

    /// Whether the filament reaches the toolhead: the feed channel when it
    /// reports a state, else the toolhead's own sensor.
    private func multiAceHeadLoaded(_ toolhead: Int) -> Bool {
        feed[toolhead]?.headLoaded ?? (toolheads.first { $0.index == toolhead }?.isLoaded == true)
    }

    /// multiACE's reply to a Load can be an error (its identity push is refused
    /// when the head already has a spool id) although the load finished, and it
    /// can outrun the state push. A rejection is weighed against the state after this.
    private static let multiAceRejectionGrace: Duration = .seconds(2)

    /// Sends `gcode` and waits for the head's state. A Load is done once
    /// `head_loading` showed the head and then dropped it with filament in the
    /// head; an Unload once `head_source` is gone and the head is empty, after
    /// activity (or a source at the tap). A console line about the head, or a
    /// failed feed channel, fails it.
    private func multiAceFeed(_ kind: FeedBatchKind, toolhead: Int, gcode: String) async -> PrinterActionOutcome {
        let tapped = Date()
        let baseline = feed[toolhead]?.phase
        var sawActivity = kind == .unload && ace.multiAce?.headSource[toolhead] != nil
        // The channel moved (loading or unloading) since the tap, so a failed phase is this run's.
        var channelMoved = false
        return await run(
            gcode, timeout: .seconds(300),
            notConfirmed: String(localized: "The printer hasn't reported the end of this yet. Check the toolhead.", comment: "Printer error: a toolhead Load or Unload was sent but the printer's state did not show it finishing in time."),
            rejectionGrace: Self.multiAceRejectionGrace,
            begin: {}, cleanup: {},
            evaluate: { [weak self] in
                guard let self else { return nil }
                let multi = self.ace.multiAce
                let loading = multi?.headLoading.contains(toolhead) == true
                let phase = self.feed[toolhead]?.phase
                if phase == .unloading || phase == .loading { channelMoved = true }
                if loading || (kind == .unload && (phase == .unloading || phase == .loading)) { sawActivity = true }
                if let line = self.multiAceFailureLine(toolhead: toolhead, since: tapped) { return .failed(line) }
                // A retry that fails with the code the last one left still shows as moved.
                if case .failed(let code) = phase, channelMoved || phase != baseline {
                    return .failed(self.feedFailureReason(toolhead: toolhead, code: code, since: tapped))
                }
                switch kind {
                case .load:
                    if sawActivity, !loading, phase == .loaded || self.multiAceHeadLoaded(toolhead) { return .done }
                case .unload:
                    if sawActivity, !loading, multi?.headSource[toolhead] == nil, !self.multiAceHeadLoaded(toolhead) { return .done }
                }
                return nil
            }
        )
    }

    /// The newest console line since `since` that is about this toolhead: an
    /// ace2k-style line, or a `[multiACE]` line naming the head (`HEAD=n` or "head n+1"). With
    /// `errorsOnly` (the default) it must also read as an error, so an
    /// informational line mid-feed never fails it; a feed that already failed
    /// takes any such line as its reason.
    func multiAceFailureLine(toolhead: Int, since: Date, errorsOnly: Bool = true) -> String? {
        let lanes = ace.units.flatMap(\.bays).filter { $0.toolhead == toolhead }.map(\.lane)
        return console.last { line in
            line.date >= since
                && (Self.consoleLine(line.text, concerns: toolhead, lanes: lanes) || Self.multiAceLine(line.text, concerns: toolhead))
                && (!errorsOnly || line.isError || Self.readsAsError(line.text))
        }?.text
    }

    /// A `[multiACE]` line naming the toolhead: `HEAD=n` (the wire's 0-based number),
    /// or the word "head n+1" (multiACE's console names heads 1-based, e.g. "Head 4
    /// unloaded successfully" is toolhead 3). A `Tn` name is not matched, because it
    /// is unknown whether the printer writes Klipper's 0-based tool number or the
    /// display's 1-based one (no live capture yet).
    nonisolated static func multiAceLine(_ text: String, concerns toolhead: Int) -> Bool {
        guard text.hasPrefix("[multiACE]") else { return false }
        let pattern = "HEAD=\(toolhead)(?![0-9])|\\bhead \(toolhead + 1)(?![0-9])"
        return text.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil
    }

    /// Whether a line says something went wrong: an explicit error or fail word.
    /// (Klipper's own "!! " marker is kept apart, in `PrinterConsoleLine.isError`.)
    nonisolated static func readsAsError(_ text: String) -> Bool {
        text.range(of: "\\b(error|fail\\w*)", options: [.regularExpression, .caseInsensitive]) != nil
    }

    /// A batch under multiACE: the heads an ACE feeds run `ACE_LOAD_HEAD` /
    /// `ACE_UNLOAD_HEAD` one by one; any others (manual or feeder heads, normal
    /// mode) keep the stock `AUTO_FEEDING_BATCH`, run first.
    func walkMixedBatch(_ kind: FeedBatchKind, toolheads: [Int]) async -> FeedBatchOutcome {
        let aceHeads = toolheads.filter(multiAceFeeds)
        let others = toolheads.filter { !multiAceFeeds($0) }
        var lastOther: Int?
        if !others.isEmpty {
            let outcome = await walkBatch(FeedBatch.steps(kind, toolheads: others))
            guard outcome == .done else { return outcome }
            lastOther = others.last
        }
        guard !aceHeads.isEmpty else { return .done }
        let outcome = await walkMultiAceBatch(kind, toolheads: aceHeads)
        if case .stopped(let after) = outcome { return .stopped(after: after ?? lastOther) }
        return outcome
    }

    /// A batch under multiACE sends no `AUTO_FEEDING_BATCH`: each chosen head
    /// runs the single-head Load or Unload in order, Cancel honoured between heads.
    func walkMultiAceBatch(_ kind: FeedBatchKind, toolheads: [Int]) async -> FeedBatchOutcome {
        var lastFinished: Int?
        for toolhead in toolheads {
            if batch?.stopping == true { return .stopped(after: lastFinished) }
            // A print started from elsewhere: no further head may heat or move.
            if activity.blocksWrites { return .failed(toolhead: nil, reason: Self.busyMessage) }
            setBatchCurrent(toolhead)
            let gcode: String
            switch kind {
            case .load:
                guard let script = multiAceLoadScript(toolhead: toolhead) else {
                    return .failed(toolhead: toolhead, reason: Self.multiAceUnknownBayMessage)
                }
                gcode = script
            case .unload:
                gcode = PrinterCommands.multiAceUnload(head: toolhead)
            }
            let result = await multiAceFeed(kind, toolhead: toolhead, gcode: gcode)
            if transport == nil { return .interrupted }
            switch result {
            case .done:
                markBatchFinished(toolhead)
                lastFinished = toolhead
            case .failed(let reason), .notConfirmed(let reason):
                return .failed(toolhead: toolhead, reason: reason)
            case .stopped:
                return .stopped(after: lastFinished)
            }
        }
        return .done
    }

    /// Done once the unit reports the auto-dry setting sent: the switch, and
    /// when on, the thresholds and temperature. The printer reports humidity
    /// as a Double and the form sends whole numbers, so they compare rounded.
    func setAutoDry(_ unit: AceUnit, enabled: Bool, rhStart: Int, rhEnd: Int, tempC: Int) async -> PrinterActionOutcome {
        guard let multi = unit.multiAce else {
            return .failed(String(localized: "This ACE has no auto-dry.", comment: "Printer error: the auto-dry settings were sent for an ACE unit that is not a multiACE unit."))
        }
        let gcode = PrinterCommands.multiAceAutoDry(ace: multi.index, enabled: enabled, rhStart: rhStart, rhEnd: rhEnd, tempC: tempC)
        return await unitAction(unit, gcode: gcode) { current in
            guard let autoDry = current.multiAce?.autoDry, autoDry.enabled == enabled else { return false }
            guard enabled else { return true }
            return Int(autoDry.rhStart.rounded()) == rhStart && Int(autoDry.rhEnd.rounded()) == rhEnd && autoDry.tempC == tempC
        }
    }
}

// MARK: - Assign binds the spool

extension PrinterService {
    nonisolated static var multiAceBindFailedMessage: String {
        String(localized: "multiACE didn't bind the spool to the bay.", comment: "Printer error: Assign set the toolhead, but the printer's multiACE did not show the spool bound to the ACE bay that feeds it.")
    }

    /// Binds `spool` in multiACE's table as `plan` says; nil when the plan has
    /// nothing to do. Each step is decided by the `ace` state, not by the
    /// reply. Under a bay target `.confirmed` means `spool_binding` names an
    /// entry linked to the spool. The state shows no per-head binding, so a head
    /// target is `.notConfirmed` once multiACE took the command.
    func bindMultiAce(_ spool: Spool, toolhead: Int, plan: MultiAceBindPlan) async -> ToolheadWriteOutcome? {
        guard case .bind(let target, let existingID, let clearFirst) = plan else { return nil }
        guard !activity.blocksWrites else { return .failed(Self.busyMessage) }
        let failed = ToolheadWriteOutcome.failed(Self.multiAceBindFailedMessage)
        if let clear = clearFirst {
            let cleared = await bindStep(PrinterCommands.multiAceSpoolAssign(ace: clear.ace, slot: clear.slot, id: nil)) {
                $0.binding[clear.bindingKey] == nil
            }
            guard cleared else { return failed }
        }
        let assignment = ToolheadAssignment(spool: spool, sendsSpoolID: false)
        let label = spool.filament.name ?? ""
        switch target {
        case .bay(let aceIndex, let slot):
            let key = AceBayKeyWire(ace: aceIndex, slot: slot).bindingKey
            let bound: (MultiAceState) -> Bool = { multi in multi.binding[key].flatMap { multi.spools[$0] }?.spoolmanID == spool.id }
            if let multi = ace.multiAce, bound(multi) { return .confirmed }
            let gcode = existingID.map { PrinterCommands.multiAceSpoolAssign(ace: aceIndex, slot: slot, id: $0) }
                ?? PrinterCommands.multiAceSpoolAdd(assignment, label: label, spoolmanID: spool.id, bay: (aceIndex, slot))
            return await bindStep(gcode, reached: bound) ? .confirmed : failed
        case .head(let head):
            var id = existingID
            if id == nil {
                let add = PrinterCommands.multiAceSpoolAdd(assignment, label: label, spoolmanID: spool.id, bay: nil)
                guard await bindStep(add, reached: { $0.entryID(forSpoolmanID: spool.id) != nil }) else { return failed }
                id = ace.multiAce?.entryID(forSpoolmanID: spool.id)
            }
            guard let id, ace.multiAce?.spools[id]?.spoolmanID == spool.id else { return failed }
            if await send(PrinterCommands.multiAceSpoolAssign(head: head, id: id)) != nil { return failed }
            // The state shows no per-head binding, so the reply alone never makes this confirmed.
            return .notConfirmed
        }
    }

    /// Sends `gcode` and waits for the state to satisfy `reached`; true only when it did.
    private func bindStep(_ gcode: String, reached: @escaping (MultiAceState) -> Bool) async -> Bool {
        let outcome = await run(
            gcode, timeout: .seconds(3),
            notConfirmed: Self.multiAceBindFailedMessage,
            begin: {}, cleanup: {},
            evaluate: { [weak self] in
                guard let multi = self?.ace.multiAce else { return nil }
                return reached(multi) ? .done : nil
            }
        )
        return outcome == .done
    }
}
