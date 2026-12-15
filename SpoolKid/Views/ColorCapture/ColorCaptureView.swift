//
//  ColorCaptureView.swift
//  SpoolKid
//
//  Purpose: The camera color capture screen. Gates on camera permission, then
//  shows the live preview or the frozen review in one full-screen frame (so the
//  view-to-image mapping is shared), with the sample circle, the card
//  circles, and the close, guide and size controls. Presented full screen;
//  hands back the chosen hex through `onUse`.
//

//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

import AVFoundation
import SwiftUI

// MARK: - ColorCaptureView

struct ColorCaptureView: View {
    /// Called with the chosen `RRGGBB` hex when the user taps Use Color; the screen then dismisses.
    let onUse: (String) -> Void

    @StateObject private var model: ColorCaptureModel
    @State private var cameraStatus: AVAuthorizationStatus
    @Environment(\.dismiss) private var dismiss

    init(onUse: @escaping (String) -> Void) {
        self.onUse = onUse
        _cameraStatus = State(initialValue: Self.fixtureRequested
            ? .authorized : AVCaptureDevice.authorizationStatus(for: .video))
        _model = StateObject(wrappedValue: ColorCaptureModel(source: Self.makeSource()))
    }

    /// True when the DEBUG fixture replaces the camera (`-color_capture_fixture`), so no permission is needed.
    private static var fixtureRequested: Bool {
        #if DEBUG
        ColorCaptureFixtureSource.requestedName(arguments: ProcessInfo.processInfo.arguments) != nil
        #else
        false
        #endif
    }

    private static func makeSource() -> ColorCaptureFrameSource {
        #if DEBUG
        if let name = ColorCaptureFixtureSource.requestedName(arguments: ProcessInfo.processInfo.arguments) {
            return ColorCaptureFixtureSource(name: name)
        }
        #endif
        return ColorCaptureCamera()
    }

    var body: some View {
        Group {
            switch cameraStatus {
            case .authorized:
                ColorCaptureScreen(model: model, onUse: use, onClose: { dismiss() })
            case .notDetermined:
                Color.black.ignoresSafeArea()
            default:
                CameraPermissionView(
                    status: cameraStatus,
                    message: String(localized: "Camera access is off. Turn it on in iOS Settings to capture a spool's color.", comment: "Color capture: shown when camera access was denied."),
                    onRequest: { Task { await refreshAndRequestAccess() } },
                    onCancel: { dismiss() }
                )
            }
        }
        .preferredColorScheme(.dark)
        .task { await refreshAndRequestAccess() }
    }

    /// Reads the camera status and, when it is undecided, asks for access and reads it again.
    private func refreshAndRequestAccess() async {
        guard !Self.fixtureRequested else { return }
        cameraStatus = AVCaptureDevice.authorizationStatus(for: .video)
        if cameraStatus == .notDetermined {
            _ = await AVCaptureDevice.requestAccess(for: .video)
            cameraStatus = AVCaptureDevice.authorizationStatus(for: .video)
        }
    }

    private func use(_ hex: String) {
        onUse(hex)
        dismiss()
    }
}

// MARK: - ColorCaptureScreen

/// Live and review, once camera access is granted.
private struct ColorCaptureScreen: View {
    @ObservedObject var model: ColorCaptureModel
    let onUse: (String) -> Void
    let onClose: () -> Void

    /// View-space center of the circle when the current drag began.
    @State private var dragStartCenter: CGPoint?
    /// True while the sample circle's finger is down; a `GestureState`, so a cancelled drag clears
    /// `dragStartCenter` too.
    @GestureState private var isDraggingSample = false
    /// Top edge of the review panel in screen space; the review photo fills the space above it.
    @State private var reviewPanelTop: CGFloat?
    /// Zoom and pan when the current pinch or two-finger pan began.
    @State private var gestureStart: (zoom: Double, pan: CGSize)?
    /// The live pinch; a `GestureState`, so a cancelled pinch clears itself.
    @GestureState private var pinch: PinchState?
    /// The two fingers' translation while panning, and the part of it already folded into `gestureStart`.
    @State private var twoFingerPan: CGSize?
    @State private var panBase: CGSize = .zero

    var body: some View {
        ZStack {
            GeometryReader { geometry in
                stage(size: geometry.size)
            }
            .ignoresSafeArea()

            GeometryReader { available in
                VStack(spacing: 0) {
                    topBar
                    Spacer(minLength: 0)
                    bottomControls(maxScrollHeight: available.size.height * 0.35)
                }
            }
        }
        .background(Color.black.ignoresSafeArea())
        .onAppear { model.onAppear() }
        .onDisappear { model.onDisappear() }
        .sheet(isPresented: $model.showsGuide, onDismiss: { model.dismissGuide() }) {
            ColorCaptureGuideView(onStart: { model.dismissGuide() })
                .preferredColorScheme(.dark)
        }
    }

