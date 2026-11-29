//
//  TipPopover.swift
//  SpoolKid
//
//  Purpose: Every first-run tip popover in the app. On iPhone it is TipKit's
//  own `popoverTip`. On iPad that popover's close button does nothing (iPadOS
//  26.5 and 27, measured 2026-11-27 with a bare view: the X is hittable, the
//  tip stays and is never invalidated), so the tip came back on every launch
//  and the popover's dismiss region swallowed the first tap meant for the
//  screen (Weigh Spools, Add Spool's Save). There the tip is a `TipView` in
//  an ordinary popover, whose X works.
//  The idiom read below is a workaround keyed to that one TipKit bug, a
//  presentation exemption — not a layout or capability rule (those read size
//  classes and `BackendCapabilities` / `ReaderAvailability`).
//

//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

import SwiftUI
import TipKit
import UIKit

nonisolated enum TipPopoverStyle: Equatable, Sendable {
    /// TipKit's `popoverTip`.
    case system
    /// A `TipView` in a plain popover.
    case tipViewInPopover

    /// Only the iPad needs the stand-in; every iPhone keeps TipKit's own.
    /// Bug-keyed, not a layout rule: TipKit's popover Close does nothing on
    /// iPadOS 26.5 and 27. Drop this (and the stand-in) when iPadOS fixes the
    /// Close button; re-test with a bare view, `Button("Anchor") {}
    /// .popoverTip(tip)` as the whole window, tapping its X on an iPad.
    static func style(for idiom: UIUserInterfaceIdiom) -> TipPopoverStyle {
        idiom == .pad ? .tipViewInPopover : .system
    }
}

extension View {
    /// Shows `tip` in a popover anchored on this view while TipKit says it
    /// should display. Nil shows nothing. `arrowEdge` as `popoverTip`'s.
    func tipPopover(_ tip: (any Tip)?, arrowEdge: Edge? = nil) -> some View {
        modifier(TipPopoverModifier(tip: tip, arrowEdge: arrowEdge))
    }
}

private struct TipPopoverModifier: ViewModifier {
    let tip: (any Tip)?
    let arrowEdge: Edge?

    func body(content: Content) -> some View {
        switch TipPopoverStyle.style(for: UIDevice.current.userInterfaceIdiom) {
        case .system:
            if let arrowEdge {
                content.popoverTip(tip, arrowEdge: arrowEdge)
            } else {
                content.popoverTip(tip)
            }
        case .tipViewInPopover:
            // On a stand-in behind the view, so a view's own `.popover` (the
            // (i)'s explanation) keeps its modifier to itself.
            content.background {
                TipViewPopover(tip: tip, arrowEdge: arrowEdge)
            }
        }
    }
}

private struct TipViewPopover: View {
    let tip: (any Tip)?
    let arrowEdge: Edge?
    @State private var isPresented = false
    @State private var anchor = PresentationAnchor()

    var body: some View {
        Color.clear
            .background(PresentationAnchorView(anchor: anchor))
            .popover(isPresented: $isPresented, arrowEdge: arrowEdge) {
                if let tip {
                    TipView(tip)
                        // TipKit's own popover is 320 pt wide on iPad.
                        .frame(width: 320)
                        .presentationCompactAdaptation(.popover)
                }
            }
            // Follows TipKit: shown while the tip should display, gone once
            // its X (or using the feature) invalidates it, or another tip of
            // a group takes its turn. A tap outside only hides it, as on iPhone.
            .task(id: tip?.id) {
                guard let tip else {
                    isPresented = false
                    return
                }
                for await shows in tip.shouldDisplayUpdates {
                    // Never over a sheet: presenting from under one makes
                    // SwiftUI dismiss it first, with its unsaved form (the
                    // Library bar comes back, tips and all, each time the
                    // sheet's keyboard goes down). The tip waits for the
                    // screen to reappear, as after a tap outside. (Once up,
                    // the tip's own popover is what the anchor presents.)
                    if !shows {
                        isPresented = false
                    } else if !isPresented {
                        let covered = await anchor.isCovered()
                        // The wait can outlast the tip: closed, used, or its
                        // group moved on meanwhile.
                        if !covered && !Task.isCancelled && tip.shouldDisplay {
                            isPresented = true
                        }
                    }
                }
            }
    }
}

/// Where a popover would be presented from, to tell whether a sheet covers it.
@MainActor
private final class PresentationAnchor {
    weak var view: UIView?

    /// True while a view controller is presented over the anchor's own (by
    /// it or an ancestor), or while the anchor is not in a window yet after
    /// a short wait (it is attached on the same pass as the tip's first check).
    func isCovered() async -> Bool {
        for _ in 0..<20 where view?.window == nil {
            try? await Task.sleep(for: .milliseconds(50))
        }
        guard let view, view.window != nil else { return true }
        var responder: UIResponder? = view
        while let next = responder, !(next is UIViewController) { responder = next.next }
        return (responder as? UIViewController)?.presentedViewController != nil
    }
}

private struct PresentationAnchorView: UIViewRepresentable {
    let anchor: PresentationAnchor

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.isUserInteractionEnabled = false
        anchor.view = view
        return view
    }

    func updateUIView(_ uiView: UIView, context: Context) {}
}
