//
//  BamBuddySettingsView.swift
//  SpoolKid
//
//  Purpose: BamBuddy's address and API key, the printer chosen there, and
//  what is wrong when it cannot be used. Also what the Printer tab shows
//  before BamBuddy is set up.
//

//
// Copyright (c) 2026 Greg Stephens. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

import SwiftUI

struct BamBuddySettingsView: View {
    @ObservedObject private var bamBuddy = BamBuddyService.shared
    @AppStorage(AppConfig.bamBuddyURLKey) private var address = ""
    @EnvironmentObject private var store: SpoolDataStore
    @State private var draftAddress = ""
    @State private var draftKey = ""
    @State private var spoolmanCheck: SpoolmanMatch = .unknown

    var body: some View {
        Form {
            Section {
                ServerAddressField(placeholder: "http://192.168.1.60:8000", text: $draftAddress)
                SecureField(
                    bamBuddy.hasAPIKey
                        ? String(localized: "API key (saved)", comment: "Placeholder of the BamBuddy API key field when a key is already stored.")
                        : String(localized: "API key (optional)", comment: "Placeholder of the BamBuddy API key field."),
                    text: $draftKey
                )
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .accessibilityIdentifier("bambuddy.apiKey")
                Button {
                    bamBuddy.save(address: draftAddress, apiKey: draftKey.isEmpty ? nil : draftKey)
                    draftKey = ""
                    Task { await bamBuddy.connect() }
                } label: {
                    Text("Connect", comment: "Button that saves BamBuddy's address and key and connects.")
                }
                .disabled(!ServerAddress.isUsable(draftAddress) || bamBuddy.connection == .connecting)
                .accessibilityIdentifier("bambuddy.connect")
            } footer: {
                Text("BamBuddy keeps your Bambu printer and Spoolman in step. SpoolKid tells it which spool goes into which AMS slot, and BamBuddy sets up the slot on the printer. Leave the key empty if BamBuddy has authentication off; otherwise create a key with the printers read, filaments read, inventory read and inventory update permissions.", comment: "Footer of the BamBuddy connection section.")
            }

            switch bamBuddy.connection {
            case .connecting:
                HStack {
                    ProgressView()
                    Text("Connecting…", comment: "Shown while SpoolKid connects to BamBuddy.")
                }
            case .offline(let reason):
                Text(reason).foregroundStyle(.red)
            case .online, .notConfigured:
                EmptyView()
            }

            if bamBuddy.connection == .online {
                Section {
                    if bamBuddy.printers.count > 1 {
                        Picker(selection: Binding(
                            get: { bamBuddy.selectedPrinterId },
                            set: { id in
                                bamBuddy.choosePrinter(bamBuddy.printers.first { $0.id == id })
                                Task { await bamBuddy.refreshStatus() }
                            }
                        )) {
                            Text("Choose…", comment: "BamBuddy printer picker placeholder before a printer is chosen.").tag(Int?.none)
                            ForEach(bamBuddy.printers) { printer in
                                Text(verbatim: printer.name).tag(Optional(printer.id))
                            }
                        } label: {
                            Text("Printer", comment: "Label of the BamBuddy printer picker.")
                        }
                    } else if let printer = bamBuddy.selectedPrinter {
                        LabeledContent {
                            Text(verbatim: printer.name)
                        } label: {
                            Text("Printer", comment: "Label of the BamBuddy printer picker.")
                        }
                    }
                    if let version = bamBuddy.version {
                        LabeledContent {
                            Text(verbatim: version)
                        } label: {
                            Text(verbatim: "BamBuddy")
                        }
                    }
                    if let spoolman = bamBuddy.spoolmanURL, !spoolman.isEmpty {
                        LabeledContent {
                            Text(verbatim: spoolman)
                        } label: {
                            Text(verbatim: "Spoolman")
                        }
                    }
                }

                if let warning = spoolmanMismatch {
                    Section {
                        Label(warning, systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.orange)
                    }
                }
            }

            if BamBuddyService.isConfigured(address: address) {
                Section {
                    Button(role: .destructive) {
                        bamBuddy.remove()
                        draftAddress = ""
                    } label: {
                        Text("Remove BamBuddy", comment: "Button that forgets BamBuddy's address, key and printer.")
                    }
                } footer: {
                    Text("Removing BamBuddy hides the Printer tab and stops Mount. Slot tags stay, and work again once BamBuddy is back.", comment: "Footer under the Remove BamBuddy button.")
                }
            }
        }
        .navigationTitle(Text(verbatim: "BamBuddy"))
        .onAppear { draftAddress = address }
        .task(id: comparisonSpool.map { "\(bamBuddy.connection == .online)-\($0.id)" }) {
            spoolmanCheck = .unknown
            guard bamBuddy.connection == .online, let spool = comparisonSpool else { return }
            spoolmanCheck = await bamBuddy.spoolmanMatch(spoolId: spool.id, registered: spool.registered)
        }
    }

    /// A spool to look up in BamBuddy's Spoolman: the oldest one Spoolman
    /// dated, which is the least likely to be deleted under the check.
    private var comparisonSpool: Spool? {
        guard store.capabilities.kind == .spoolman else { return nil }
        return store.spools.filter { $0.registered != nil }.min { $0.id < $1.id }
    }

    /// BamBuddy must use the Spoolman SpoolKid uses, or the spool ids mean
    /// different spools. Checked by looking up one of SpoolKid's spools in
    /// BamBuddy, not by comparing addresses: one server often has several.
    private var spoolmanMismatch: String? {
        guard store.capabilities.kind == .spoolman else {
            return String(localized: "Mount needs Spoolman as SpoolKid's library, because BamBuddy assigns Spoolman spools.", comment: "Warning in BamBuddy settings when SpoolKid's library is not Spoolman.")
        }
        guard spoolmanCheck == .different, let spool = comparisonSpool else { return nil }
        return String(localized: "BamBuddy's Spoolman is not the one SpoolKid uses: it does not have SpoolKid's spool \(spool.id). Point both at the same Spoolman server, or Mount puts the wrong spool in the slot.", comment: "Warning when BamBuddy's Spoolman is not SpoolKid's, found by looking up one of SpoolKid's spools through BamBuddy. %lld is that spool's id.")
    }
}
