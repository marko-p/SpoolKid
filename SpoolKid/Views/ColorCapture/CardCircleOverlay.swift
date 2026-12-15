//
//  CardCircleOverlay.swift
//  SpoolKid
//
//  Purpose: The card circles of the color capture screen, one ring per patch of
//  the reference card, each with the letter of its role. Live, they only show
//  what was found. In review, a drag moves a circle and a tap opens a dialog to
//  relabel (White, Grey, Black) or remove it.
//

//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

import SwiftUI

/// The named coordinate space of the full-screen camera/photo layer. Drags are
/// measured in it, so a handle that moves under the finger does not skew them.
enum ColorCaptureStageSpace {
    static let name = "colorCaptureStage"
}

// MARK: - Role text

extension PatchRole {
    /// Role name for chips and the relabel menu.
    var displayName: String {
        switch self {
        case .white: String(localized: "White", comment: "Color capture: name of the white patch of the reference card, on its add chip and in the circle's menu.")
        case .grey: String(localized: "Grey", comment: "Color capture: name of the grey patch of the reference card, on its add chip and in the circle's menu.")
        case .black: String(localized: "Black", comment: "Color capture: name of the black patch of the reference card, on its add chip and in the circle's menu.")
        }
    }

    /// The one letter drawn inside the circle.
    var letter: String {
        switch self {
        case .white: String(localized: "W", comment: "Letter inside the camera color capture circle on the white / grey / black card. One letter.")
        case .grey: String(localized: "G", comment: "Letter inside the camera color capture circle on the white / grey / black card. One letter.")
        case .black: String(localized: "B", comment: "Letter inside the camera color capture circle on the white / grey / black card. One letter.")
        }
    }

    /// VoiceOver label of the circle.
    var circleAccessibilityLabel: String {
        switch self {
        case .white: String(localized: "White card circle", comment: "VoiceOver label of the circle on the white patch of the reference card in color capture.")
        case .grey: String(localized: "Grey card circle", comment: "VoiceOver label of the circle on the grey patch of the reference card in color capture.")
        case .black: String(localized: "Black card circle", comment: "VoiceOver label of the circle on the black patch of the reference card in color capture.")
        }
    }

    /// VoiceOver label of the chip that adds the circle.
    var addAccessibilityLabel: String {
        switch self {
        case .white: String(localized: "Add white card circle", comment: "VoiceOver label of the button that adds a circle on the white patch of the reference card in color capture.")
        case .grey: String(localized: "Add grey card circle", comment: "VoiceOver label of the button that adds a circle on the grey patch of the reference card in color capture.")
        case .black: String(localized: "Add black card circle", comment: "VoiceOver label of the button that adds a circle on the black patch of the reference card in color capture.")
        }
    }
}

// MARK: - CardCircleOverlay

struct CardCircleOverlay: View {
    let circles: [PatchCircle]
    let mapping: AspectFillMapping
    let isEditable: Bool
    let onMove: (PatchRole, CGPoint) -> Void
    let onRelabel: (PatchRole, PatchRole) -> Void
    let onRemove: (PatchRole) -> Void

    var body: some View {
        ZStack {
            ForEach(circles, id: \.role) { circle in
                CardCircleMarker(circle: circle, mapping: mapping, isEditable: isEditable,
                                 onMove: onMove, onRelabel: onRelabel, onRemove: onRemove)
            }
        }
        .allowsHitTesting(isEditable)
    }
}

// MARK: - CardCircleMarker

private struct CardCircleMarker: View {
    let circle: PatchCircle
    let mapping: AspectFillMapping
    let isEditable: Bool
    let onMove: (PatchRole, CGPoint) -> Void
    let onRelabel: (PatchRole, PatchRole) -> Void
    let onRemove: (PatchRole) -> Void

    /// View-space center of the circle when the current drag began.
    @State private var dragStart: CGPoint?
    /// True while the finger is down; a `GestureState`, so a cancelled drag clears `dragStart` too.
    @GestureState private var isDragging = false
    @State private var showsOptions = false

