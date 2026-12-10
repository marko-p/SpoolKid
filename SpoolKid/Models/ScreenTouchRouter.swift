//
//  ScreenTouchRouter.swift
//  SpoolKid
//
//  Purpose: Turns fingers on the printer's screen picture into the screen's
//  own touches (down, move, up), keeping a pinch from pressing anything. The
//  first finger is held for `holdWindow`: a second finger inside it makes the
//  gesture a pinch and nothing is sent; a second finger later lifts the touch
//  first. Pure: the surface reports fingers and the hold's end, this decides.
//

//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

import CoreGraphics

nonisolated struct ScreenTouchRouter: Equatable {
    enum Action: String, Equatable, Sendable {
        case down, move, up
    }

    struct Touch: Equatable, Sendable {
        let action: Action
        /// In the surface's own points; `ScreenTouchRouter.pixel` maps it to the screen.
        let point: CGPoint
    }

    /// Two fingers of a pinch land well inside this (Claude's call, 2026-12-07);
    /// a tap waits this long before it reaches the printer.
    static let holdWindow: Duration = .milliseconds(100)
    /// A finger that moves this far during the hold is a drag: it is sent at once.
    static let dragSlop: CGFloat = 10

    private enum State: Equatable {
        case idle
        /// One finger, not sent yet.
        case pending(origin: CGPoint, last: CGPoint)
        /// One finger, sent.
        case touching(last: CGPoint)
        /// Two or more fingers: nothing is sent until every finger is up.
        case pinching
    }

    private var state = State.idle

    /// A finger landed; `fingers` counts every finger now down.
    mutating func fingerDown(at point: CGPoint, fingers: Int) -> [Touch] {
        switch state {
        case .idle where fingers == 1:
            state = .pending(origin: point, last: point)
            return []
        case .touching(let last):
            state = .pinching
            return [Touch(action: .up, point: last)]
        default:
            state = .pinching
            return []
        }
    }

    /// The single finger moved; a pinch's fingers send nothing.
    mutating func fingerMoved(to point: CGPoint) -> [Touch] {
        switch state {
        case .pending(let origin, _):
            guard hypot(point.x - origin.x, point.y - origin.y) > Self.dragSlop else {
                state = .pending(origin: origin, last: point)
                return []
            }
            state = .touching(last: point)
            return [Touch(action: .down, point: origin), Touch(action: .move, point: point)]
        case .touching:
            state = .touching(last: point)
            return [Touch(action: .move, point: point)]
        case .idle, .pinching:
            return []
        }
    }

    /// The hold ran out with one finger still down: it is a touch.
    mutating func holdElapsed() -> [Touch] {
        guard case .pending(let origin, let last) = state else { return [] }
        state = .touching(last: last)
        return last == origin
            ? [Touch(action: .down, point: origin)]
            : [Touch(action: .down, point: origin), Touch(action: .move, point: last)]
    }

    /// A finger lifted at `point`; `remaining` fingers are still down.
    mutating func fingerLifted(at point: CGPoint, remaining: Int) -> [Touch] {
        switch state {
        case .pending(let origin, _):
            // A quick tap, lifted inside the hold.
            state = .idle
            return [Touch(action: .down, point: origin), Touch(action: .up, point: point)]
        case .touching:
            state = .idle
            return [Touch(action: .up, point: point)]
        case .pinching:
            if remaining == 0 { state = .idle }
            return []
        case .idle:
            return []
        }
    }

    /// The system took the touches (a call came in, the view went away).
    mutating func cancelled() -> [Touch] {
        defer { state = .idle }
        if case .touching(let last) = state { return [Touch(action: .up, point: last)] }
        return []
    }

    /// `point` in a surface of `size` showing a picture of `image` pixels, as
    /// the screen's pixel; clamped to the picture.
    static func pixel(_ point: CGPoint, surface size: CGSize, image: CGSize) -> (x: Int, y: Int) {
        guard size.width > 0, size.height > 0, image.width > 0, image.height > 0 else { return (0, 0) }
        let x = (point.x / size.width * image.width).rounded()
        let y = (point.y / size.height * image.height).rounded()
        return (Int(min(max(x, 0), image.width - 1)), Int(min(max(y, 0), image.height - 1)))
    }
}

/// Whether a finished pinch opens or closes the fullscreen picture.
nonisolated enum CameraPinch {
    /// Spread to at least this to open fullscreen.
    static let openScale: CGFloat = 1.2
    /// Squeeze to at most this to close it.
    static let closeScale: CGFloat = 0.85

    static func toggles(scale: CGFloat, isFullscreen: Bool) -> Bool {
        isFullscreen ? scale <= closeScale : scale >= openScale
    }
}
