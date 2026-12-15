//
//  TwoFingerPan.swift
//  SpoolKid
//
//  Purpose: A two-finger pan for the color-capture review photo. SwiftUI's drag
//  cannot require two fingers, and one finger belongs to the circles.
//

//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

import SwiftUI
import UIKit

struct TwoFingerPan: UIGestureRecognizerRepresentable {
    /// The pan began.
    let onBegan: () -> Void
    /// The fingers' translation since the pan began, in points.
    let onChanged: (CGSize) -> Void
    /// The pan ended or was cancelled.
    let onEnded: () -> Void

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let pan = UIPanGestureRecognizer()
        pan.minimumNumberOfTouches = 2
        pan.maximumNumberOfTouches = 2
        return pan
    }

    func handleUIGestureRecognizerAction(_ recognizer: UIPanGestureRecognizer, context: Context) {
        switch recognizer.state {
        case .began:
            onBegan()
        case .changed:
            let t = recognizer.translation(in: recognizer.view)
            onChanged(CGSize(width: t.x, height: t.y))
        case .ended, .cancelled, .failed:
            onEnded()
        default:
            break
        }
    }

    /// Runs beside the pinch rather than instead of it.
    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
    }

    func updateUIGestureRecognizer(_ recognizer: UIPanGestureRecognizer, context: Context) {
        recognizer.delegate = context.coordinator
    }
}
