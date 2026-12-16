//
//  CameraTouchSurface.swift
//  SpoolKid
//
//  Purpose: The layer over the camera card's picture: reports a finished
//  pinch (fullscreen in or out) and, over the printer's screen, its fingers
//  through `ScreenTouchRouter`. UIKit, because SwiftUI's gestures do not say
//  how many fingers are down, and a pinch must not press the screen.
//

//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

import SwiftUI
import UIKit
import UIKit.UIGestureRecognizerSubclass

struct CameraTouchSurface: UIViewRepresentable {
    /// Over the printer's screen: fingers become its touches.
    let forwardsTouches: Bool
    /// A touch, in this surface's points, and the surface's size.
    let onTouch: (ScreenTouchRouter.Touch, CGSize) -> Void
    /// A pinch ended at this scale.
    let onPinch: (CGFloat) -> Void

    func makeUIView(context: Context) -> SurfaceView {
        let view = SurfaceView()
        view.isMultipleTouchEnabled = true
        view.backgroundColor = .clear
        let pinch = UIPinchGestureRecognizer(target: view, action: #selector(SurfaceView.pinched(_:)))
        // The fingers still reach the router, which keeps a pinch off the screen itself.
        pinch.cancelsTouchesInView = false
        view.addGestureRecognizer(pinch)
        view.addGestureRecognizer(view.claim)
        return view
    }

    func updateUIView(_ view: SurfaceView, context: Context) {
        view.forwardsTouches = forwardsTouches
        view.claim.isEnabled = forwardsTouches
        view.onTouch = onTouch
        view.onPinch = onPinch
    }

    static func dismantleUIView(_ view: SurfaceView, coordinator: ()) {
        view.cancelTouches()
    }

    final class SurfaceView: UIView {
        var forwardsTouches = false
        var onTouch: (ScreenTouchRouter.Touch, CGSize) -> Void = { _, _ in }
        var onPinch: (CGFloat) -> Void = { _ in }
        let claim = ScreenClaim()
        private var router = ScreenTouchRouter()
        private var hold: Task<Void, Never>?

        override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
            guard forwardsTouches else { return }
            let down = fingersDown(event)
            for touch in touches {
                emit(router.fingerDown(at: touch.location(in: self), fingers: down))
            }
            hold?.cancel()
            hold = Task { [weak self] in
                try? await Task.sleep(for: ScreenTouchRouter.holdWindow)
                guard !Task.isCancelled, let self else { return }
                self.emit(self.router.holdElapsed())
            }
        }

        override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
            guard forwardsTouches, let touch = touches.first else { return }
            emit(router.fingerMoved(to: touch.location(in: self)))
        }

        override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
            guard forwardsTouches, let touch = touches.first else { return }
            hold?.cancel()
            let remaining = fingersDown(event) - touches.count
            emit(router.fingerLifted(at: touch.location(in: self), remaining: max(remaining, 0)))
        }

        override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
            cancelTouches()
        }

        func cancelTouches() {
            hold?.cancel()
            emit(router.cancelled())
        }

        @objc func pinched(_ recognizer: UIPinchGestureRecognizer) {
            if recognizer.state == .ended { onPinch(recognizer.scale) }
        }

        /// Fingers on this view now, those just lifted included.
        private func fingersDown(_ event: UIEvent?) -> Int {
            event?.touches(for: self)?.filter { $0.phase != .cancelled }.count ?? 1
        }

        private func emit(_ touches: [ScreenTouchRouter.Touch]) {
            for touch in touches { onTouch(touch, bounds.size) }
        }
    }

    /// Over the printer's screen, keeps the page from scrolling under a drag
    /// meant for the printer (found at the printer, 2026-12-07: the Printer
    /// tab's scroll view took the fingers and the screen never moved). It
    /// begins at the first finger and holds every scroll view off until the
    /// last lifts; the fingers still reach the surface, and the pinch still works.
    final class ScreenClaim: UIGestureRecognizer {
        override init(target: Any? = nil, action: Selector? = nil) {
            super.init(target: target, action: action)
            cancelsTouchesInView = false
            delaysTouchesBegan = false
            delaysTouchesEnded = false
        }

        override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
            if state == .possible { state = .began }
        }

        override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
            if state == .began || state == .changed { state = .changed }
        }

        override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
            let down = event.touches(for: self)?.filter { $0.phase != .ended && $0.phase != .cancelled } ?? []
            if down.isEmpty { state = .ended }
        }

        override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
            state = .cancelled
        }

        /// A scroll view's pan waits for this to fail, which it never does
        /// while a finger is on the screen.
        override func shouldBeRequiredToFail(by other: UIGestureRecognizer) -> Bool {
            other.view is UIScrollView
        }

        /// The pinch on the same view still recognizes.
        override func canPrevent(_ other: UIGestureRecognizer) -> Bool { false }
        override func canBePrevented(by other: UIGestureRecognizer) -> Bool { false }
    }
}
