//
//  ColorCaptureReviewView.swift
//  SpoolKid
//
//  Purpose: The review half of the color capture screen: the swatch(es) to hold
//  next to the spool, the hex, what was ignored and why, and the Use Color and
//  Retake buttons. The photo and the sample circle are drawn by the screen.
//

//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

import SwiftUI

struct ColorCaptureReviewView: View {
    @ObservedObject var model: ColorCaptureModel
    /// Tallest the scrolling part may grow; Retake and Use Color stay below it.
    let maxScrollHeight: CGFloat
    let onUse: (String) -> Void

    @State private var contentHeight: CGFloat = 0

    var body: some View {
        VStack(spacing: 12) {
            ScrollView {
                content
                    .background(
                        GeometryReader { proxy in
                            Color.clear
                                .onAppear { contentHeight = proxy.size.height }
                                .onChange(of: proxy.size.height) { _, newValue in contentHeight = newValue }
                        })
            }
            .frame(height: contentHeight > 0 ? min(contentHeight, maxScrollHeight) : maxScrollHeight)
            .scrollBounceBehavior(.basedOnSize)

            buttons
        }
        .padding(16)
        .frame(maxWidth: .infinity)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .padding(.horizontal, 8)
        .padding(.bottom, 8)
        .onAppear {
            if let reading = model.reading {
                AccessibilityNotification.Announcement(String(localized: "Color captured, #\(reading.savedHex)", comment: "VoiceOver announcement after a color was captured from the camera. %@ is the color as a hex code.")).post()
            }
        }
    }

    private var content: some View {
        VStack(spacing: 12) {
            Text("Hold this next to the spool")
                .font(.subheadline)
                .foregroundStyle(.secondary)

            swatches

            if let reading = model.reading {
                Text("#" + reading.savedHex)
                    .font(.title3.monospaced().weight(.semibold))
                    .accessibilityLabel("Color \(reading.savedHex)")
                    .accessibilityIdentifier("colorCapture.hex")
                lines(for: reading)
            }

            addChips

            Text("Drag the circle to re-sample")
                .font(.footnote)
                .foregroundStyle(.secondary)

            ColorCaptureSizeSlider(model: model)
        }
    }

    private var buttons: some View {
        HStack(spacing: 12) {
            Button {
                model.retake()
            } label: {
                Text("Retake")
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.bordered)
            .accessibilityIdentifier("colorCapture.retake")

            Button {
                if let reading = model.reading {
                    onUse(reading.savedHex)
                }
            } label: {
                Text("Use Color")
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.borderedProminent)
            .disabled(model.reading == nil)
            .accessibilityIdentifier("colorCapture.useColor")
        }
    }

    // MARK: - Chips

    /// One chip per card patch; a chip is off while its circle is on the photo.
    private var addChips: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) { chipButtons }
            VStack(spacing: 8) { chipButtons }
        }
    }

    @ViewBuilder
    private var chipButtons: some View {
        ForEach([PatchRole.white, .grey, .black], id: \.self) { role in
            Button {
                model.addCircle(role)
            } label: {
                Label(role.displayName, systemImage: "plus")
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.bordered)
            .disabled(model.circles.contains { $0.role == role })
            .accessibilityLabel(role.addAccessibilityLabel)
            .accessibilityIdentifier("colorCapture.addCircle.\(role.rawValue)")
        }
    }

    // MARK: - Swatches

    @ViewBuilder
    private var swatches: some View {
        if let reading = model.reading {
            if !model.circles.isEmpty, let corrected = reading.correctedHex {
                HStack(spacing: 12) {
                    swatch(hex: reading.rawHex, caption: String(localized: "Raw", comment: "Color capture review: caption under the swatch of the color as the camera saw it."), accessibilityName: String(localized: "Raw color", comment: "VoiceOver label of the swatch of the color as the camera saw it."))
                    swatch(hex: corrected, caption: String(localized: "Corrected", comment: "Color capture review: caption under the swatch of the color after correcting it with the grey card."), accessibilityName: String(localized: "Corrected color", comment: "VoiceOver label of the swatch of the color after grey card correction."))
                }
            } else {
                swatch(hex: reading.savedHex, caption: model.circles.isEmpty ? String(localized: "No card used", comment: "Color capture review: caption under the swatch when no grey card was used for correction.") : nil,
                       accessibilityName: capturedColorName)
            }
        } else {
            swatch(hex: nil, caption: nil, accessibilityName: capturedColorName)
        }
    }

    private var capturedColorName: String {
        String(localized: "Captured color", comment: "VoiceOver label of the swatch showing the color captured from the camera.")
    }

    private func swatch(hex: String?, caption: String?, accessibilityName: String) -> some View {
        VStack(spacing: 4) {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(hex.flatMap { Color(hex: $0) } ?? Color.swatchFallback)
                .frame(height: 64)
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .stroke(Color.swatchBorder, lineWidth: 1))
            if let caption {
                Text(caption)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(hex.map { String(localized: "\(accessibilityName) #\($0)", comment: "VoiceOver label of a color swatch. First %@ is the swatch name such as Raw color, second %@ is the color as a hex code.") } ?? accessibilityName)
    }

    // MARK: - Notes

    @ViewBuilder
    private func lines(for reading: ColorCaptureReading) -> some View {
        VStack(spacing: 4) {
            let percent = Int((reading.ignoredFraction * 100).rounded())
            if percent >= 1 {
                Text("\(percent.formatted(.percent)) ignored (glare and shadows)", comment: "Camera color capture review: share of the sampled area left out because of glare or shadow. %@ is the percentage, already formatted, such as 12%.")
            }
            if reading.ignoredFraction > 0.5 {
                Text("Most of the circle was ignored — tilt the spool or move the light.")
            }
            if reading.usedFallback {
                Text("Too bright — the reading may be too light; move away from the light or tilt the spool.")
            }
            ForEach(Array(reading.notes.enumerated()), id: \.offset) { _, note in
                Text(note.message)
            }
        }
        .font(.footnote)
        .foregroundStyle(.secondary)
        .multilineTextAlignment(.center)
    }
}

private extension ColorCaptureReading.Note {
    var message: String {
        switch self {
        case .circleCoversSample: String(localized: "A card circle overlaps the sample circle, so it wasn't used.", comment: "Color capture review note: a card circle overlaps the sampled circle, so that card circle was not used.")
        case .circleNotOnCard(.white): String(localized: "Move the white circle fully onto the white card.", comment: "Color capture review note: the white card circle straddles a card edge or lies on something colored, so it was not used. Tells the user how to fix it.")
        case .circleNotOnCard(.grey): String(localized: "Move the grey circle fully onto the grey card.", comment: "Color capture review note: the grey card circle straddles a card edge or lies on something colored, so it was not used. Tells the user how to fix it.")
        case .circleNotOnCard(.black): String(localized: "Move the black circle fully onto the black card.", comment: "Color capture review note: the black card circle straddles a card edge or lies on something colored, so it was not used. Tells the user how to fix it.")
        case .patchClipped: String(localized: "Part of the card is too bright to use.", comment: "Color capture review note: part of the grey card is overexposed.")
        case .patchTooDark: String(localized: "Part of the card is too dark to use.", comment: "Color capture review note: part of the grey card is underexposed.")
        case .labelsOutOfOrder: String(localized: "The circle labels don't match their brightness.", comment: "Color capture review note: the black, grey and white card circles are not darkest to brightest in that order.")
        }
    }
}
