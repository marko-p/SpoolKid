//
//  LiveCircleTracker.swift
//  SpoolKid
//
//  Purpose: Steadies the card circles the live preview shows. A set of circles the
//  card patch finder returns is shown only after the same cards were found on two
//  frames in a row (a card a frame misses does not restart the count), a shown set is
//  kept while frames agree with it, and it is cleared after a short hold without
//  agreement. Pure value type; no UIKit.
//

//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

import CoreGraphics
import Foundation

nonisolated struct LiveCircleTracker: Sendable {

    /// A new set is shown once this many detection frames in a row found the same cards (live detection runs at about 5 fps).
    static let confirmFrames = 2
    /// A shown set is cleared this long after the last frame that agreed with it, in frame time.
    static let holdDuration: TimeInterval = 1.0

    /// The circles to show.
    private(set) var shown: [PatchCircle] = []

    private var lastAgreement: TimeInterval?
    /// When each shown role was last found, so a card that has gone drops after the hold.
    private var lastSeen: [PatchRole: TimeInterval] = [:]
    private var pending: [PatchCircle] = []
    private var pendingCount = 0

    /// Takes one detection frame's circles (empty when it found none) at `timestamp`, and returns the circles to show.
    /// `imageAspect` is the grid's height over width.
    @discardableResult
    mutating func update(found: [PatchCircle], at timestamp: TimeInterval, imageAspect: Double) -> [PatchCircle] {
        if !found.isEmpty, !shown.isEmpty, Set(found.map(\.role)).isSubset(of: shown.map(\.role)),
           Self.agree(found, shown, imageAspect: imageAspect) {
            // Same cards (a card this frame missed included): keep the shown circles where they are,
            // so the rings do not jitter. A pending larger set keeps its count. A card not found
            // for the hold drops out.
            lastAgreement = timestamp
            for circle in found { lastSeen[circle.role] = timestamp }
            shown.removeAll { timestamp - (lastSeen[$0.role] ?? timestamp) >= Self.holdDuration }
            return shown
        }
        if found.isEmpty {
            pending = []
            pendingCount = 0
        } else if !pending.isEmpty, Self.agree(found, pending, imageAspect: imageAspect) {
            // The same cards, though a frame may find one more or one fewer of them: the count goes on,
            // and the latest frame's set is the one that will show.
            pendingCount += 1
            pending = found
        } else {
            pending = found
            pendingCount = 1
        }
        if pendingCount >= Self.confirmFrames {
            shown = pending
            lastAgreement = timestamp
            lastSeen = Dictionary(uniqueKeysWithValues: shown.map { ($0.role, timestamp) })
            pending = []
            pendingCount = 0
        } else if let last = lastAgreement, timestamp - last >= Self.holdDuration {
            shown = []
            lastAgreement = nil
        }
        return shown
    }

    /// Advances time on a frame where detection did not run: it neither agrees nor disagrees,
    /// but a shown set still expires after the hold.
    @discardableResult
    mutating func tick(at timestamp: TimeInterval) -> [PatchCircle] {
        if let last = lastAgreement, timestamp - last >= Self.holdDuration {
            shown = []
            lastAgreement = nil
        }
        return shown
    }

    /// True when `a` and `b` share at least one role and each circle of `a` whose role `b` also holds
    /// is within one radius of the circle of that role in `b`. A card one set has and the other
    /// lacks does not break agreement: a frame often misses one card of a fan.
    static func agree(_ a: [PatchCircle], _ b: [PatchCircle], imageAspect: Double) -> Bool {
        let shared = a.filter { circle in b.contains { $0.role == circle.role } }
        guard !shared.isEmpty else { return false }
        return shared.allSatisfy { circle in
            guard let other = b.first(where: { $0.role == circle.role }) else { return false }
            let dx = Double(circle.center.x - other.center.x)
            let dy = Double(circle.center.y - other.center.y) * imageAspect
            return (dx * dx + dy * dy).squareRoot() <= max(circle.radius, other.radius)
        }
    }
}
