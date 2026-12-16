//
//  SettingsView.swift
//  SpoolKid
//
//  Purpose: Settings — the active backend's row (the same one that tops the
//  Library tab), app-wide preferences (tag writing, deleting, the Bluetooth
//  scale, release notes, the welcome guide), then an About section with the app's
//  identity, storage notes, links and support.
//

//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

import SwiftUI
import TipKit

struct SettingsView: View {
    @Environment(\.libraryDetail) private var libraryDetail
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var store: SpoolDataStore
    @EnvironmentObject private var changelog: ChangelogService
    @EnvironmentObject private var scale: BLEScaleService
    @AppStorage(AppConfig.changelogAutoShowKey) private var changelogAutoShow: Bool = true
    @AppStorage(AppConfig.hasCompletedWelcomeKey) private var hasCompletedWelcome: Bool = true
    @AppStorage(AppConfig.nfcTagFormatKey) private var nfcTagFormat: String = TagFormat.openSpool.rawValue
    @AppStorage(AppConfig.recentTagsKeepFormatKey) private var recentTagsKeepFormat: Bool = true
    @AppStorage(AppConfig.writeOpacityToTagsKey) private var writeOpacityToTags: Bool = true
    @EnvironmentObject private var printers: PrinterRegistry
    @AppStorage(AppConfig.printerKindKey) private var printerKindRaw = PrinterKind.snapmakerU1.rawValue
    @AppStorage(AppConfig.bamBuddyURLKey) private var bamBuddyAddress = ""
    @AppStorage(AppConfig.bamBuddyPrinterNameKey) private var bamBuddyPrinterName = ""
    @AppStorage(AppConfig.confirmBeforeDeleteKey) private var confirmBeforeDelete: Bool = true
    @AppStorage(AppConfig.selectTextOnFocusKey) private var selectTextOnFocus: Bool = true
    @AppStorage(AppConfig.colorMapIslandBaseDiameterKey) private var colorMapIslandBaseDiameter: Double = 12

    private var printerKind: PrinterKind { PrinterKind(rawValue: printerKindRaw) ?? .snapmakerU1 }

    private var appVersion: String {
        Bundle.main.appVersion ?? "—"
    }

    private var buildNumber: String {
        Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "—"
    }

    /// One printer: its name; several: how many; none: "Not set up". With
    /// BamBuddy, the printer chosen there.
    private var printerRowValue: String {
        if printerKind == .bambuddy {
            guard BamBuddyService.isConfigured(address: bamBuddyAddress) else {
                return String(localized: "Not set up", comment: "Settings row value when no printer has been set up yet.")
            }
            return bamBuddyPrinterName.isEmpty ? "BamBuddy" : bamBuddyPrinterName
        }
        return switch printers.printers.count {
        case 0: String(localized: "Not set up", comment: "Settings row value when no printer has been set up yet.")
        case 1: printers.printers[0].name
        case let count: String(localized: "\(count) printers", comment: "Settings row value when several printers are saved. %lld is how many; the catalog has plural forms.")
        }
    }

