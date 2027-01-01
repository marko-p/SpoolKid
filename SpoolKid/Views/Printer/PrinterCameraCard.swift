//
//  PrinterCameraCard.swift
//  SpoolKid
//
//  Purpose: The Printer tab's camera card: a folding card with the chosen
//  camera's or screen's picture, a picker on the right of its header, and a
//  fullscreen view (pinch out, or the expand button; pinch in or Close
//  leaves): in portrait every source stacked, in landscape the chosen one,
//  swiped or picked. Over the printer's screen, touches reach the printer.
//  multiACE's panel is a web page, shown and touched as one.
//  Pictures come only while shown and the app is active.
//

//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

import SwiftUI

/// Where a camera card's pictures come from, when not the U1 service: a
/// Prusa printer's cameras through Prusa Connect.
struct CameraCardSource {
    let isOnline: Bool
    let cameras: [PrinterCamera]
    let feed: (PrinterCamera) -> CameraFeed
    let show: ([PrinterCamera]) -> Void
}

struct PrinterCameraCard: View {
    /// Nil: the U1 service in the environment.
    var source: CameraCardSource? = nil
    @EnvironmentObject private var printer: PrinterService
    @EnvironmentObject private var registry: PrinterRegistry
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage(AppConfig.printerCameraOpenKey) private var isOpen = false
    @State private var isFullscreen = false
    @State private var isOnScreen = false
    /// What the fullscreen view shows; empty until it says.
    @State private var fullscreenShown: [PrinterCamera] = []

    private var isOnline: Bool { source?.isOnline ?? (printer.connection == .online) }
    private var cameras: [PrinterCamera] { source?.cameras ?? printer.cameras }
    private func feed(_ camera: PrinterCamera) -> CameraFeed { source?.feed(camera) ?? printer.cameraFeed(for: camera) }
    private func show(_ shown: [PrinterCamera]) {
        if let source { source.show(shown) } else { printer.showCameras(shown) }
    }

    private var camera: PrinterCamera? {
        PrinterCamera.chosen(registry.selected?.cameraID, from: cameras)
    }

    /// A page's address with the printer's sign-in; nil while not connected.
    private func pageRequest(_ path: String) -> URLRequest? {
        source == nil && isOnline ? printer.cameraRequest(path) : nil
    }

    /// The sources to feed now; the rest stop.
    private var polled: [PrinterCamera] {
        PrinterCamera.withPictures(watched)
    }

    private var watched: [PrinterCamera] {
        guard isOnline, scenePhase == .active, let camera else { return [] }
        if isFullscreen { return fullscreenShown.isEmpty ? [camera] : fullscreenShown }
        return isOpen && isOnScreen ? [camera] : []
    }

    /// The printer's chosen source, kept per printer.
    private var choice: Binding<String> {
        Binding(
            get: { camera?.id ?? "" },
            set: { id in
                guard let selected = registry.selected else { return }
                registry.setCamera(selected.id, cameraID: id)
            }
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            header
            if isOpen, let camera {
                CameraSourceView(
                    camera: camera, isFullscreen: false, isShown: isOnScreen && !isFullscreen,
                    feed: feed, pageRequest: pageRequest
                ) { isFullscreen = true }
                    .disabled(!isOnline)
            }
        }
        .padding(12)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .opacity(isOnline ? 1 : 0.5)
        .onAppear { isOnScreen = true }
        .onDisappear { isOnScreen = false }
        .onChange(of: polled, initial: true) { _, shown in show(shown) }
        .fullScreenCover(isPresented: $isFullscreen, onDismiss: { fullscreenShown = [] }) {
            CameraFullscreen(
                cameras: cameras, choice: choice, shown: $fullscreenShown,
                feed: { feed($0) }, pageRequest: { pageRequest($0) }
            ) {
                // Back to portrait first, so the tab is never laid out sideways.
                OrientationLock.allowLandscape(false)
                isFullscreen = false
            }
        }
    }

    private var header: some View {
        HStack(spacing: 8) {
            Button {
                withAnimation(.snappy) { isOpen.toggle() }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "chevron.right")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .rotationEffect(.degrees(isOpen ? 90 : 0))
                        .frame(width: 16)
                    // Never wrapped: the picker has layout priority, and a
                    // wrappable title would yield it all but one letter's width.
                    Text(PrinterCardKind.camera.title)
                        .font(.headline)
                        .fixedSize()
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(isOpen
                ? Text("Expanded", comment: "VoiceOver value of the camera card on the Printer tab: the card shows the picture.")
                : Text("Collapsed", comment: "VoiceOver value of the camera card on the Printer tab: the card shows only its title."))
            .accessibilityAddTraits(.isToggle)
            Spacer(minLength: 0)
            picker
        }
    }