    // MARK: Stage

    /// The full-screen camera or photo layer with the sample circle.
    private func stage(size: CGSize) -> some View {
        let photoSize = photoSize(in: size)
        // Circles and the sample circle go through the zoomed mapping; `model.mapping` stays at 1x.
        let mapping = model.imageSize.map {
            AspectFillMapping(viewSize: photoSize, imageSize: $0,
                              zoom: model.phase == .review ? model.zoom : 1,
                              pan: model.phase == .review ? model.pan : .zero)
        }
        // Live fills the screen; review lays the photo out in the space above the panel,
        // so the circles are never under it.
        return ZStack(alignment: .top) {
            Color.black
            ZStack {
                Color.black
                if model.phase == .review, let image = model.frozenImage {
                    Image(decorative: image, scale: 1)
                        .resizable()
                        .scaledToFill()
                        .frame(width: photoSize.width, height: photoSize.height)
                        .scaleEffect(model.zoom)
                        .offset(model.pan)
                        .frame(width: photoSize.width, height: photoSize.height)
                        .clipped()
                } else if model.phase != .review {
                    ColorCapturePreview(session: model.previewSession)
                }

                circle(size: photoSize, mapping: mapping)

                if let mapping {
                    CardCircleOverlay(
                        circles: model.phase == .review ? model.circles : model.detectedCircles,
                        mapping: mapping, isEditable: model.phase == .review,
                        onMove: { model.moveCircle($0, to: $1) },
                        onRelabel: { model.relabelCircle($0, as: $1) },
                        onRemove: { model.removeCircle($0) })
                }
            }
            .frame(width: photoSize.width, height: photoSize.height)
            // Zoomed circles and rings must not draw outside the photo; the edge badges sit inside it.
            .clipped()
            // On the photo-sized ancestor, so they work over the circles too; the circles' own drags still win one finger.
            .simultaneousGesture(zoomGesture(photoSize: photoSize))
            .gesture(TwoFingerPan(
                onBegan: { twoFingerPan = .zero; resnapshot() },
                onChanged: { twoFingerPan = $0; applyZoomGesture() },
                onEnded: { panEnded() }))
            .simultaneousGesture(TapGesture(count: 2).onEnded { model.resetZoom() })
            .onChange(of: pinch) { old, new in
                if (old == nil) != (new == nil) { resnapshot() }
                applyZoomGesture()
            }
        }
        .frame(width: size.width, height: size.height)
        .coordinateSpace(name: ColorCaptureStageSpace.name)
        .onAppear { updateMapping(size: size) }
        .onChange(of: size) { _, newSize in updateMapping(size: newSize) }
        .onChange(of: model.imageSize) { _, _ in updateMapping(size: size) }
        .onChange(of: model.phase) { _, _ in updateMapping(size: size) }
        .onChange(of: reviewPanelTop) { _, _ in updateMapping(size: size) }
    }

    /// The area the photo (or preview) occupies: the whole stage, except in review, where it ends at the panel.
    private func photoSize(in size: CGSize) -> CGSize {
        guard model.phase == .review, let top = reviewPanelTop, top > 0 else { return size }
        return CGSize(width: size.width, height: min(max(top, 1), size.height))
    }

    struct PinchState: Equatable {
        var scale: Double
        var anchor: CGPoint
    }

    /// Snapshots zoom and pan when a pinch or pan begins, and again when one ends or is cancelled,
    /// so a gesture that goes on does not snap back.
    private func resnapshot() {
        gestureStart = (model.zoom, model.pan)
        panBase = twoFingerPan ?? .zero
    }

    private func panEnded() {
        if pinch != nil, let start = gestureStart, let move = twoFingerPan {
            // Fold what the pan added into the pinch's start pan, so the pinch goes on from where it is.
            let ratio = start.zoom > 0 ? model.zoom / start.zoom : 1
            gestureStart = (start.zoom, CGSize(width: start.pan.width + (move.width - panBase.width) / ratio,
                                               height: start.pan.height + (move.height - panBase.height) / ratio))
        }
        twoFingerPan = nil
        panBase = .zero
        if pinch == nil { gestureStart = nil }
    }

    /// Pinch zoom about the pinch centre, then the two fingers' pan on top.
    private func zoomGesture(photoSize: CGSize) -> some Gesture {
        MagnifyGesture()
            .updating($pinch) { value, state, _ in
                state = PinchState(
                    scale: value.magnification,
                    anchor: CGPoint(x: value.startAnchor.x * photoSize.width, y: value.startAnchor.y * photoSize.height))
            }
    }

    private func applyZoomGesture() {
        guard let start = gestureStart, pinch != nil || twoFingerPan != nil else { return }
        if let pinch {
            model.pinchZoom(startZoom: start.zoom, startPan: start.pan, scale: pinch.scale, anchor: pinch.anchor)
        } else {
            model.setZoom(start.zoom, pan: start.pan)
        }
        if let move = twoFingerPan {
            model.setZoom(model.zoom, pan: CGSize(width: model.pan.width + move.width - panBase.width,
                                                  height: model.pan.height + move.height - panBase.height))
        }
    }

