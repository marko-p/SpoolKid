//
//  SpoolmanConnectGuideView.swift
//  SpoolKid
//
//  Purpose: How to set up Spoolman Connect in Prusa Connect Local so a
//  Prusa printer can take spool assignments: three steps, the one that
//  applies now marked, a button to Prusa Connect's Extensions page and
//  Check Again. Also the Printer tab's reminder card that opens it.
//

//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

import SwiftUI

struct SpoolmanConnectGuideView: View {
    /// What stands in the way now; nil once Spoolman Connect is ready.
    let problem: SpoolmanConnectSetup?
    /// The Prusa Connect Local address the printer was added from.
    let prusaConnectAddress: String
    let checkAgain: () async -> Void

    @EnvironmentObject private var store: SpoolDataStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var isChecking = false

    private var serverAddress: String? { SpoolmanConnectSetup.serverAddress(connectionTarget: store.connectionTarget) }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    if problem == nil {
                        Label {
                            Text("Spoolman Connect is ready.", comment: "Spoolman Connect setup guide: shown once the extension works and spools can be assigned.")
                        } icon: {
                            Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                        }
                    } else {
                        Text("SpoolKid keeps a Prusa printer's spool assignments in Spoolman Connect, an extension for Prusa Connect Local.",
                             comment: "Spoolman Connect setup guide: opening sentence. Spoolman Connect and Prusa Connect Local are product names; keep them.")
                    }
                }
                Section {
                    ForEach(SpoolmanConnectSetup.Step.allCases, id: \.self) { step in
                        stepRow(step)
                    }
                }
                Section {
                    if let url = SpoolmanConnectSetup.extensionsURL(prusaConnect: prusaConnectAddress) {
                        Button {
                            openURL(url)
                        } label: {
                            Label {
                                Text("Open Prusa Connect", comment: "Spoolman Connect setup guide: button that opens Prusa Connect Local's Extensions page in the browser. Prusa Connect is a product name.")
                            } icon: {
                                Image(systemName: "safari")
                            }
                        }
                    }
                    Button {
                        Task {
                            isChecking = true
                            await checkAgain()
                            isChecking = false
                        }
                    } label: {
                        if isChecking {
                            HStack { ProgressView(); Text("Checking…", comment: "Spoolman Connect setup guide: the Check Again button while Prusa Connect is read.") }
                        } else {
                            Label {
                                Text("Check Again", comment: "Spoolman Connect setup guide: button that reads Prusa Connect again to see whether the extension is set up now.")
                            } icon: {
                                Image(systemName: "arrow.clockwise")
                            }
                        }
                    }
                    .disabled(isChecking)
                }
            }
            .navigationTitle(Text("Set Up Spoolman Connect", comment: "Title of the Spoolman Connect setup guide. Spoolman Connect is a product name."))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }

    private func stepRow(_ step: SpoolmanConnectSetup.Step) -> some View {
        let current = problem?.step
        let isDone = current.map { step.rawValue < $0.rawValue } ?? true
        let isCurrent = step == current
        return HStack(alignment: .top, spacing: 12) {
            ZStack {
                Circle().fill(isCurrent ? Color.accentColor : Color(.tertiarySystemFill))
                if isDone {
                    Image(systemName: "checkmark").font(.footnote.weight(.bold)).foregroundStyle(.green)
                } else {
                    Text(verbatim: "\(step.rawValue)").font(.footnote.weight(.bold))
                        .foregroundStyle(isCurrent ? Color.white : Color.secondary)
                }
            }
            .frame(width: 28, height: 28)
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(title(step)).font(.headline)
                Text(detail(step)).font(.subheadline).foregroundStyle(.secondary)
                if step == .connect, let serverAddress {
                    Text("SpoolKid uses \(serverAddress)",
                         comment: "Spoolman Connect setup guide, step 2: the server address SpoolKid reads spools from, for Spoolman Connect's Spoolman address. The placeholder is the address.")
                        .font(.subheadline.monospaced())
                        .textSelection(.enabled)
                }
                if isCurrent, let problem {
                    Text(problem.reason).font(.subheadline.weight(.semibold)).foregroundStyle(.orange)
                }
            }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }

    private func title(_ step: SpoolmanConnectSetup.Step) -> String {
        switch step {
        case .install:
            String(localized: "Install Spoolman Connect", comment: "Spoolman Connect setup guide, step 1 title. Spoolman Connect is a product name.")
        case .connect:
            String(localized: "Connect It to Your Spoolman", comment: "Spoolman Connect setup guide, step 2 title: point the extension at the Spoolman SpoolKid uses.")
        case .printer:
            String(localized: "Bring the Printer Online", comment: "Spoolman Connect setup guide, step 3 title: the printer must be connected to Prusa Connect for the extension to list it.")
        }
    }

    private func detail(_ step: SpoolmanConnectSetup.Step) -> String {
        switch step {
        case .install:
            String(localized: "In Prusa Connect, open Settings → Extensions, turn on Show community extensions, then install Spoolman Connect. Only an organization administrator can install extensions.",
                   comment: "Spoolman Connect setup guide, step 1. Settings → Extensions and Show community extensions are Prusa Connect Local's own menu path and switch: keep them as Prusa Connect shows them, in English.")
        case .connect:
            String(localized: "Turn Spoolman Connect on and set its Spoolman address to the one SpoolKid uses.",
                   comment: "Spoolman Connect setup guide, step 2: the extension's settings in Prusa Connect.")
        case .printer:
            String(localized: "Spoolman Connect lists the printers connected to Prusa Connect. Turn the printer on, then check again.",
                   comment: "Spoolman Connect setup guide, step 3.")
        }
    }
}

/// The Printer tab's reminder while Spoolman Connect stands in Assign's way.
struct SpoolmanConnectReminderCard: View {
    let problem: SpoolmanConnectSetup
    let showGuide: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label {
                Text("Set Up Spoolman Connect", comment: "Prusa Printer tab: title of the reminder card shown while Spoolman Connect is missing or not set up. Spoolman Connect is a product name.")
                    .font(.headline)
            } icon: {
                Image(systemName: "puzzlepiece.extension").foregroundStyle(.orange)
            }
            Text(problem.reason).font(.subheadline).foregroundStyle(.secondary)
            Button(action: showGuide) {
                Text("How to Set Up", comment: "Button that opens the Spoolman Connect setup guide.")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .accessibilityIdentifier("spoolmanConnectHowTo")
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}