    /// The camera choice; with one picture there is nothing to choose, so its name alone.
    @ViewBuilder
    private var picker: some View {
        if cameras.count > 1, registry.selected != nil {
            CameraSourcePicker(cameras: cameras, choice: choice)
                .layoutPriority(1)
        } else if let camera {
            Text(camera.name)
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
    }
}

/// One source: a picture, or a page.
private struct CameraSourceView: View {
    let camera: PrinterCamera
    let isFullscreen: Bool
    /// False while covered or off screen, where a page would go on loading.
    let isShown: Bool
    let feed: (PrinterCamera) -> CameraFeed
    let pageRequest: (String) -> URLRequest?
    let toggleFullscreen: () -> Void

    var body: some View {
        if case .page(let path) = camera.kind {
            PrinterPageView(
                request: isShown ? pageRequest(path) : nil, name: camera.name,
                isFullscreen: isFullscreen, toggleFullscreen: toggleFullscreen
            )
            .id(camera.id)
        } else {
            CameraPicture(feed: feed(camera), camera: camera, isFullscreen: isFullscreen, toggleFullscreen: toggleFullscreen)
        }
    }
}

/// The picture with its status line; over the printer's screen it takes touches.
private struct CameraPicture: View {
    @ObservedObject var feed: CameraFeed
    let camera: PrinterCamera
    let isFullscreen: Bool
    /// The expand button, or a pinch toward the other mode.
    let toggleFullscreen: () -> Void

    /// Until the first picture: 16:9 for a camera, the U1 screen's 3:2.
    private var placeholderRatio: CGFloat { camera.kind == .screen ? 3 / 2 : 16 / 9 }

    /// A picture older than this says how old it is (the stock camera stalls).
    private static let staleAfter: TimeInterval = 5

    var body: some View {
        VStack(spacing: 6) {
            picture
                .clipShape(RoundedRectangle(cornerRadius: isFullscreen ? 0 : 10, style: .continuous))
            // Under the picture, never over it: on the screen it would hide
            // the printer's own buttons (its Stop sits in that corner).
            HStack(spacing: 8) {
                statusLine
                if !isFullscreen {
                    Spacer(minLength: 0)
                    CameraExpandButton(action: toggleFullscreen)
                }
            }
        }
    }

    @ViewBuilder
    private var picture: some View {
        if let image = feed.image {
            Image(uiImage: image)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .overlay {
                    CameraTouchSurface(
                        forwardsTouches: camera.kind == .screen,
                        onTouch: { touch, size in send(touch, surface: size, image: image) },
                        onPinch: { scale in
                            if CameraPinch.toggles(scale: scale, isFullscreen: isFullscreen) { toggleFullscreen() }
                        }
                    )
                }
                .accessibilityElement()
                .accessibilityLabel(camera.name)
                .accessibilityAddTraits(.isImage)
        } else {
            Color.black.opacity(isFullscreen ? 0 : 0.85)
                .aspectRatio(placeholderRatio, contentMode: .fit)
                .overlay {
                    if feed.failing {
                        Image(systemName: "video.slash").font(.title).foregroundStyle(.white.opacity(0.7))
                    } else {
                        ProgressView().tint(.white)
                    }
                }
        }
    }

    @ViewBuilder
    private var statusLine: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            if let text = status(now: context.date) {
                Text(text)
                    .font(.footnote)
                    .foregroundStyle(isFullscreen ? Color.white.opacity(0.8) : Color.secondary)
                    .multilineTextAlignment(isFullscreen ? .center : .leading)
                    .frame(maxWidth: isFullscreen ? .infinity : nil)
            }
        }
    }

    private func status(now: Date) -> String? {
        if feed.failing {
            return String(localized: "Can't load the picture from the printer.", comment: "Printer tab camera card: several tries in a row got no picture.")
        }
        if feed.touchFailed {
            return String(localized: "The printer did not take the last touch.", comment: "Printer tab camera card over the printer's screen: a tap or drag was not accepted.")
        }
        guard camera.kind == .camera, let changed = feed.changedAt, now.timeIntervalSince(changed) >= Self.staleAfter else { return nil }
        let age = Duration.seconds(now.timeIntervalSince(changed)).formatted(.units(allowed: [.hours, .minutes, .seconds], width: .abbreviated, maximumUnitCount: 1))
        return String(localized: "Picture from \(age) ago", comment: "Printer tab camera card: the picture has not changed for a while. The placeholder is a short duration such as 12s or 3min.")
    }

    private func send(_ touch: ScreenTouchRouter.Touch, surface: CGSize, image: UIImage) {
        let pixels = CGSize(width: image.size.width * image.scale, height: image.size.height * image.scale)
        let pixel = ScreenTouchRouter.pixel(touch.point, surface: surface, image: pixels)
        feed.touch(touch.action, x: pixel.x, y: pixel.y)
    }
}