    private func updateMapping(size: CGSize) {
        let photo = photoSize(in: size)
        guard photo.width > 0, photo.height > 0, let imageSize = model.imageSize else { return }
        model.mapping = AspectFillMapping(viewSize: photo, imageSize: imageSize)
    }

    @ViewBuilder
    private func circle(size: CGSize, mapping: AspectFillMapping?) -> some View {
        let isReview = model.phase == .review
        // The reading's radius is fixed in the image, so the ring grows with the zoom.
        let diameter = 2 * model.circleRadius * size.width * (isReview ? model.zoom : 1)
        let center: CGPoint = {
            if isReview, let mapping { return mapping.viewPoint(fromImage: model.circleCenter) }
            return CGPoint(x: size.width / 2, y: size.height / 2)
        }()
        let hitSize = max(diameter, 44)
        ZStack {
            Circle().stroke(Color.black.opacity(0.5), lineWidth: 4)
            Circle().stroke(Color.white, lineWidth: 2)
        }
        .frame(width: diameter, height: diameter)
        .frame(width: hitSize, height: hitSize)
        .contentShape(Circle())
        .gesture(
            DragGesture(coordinateSpace: .named(ColorCaptureStageSpace.name))
                .updating($isDraggingSample) { _, state, _ in state = true }
                .onChanged { value in
                    guard isReview, let mapping else { return }
                    // The circle keeps its offset from the finger: start center plus translation.
                    let start = dragStartCenter ?? center
                    dragStartCenter = start
                    // Clamped to the photo rect, so the circle cannot be dragged under the panel.
                    let target = CGPoint(
                        x: min(max(start.x + value.translation.width, 0), mapping.viewSize.width),
                        y: min(max(start.y + value.translation.height, 0), mapping.viewSize.height))
                    model.moveCircle(to: mapping.imagePoint(fromView: target))
                }
                .onEnded { _ in dragStartCenter = nil })
        .onChange(of: isDraggingSample) { _, dragging in
            if !dragging { dragStartCenter = nil }
        }
        .position(center)
        .allowsHitTesting(isReview)
    }

    // MARK: Chrome

    private var topBar: some View {
        ZStack {
            HStack {
                chromeButton(systemImage: "xmark", label: "Close", identifier: "colorCapture.close", action: onClose)
                Spacer()
                chromeButton(
                    systemImage: "questionmark", label: "Color capture guide",
                    identifier: "colorCapture.guide") { model.showsGuide = true }
            }
            if model.phase == .live {
                lightPill
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
    }

    private var lightPill: some View {
        let tooDark = model.lightLevel == .tooDark
        let text = tooDark
            ? String(localized: "Too dark – add light", comment: "Color capture: pill over the camera when the scene is too dark for a reliable reading.")
            : String(localized: "Light OK", comment: "Color capture: pill over the camera when the light is good enough.")
        return Label(text, systemImage: tooDark ? "cloud" : "sun.max")
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(tooDark ? Color.statusWarning : Color.white)
            .padding(.horizontal, 12)
            .frame(minHeight: 36)
            .background(.black.opacity(0.55), in: Capsule())
    }

    private func chromeButton(
        systemImage: String, label: LocalizedStringKey, identifier: String, action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.body.weight(.semibold))
                .foregroundStyle(.white)
                .frame(width: 44, height: 44)
                .background(.black.opacity(0.55), in: Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityIdentifier(identifier)
    }

    @ViewBuilder
    private func bottomControls(maxScrollHeight: CGFloat) -> some View {
        if model.phase == .review {
            ColorCaptureReviewView(model: model, maxScrollHeight: maxScrollHeight, onUse: onUse)
                .background(
                    GeometryReader { proxy in
                        Color.clear
                            .onAppear { reviewPanelTop = proxy.frame(in: .global).minY }
                            .onChange(of: proxy.frame(in: .global).minY) { _, newValue in reviewPanelTop = newValue }
                    })
                .onDisappear { reviewPanelTop = nil }
        } else {
            ColorCaptureLiveControls(model: model)
        }
    }
}

// MARK: - ColorCaptureSizeSlider

/// The sample circle's size, shared by live and review.
struct ColorCaptureSizeSlider: View {
    @ObservedObject var model: ColorCaptureModel

    var body: some View {
        HStack(spacing: 12) {
            Text("Size")
                .font(.subheadline)
            Slider(value: $model.circleRadius, in: ColorCaptureModel.radiusRange)
                .accessibilityLabel("Size")
                .accessibilityIdentifier("colorCapture.sizeSlider")
        }
        .frame(minHeight: 44)
    }
}
