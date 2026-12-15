//
//  ColorCaptureGuideView.swift
//  SpoolKid
//
//  Purpose: The color capture guide: four swipeable pages on light, framing,
//  the optional grey card and comparing the result, ending in Start. Presented
//  as a sheet over the camera, the first time and from the ? button.
//

//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

import SwiftUI

struct ColorCaptureGuideView: View {
    let onStart: () -> Void

    @State private var page = 0

    private struct Section {
        let heading: String?
        let bullets: [String]
    }

    private struct Page {
        let title: String
        let note: String?
        let sections: [Section]
    }

    private static let pages: [Page] = [
        Page(title: String(localized: "Use good, even light", comment: "Color capture guide, page 1: page title."), note: nil, sections: [
            Section(heading: String(localized: "Good", comment: "Color capture guide, page 1: heading of a list of good or bad lighting."), bullets: [
                String(localized: "Daylight from a window, but not direct sun", comment: "Color capture guide, page 1: bullet point under the heading Good."),
                String(localized: "A daylight LED (5000–6500 K), ideally labelled CRI 90+ or 95+", comment: "Color capture guide, page 1: bullet point under the heading Good.")
            ]),
            Section(heading: String(localized: "Bad", comment: "Color capture guide, page 1: heading of a list of good or bad lighting."), bullets: [
                String(localized: "Warm yellow bulbs", comment: "Color capture guide, page 1: bullet point under the heading Bad."),
                String(localized: "Colored or RGB lights", comment: "Color capture guide, page 1: bullet point under the heading Bad."),
                String(localized: "Mixing daylight and lamp light", comment: "Color capture guide, page 1: bullet point under the heading Bad."),
                String(localized: "The phone's flash or torch (it adds glare and hot spots)", comment: "Color capture guide, page 1: bullet point under the heading Bad.")
            ])
        ]),
        Page(title: String(localized: "Fill the circle with filament", comment: "Color capture guide, page 2: page title."), note: nil, sections: [
            Section(heading: nil, bullets: [
                String(localized: "Aim at the wound filament on the spool, not a single loose strand", comment: "Color capture guide, page 2: bullet point."),
                String(localized: "Hold the phone 10–20 cm away", comment: "Color capture guide, page 2: bullet point."),
                String(localized: "Tilt slightly so no bright reflection sits in the circle", comment: "Color capture guide, page 2: bullet point."),
                String(localized: "Keep the phone's shadow off the spool", comment: "Color capture guide, page 2: bullet point."),
                String(localized: "Shrink the circle if it reaches the spool's rim", comment: "Color capture guide, page 2: bullet point.")
            ])
        ]),
        Page(title: String(localized: "A grey card makes it more accurate", comment: "Color capture guide, page 3: page title."), note: String(localized: "Optional", comment: "Color capture guide, page 3: small note under the title, meaning the grey card is optional."), sections: [
            Section(heading: nil, bullets: [
                String(localized: "Put a grey card (white / grey / black) right next to the spool, in the same light", comment: "Color capture guide, page 3: bullet point."),
                String(localized: "SpoolKid marks each card with a circle; drag, add or remove them after the photo", comment: "Color capture guide, page 3: bullet point."),
                String(localized: "DIY: plain matte white paper works for white; home-printed grey often isn't truly neutral (ink casts, paper brighteners)", comment: "Color capture guide, page 3: bullet point."),
                String(localized: "No card? You still get a reading, without the correction.", comment: "Color capture guide, page 3: bullet point.")
            ])
        ]),
        Page(title: String(localized: "Compare, then save", comment: "Color capture guide, page 4: page title."), note: nil, sections: [
            Section(heading: nil, bullets: [
                String(localized: "On the review screen, hold the phone next to the spool and compare", comment: "Color capture guide, page 4: bullet point."),
                String(localized: "Not close? Retake, or fine-tune by hand afterwards", comment: "Color capture guide, page 4: bullet point."),
                String(localized: "Silk, glitter, translucent and dual-color filaments are hard to capture; expect to fine-tune", comment: "Color capture guide, page 4: bullet point."),
                String(localized: "Screens show colors differently; a printer's display may not match the phone", comment: "Color capture guide, page 4: bullet point.")
            ])
        ])
    ]

    var body: some View {
        VStack(spacing: 0) {
            TabView(selection: $page) {
                ForEach(Array(Self.pages.enumerated()), id: \.offset) { index, content in
                    pageView(content)
                        .tag(index)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .always))
            .indexViewStyle(.page(backgroundDisplayMode: .always))

            if page == Self.pages.count - 1 {
                Button(action: onStart) {
                    Text("Start")
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.borderedProminent)
                .padding(.horizontal)
                .padding(.bottom)
                .accessibilityIdentifier("colorCapture.guideStart")
            }
        }
    }

    private func pageView(_ content: Page) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(content.title)
                        .font(.title2.bold())
                    if let note = content.note {
                        Text(note)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }
                ForEach(Array(content.sections.enumerated()), id: \.offset) { _, section in
                    VStack(alignment: .leading, spacing: 8) {
                        if let heading = section.heading {
                            Text(heading)
                                .font(.headline)
                        }
                        ForEach(section.bullets, id: \.self) { bullet in
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                Text(verbatim: "•")
                                Text(bullet)
                            }
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 24)
            .padding(.top, 32)
            .padding(.bottom, 56)
        }
    }
}