/// Full Screen, under a source's picture or page.
struct CameraExpandButton: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "arrow.up.left.and.arrow.down.right")
                .font(.body.weight(.semibold))
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text("Full Screen", comment: "VoiceOver label of the button on the Printer tab's camera picture that shows it full screen."))
    }
}

/// The source picker: segments, one per source (owner, 2026-12-08: the
/// menu flickered while open, its rows fading 2–3 times a second as the
/// Printer tab updated live). Where the names do not fit, the menu.
private struct CameraSourcePicker: View {
    let cameras: [PrinterCamera]
    let choice: Binding<String>

    private var name: String { cameras.first { $0.id == choice.wrappedValue }?.name ?? "" }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            Picker(selection: choice) {
                ForEach(cameras) { option in
                    Text(option.name).tag(option.id)
                }
            } label: {
                label
            }
            .pickerStyle(.segmented)
            .controlSize(.large)
            .fixedSize()
            menu
        }
    }

    private var menu: some View {
        Menu {
            Picker(selection: choice) {
                ForEach(cameras) { option in
                    Label(option.name, systemImage: option.kind == .camera ? "video" : "rectangle.and.hand.point.up.left")
                        .tag(option.id)
                }
            } label: {
                EmptyView()
            }
        } label: {
            HStack(spacing: 4) {
                Text(name)
                Image(systemName: "chevron.up.chevron.down").font(.caption)
            }
            .font(.subheadline)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .accessibilityLabel(label)
        .accessibilityValue(name)
    }

    private var label: Text {
        Text("Camera", comment: "VoiceOver label of the camera card's picker, which chooses the camera or the printer's screen.")
    }
}

/// The pictures filling the screen (owner, 2026-12-08): in portrait every
/// source, stacked; turned sideways, the chosen one, and a swipe or the
/// picker changes it (on the screen a swipe is the printer's, so the picker
/// is the way off it). Pinch in or Close leaves.
private struct CameraFullscreen: View {
    let cameras: [PrinterCamera]
    let choice: Binding<String>
    /// Set to what is on screen, so only those get pictures.
    @Binding var shown: [PrinterCamera]
    let feed: (PrinterCamera) -> CameraFeed
    let pageRequest: (String) -> URLRequest?
    let close: () -> Void

    private var current: PrinterCamera? { PrinterCamera.chosen(choice.wrappedValue, from: cameras) }

    var body: some View {
        GeometryReader { geometry in
            let isLandscape = geometry.size.width > geometry.size.height
            ZStack(alignment: .topTrailing) {
                Color.black.ignoresSafeArea()
                if isLandscape { pages } else { stack }
                controls(picker: isLandscape && cameras.count > 1)
            }
            .onChange(of: isLandscape ? current.map { [$0] } ?? [] : cameras, initial: true) { _, onScreen in
                shown = onScreen
            }
        }
        .environment(\.colorScheme, .dark)
        .statusBarHidden()
        .onAppear { OrientationLock.allowLandscape(true) }
        .onDisappear { OrientationLock.allowLandscape(false) }
    }

    private func fullscreenSource(_ camera: PrinterCamera) -> some View {
        CameraSourceView(
            camera: camera, isFullscreen: true, isShown: true,
            feed: feed, pageRequest: pageRequest, toggleFullscreen: close
        )
    }

    /// Portrait: every source, the printer's order, under the Close button.
    private var stack: some View {
        VStack(spacing: 12) {
            ForEach(cameras) { camera in
                fullscreenSource(camera)
            }
        }
        .padding(.top, 60)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// Landscape: one source a page.
    private var pages: some View {
        TabView(selection: Binding(get: { current?.id ?? "" }, set: { choice.wrappedValue = $0 })) {
            ForEach(cameras) { camera in
                fullscreenSource(camera)
                    // A page has its own buttons at the top, under the picker.
                    .padding(.top, PrinterCamera.withPictures([camera]).isEmpty ? 64 : 0)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .tag(camera.id)
            }
        }
        .tabViewStyle(.page(indexDisplayMode: .never))
    }

    private func controls(picker: Bool) -> some View {
        HStack(spacing: 12) {
            if picker {
                CameraSourcePicker(cameras: cameras, choice: choice)
                    .padding(4)
                    .background(.ultraThinMaterial, in: Capsule())
            }
            Button(action: close) {
                Image(systemName: "xmark")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(.white)
                    .frame(width: 44, height: 44)
                    .background(.ultraThinMaterial, in: Circle())
            }
            .accessibilityLabel(Text("Close", comment: "VoiceOver label of the button that leaves the full-screen camera picture on the Printer tab."))
        }
        .padding()
    }
}