    private static let minimumTarget: CGFloat = 44
    /// Movement under this many points is a tap, not a drag.
    private static let tapSlop: CGFloat = 6
    private static let ringColor = Color.yellow

    private var center: CGPoint { mapping.viewPoint(fromImage: circle.center) }

    /// The ring's diameter in view points.
    private var diameter: CGFloat {
        2 * (mapping.viewPoint(fromImage: CGPoint(x: circle.radius, y: 0)).x - mapping.viewPoint(fromImage: .zero).x)
    }

    var body: some View {
        let hit = max(diameter, Self.minimumTarget)
        ZStack {
            if diameter < Self.minimumTarget { badge }
            ring(hit: hit)
        }
    }

    private func ring(hit: CGFloat) -> some View {
        let face = ZStack {
            Circle().stroke(Color.black.opacity(0.5), lineWidth: 4)
            Circle().stroke(Self.ringColor, lineWidth: 2)
            if diameter >= Self.minimumTarget { letterText.foregroundStyle(Self.ringColor) }
        }
        .frame(width: diameter, height: diameter)
        .frame(width: hit, height: hit)
        .contentShape(Circle())
        return Group {
            if isEditable {
                face
                    .gesture(dragGesture)
                    .onChange(of: isDragging) { _, dragging in
                        if !dragging { dragStart = nil }
                    }
                    .confirmationDialog(circle.role.circleAccessibilityLabel, isPresented: $showsOptions, titleVisibility: .visible) {
                        ForEach(PatchRole.allCases.filter { $0 != circle.role }, id: \.self) { role in
                            Button(role.displayName) { onRelabel(circle.role, role) }
                        }
                        Button("Remove", role: .destructive) { onRemove(circle.role) }
                        Button("Cancel", role: .cancel) {}
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(circle.role.circleAccessibilityLabel)
                    .accessibilityHint(String(localized: "Drag to move. Double-tap for options.", comment: "VoiceOver hint of a card circle in color capture."))
                    .accessibilityAddTraits(.isButton)
                    .accessibilityAction { showsOptions = true }
                    .accessibilityIdentifier("colorCapture.circle.\(circle.role.rawValue)")
            } else {
                face
                    .accessibilityHidden(true)
            }
        }
        .position(center)
    }

    /// A 44 pt yellow badge with the letter, just above a ring too small to hold it, kept on the photo.
    private var badge: some View {
        let half = Self.minimumTarget / 2
        let x = min(max(center.x, half), max(mapping.viewSize.width - half, half))
        let y = min(max(center.y - diameter / 2 - half, half), max(mapping.viewSize.height - half, half))
        return letterText
            .foregroundStyle(.black)
            .frame(width: Self.minimumTarget, height: Self.minimumTarget)
            .background(Self.ringColor, in: Circle())
            .position(x: x, y: y)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    private var letterText: some View {
        Text(circle.role.letter)
            .font(.headline.weight(.bold))
            .minimumScaleFactor(0.5)
    }

    /// One finger: under 6 pt of movement is a tap and opens the options; more drags the circle,
    /// which keeps its offset from the finger. Holding first makes no difference.
    private var dragGesture: some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .named(ColorCaptureStageSpace.name))
            .updating($isDragging) { _, state, _ in state = true }
            .onChanged { value in
                let moved = hypot(value.translation.width, value.translation.height)
                guard dragStart != nil || moved >= Self.tapSlop else { return }
                let start = dragStart ?? center
                dragStart = start
                let target = CGPoint(
                    x: min(max(start.x + value.translation.width, 0), mapping.viewSize.width),
                    y: min(max(start.y + value.translation.height, 0), mapping.viewSize.height))
                onMove(circle.role, mapping.imagePoint(fromView: target))
            }
            .onEnded { value in
                if dragStart == nil, hypot(value.translation.width, value.translation.height) < Self.tapSlop {
                    showsOptions = true
                }
                dragStart = nil
            }
    }
}