    var body: some View {
        Form {
            // Shown whatever the connection state, unlike the Library tab's
            // copy: a backend that cannot connect is when this row is needed.
            Section {
                BackendConnectionRow()
            } header: {
                Text("Library")
            }

            // The printer is set up here or in the welcome guide; the Printer
            // tab appears once it is. Snapmaker U1 or BamBuddy, one at a time
            // (issue #1).
            Section {
                Picker(selection: $printerKindRaw) {
                    ForEach(PrinterKind.allCases, id: \.self) { kind in
                        Text(verbatim: kind.displayName).tag(kind.rawValue)
                    }
                } label: {
                    Text("Printer Type", comment: "Settings picker choosing between the Snapmaker U1 and BamBuddy (Bambu Lab) printer integrations.")
                }
                .accessibilityIdentifier("settings.printerKind")

                NavigationLink {
                    switch printerKind {
                    // The list shows its own empty state, so removing the last printer does not flip this row to the Add form.
                    case .snapmakerU1: PrintersListView()
                    case .bambuddy: BamBuddySettingsView()
                    }
                } label: {
                    HStack {
                        Label { Text(verbatim: printerKind.displayName) } icon: { Image(systemName: "printer") }
                        Spacer()
                        Text(printerRowValue)
                            .foregroundStyle(.secondary)
                    }
                }
            } header: {
                Text("Printer")
            } footer: {
                switch printerKind {
                case .snapmakerU1:
                    Text("Connect your Snapmaker U1 to see what each toolhead holds in the Printer tab.")
                case .bambuddy:
                    Text("Connect BamBuddy to see your Bambu printer's AMS slots in the Printer tab and mount spools by scanning a spool and then a slot tag.", comment: "Settings footer for the BamBuddy printer type.")
                }
            }

            // Tag Writing
            Section {
                Picker("Write Format", selection: $nfcTagFormat) {
                    ForEach(TagFormat.allCases) { format in
                        Text(format.displayName).tag(format.rawValue)
                    }
                }
                Toggle("Open Recent Tags in Their Format", isOn: $recentTagsKeepFormat)
                Toggle("Write Opacity to Tags", isOn: $writeOpacityToTags)
            } header: {
                Text("Tag Writing")
            } footer: {
                Text("Choose the NFC tag format for writing. Reading auto-detects the format. Open Recent Tags in Their Format opens a Recent Tag in the format it was written in instead of this one. Write Opacity to Tags works out a translucent filament's opacity from its TD, on formats that carry it.")
            }

            // Management
            Section {
                Toggle("Confirm Before Deleting", isOn: $confirmBeforeDelete)
                Toggle("Select Field Text on Tap", isOn: $selectTextOnFocus)
                Stepper(value: $colorMapIslandBaseDiameter, in: ColorFilterService.islandBaseDiameterBounds, step: 1) {
                    HStack {
                        Text("Color Map Dot Size")
                        Spacer()
                        Text("\(Int(colorMapIslandBaseDiameter)) pt", comment: "Settings: current color map dot size. %lld is the size in points; pt is the typographic point unit.")
                            .foregroundStyle(.secondary)
                    }
                }
            } header: {
                Text("Management")
            } footer: {
                Text("Select Field Text on Tap selects a form field's value when you tap it, so typing replaces it. Dot size is for inventory colors on the color filter map (Manage Spools).")
            }

            // Weighing
            Section {
                NavigationLink {
                    ScaleSetupView()
                } label: {
                    HStack {
                        Label("Bluetooth Scale", systemImage: "scalemass")
                        Spacer()
                        Text(scale.paired?.name ?? String(localized: "Not set up", comment: "Settings row value when no Bluetooth scale has been paired yet."))
                            .foregroundStyle(.secondary)
                    }
                }
            } header: {
                Text("Weighing")
            } footer: {
                Text("Set your scale up once. Weigh Spools and every spool's Measured Weight then take the number straight off the pan.")
            }

            Section {
                Button(action: openAppSettings) {
                    HStack {
                        Label("iOS Settings App", systemImage: "iphone")
                        Spacer()
                        Image(systemName: "arrow.up.forward.app")
                            .foregroundColor(.secondary)
                    }
                }
            } footer: {
                Text("Reset All Data on Next Launch, Help Improve SpoolKid, and Recent Tags to Remember are configured in the iOS Settings app.", comment: "Settings: section footer. Names three rows of the iOS Settings app page; the quoted names must match the Settings.bundle row titles (Root.strings) exactly.")
            }

            Section {
                NavigationLink {
                    WhatsNewView(entries: changelog.entries, presentation: .history)
                } label: {
                    Label("What's New", systemImage: "sparkles")
                }
                Toggle("Show After Each Update", isOn: $changelogAutoShow)
            } header: {
                Text("Release Notes")
            } footer: {
                Text("Release notes appear once after each update. This row stays here either way.")
            }

            Section {
                Button(action: restartWelcomeGuide) {
                    Label("Restart Welcome Guide", systemImage: "arrow.counterclockwise")
                }
            } header: {
                Text("App Guide")
            } footer: {
                Text("Show the welcome guide again and reset all contextual tips.")
            }

            // App identity
            Section {
                VStack(spacing: 12) {
                    Image("SpoolKidLogo")
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .frame(width: 80, height: 80)
                        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))

                    Text(verbatim: "SpoolKid")
                        .font(.title2.bold())

                    Text("Version \(appVersion) (\(buildNumber))", comment: "Settings About section. First %@ is the app version such as 0.31, second %@ is the build number.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
                .listRowBackground(Color.clear)
            } header: {
                Text("About")
            }

            if store.capabilities.isOnDeviceStorage {
                Section {
                    VStack(alignment: .leading, spacing: 10) {
                        Text(LocalModeCopy.storageExplanation)
                        Text(LocalModeCopy.capSummary)
                        Text(LocalModeCopy.notAReplacement)
                        Text(LocalModeCopy.dataLossDisclaimer)
                    }
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 4)
                } header: {
                    Text("How your Library is stored")
                }
            }

            // Language
            Section {
                Button(action: openAppSettings) {
                    HStack {
                        Label {
                            Text("Language", comment: "Settings row label. Tapping opens the iOS Settings app, where the app's language is chosen.")
                        } icon: {
                            Image(systemName: "globe")
                        }
                        Spacer()
                        Text(verbatim: AppLanguage.displayName(for: AppLanguage.current()))
                            .foregroundColor(.secondary)
                    }
                }
            } footer: {
                Text("iOS restarts SpoolKid in the language you choose.", comment: "Footer under the Language row in Settings. iOS is Apple's operating system; it relaunches the app after the language is changed in iOS Settings.")
            }

            // Links
            Section {
                Link(destination: URL(string: "https://www.spoolkid.com")!) {
                    HStack {
                        Label("Website", systemImage: "globe")
                        Spacer()
                        Image(systemName: "arrow.up.right")
                            .foregroundStyle(.secondary)
                    }
                }
                Link(destination: URL(string: "https://github.com/marko-p/SpoolKid/issues")!) {
                    HStack {
                        Label("Report an Issue or Idea", systemImage: "exclamationmark.bubble")
                        Spacer()
                        Image(systemName: "arrow.up.right")
                            .foregroundStyle(.secondary)
                    }
                }
            }

            // Support
            Section {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 6) {
                        Image(systemName: "heart.fill")
                            .foregroundStyle(.pink)
                        Text("Free to Use")
                            .font(.subheadline.weight(.medium))
                    }
                    Text("SpoolKid is free. If it saves you time, support for its development is welcome.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 4)
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 4, trailing: 16))

                SupportLinksView()
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 8, trailing: 16))
            } header: {
                Text("Support Development")
            }

        }
        .readableContentWidth()
        .navigationTitle("Settings")
        // Pushed in a stack it covers the tab bar; in the wide Library it is the
        // detail column, and the side rail is the way to the other tabs.
        .toolbar(libraryDetail == nil ? .hidden : .automatic, for: .tabBar)
    }

    // MARK: - Actions

    private func openAppSettings() {
        guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
        UIApplication.shared.open(url)
    }

    private func restartWelcomeGuide() {
        dismiss()
        try? Tips.resetDatastore()
        hasCompletedWelcome = false
    }
}
