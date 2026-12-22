//
//  HubActionPlan.swift
//  SpoolKid
//
//  Purpose: What the Scan Result Hub offers for one resolved scan — its
//  sections, tiles and ⋯ menu items. Every visibility decision the hub makes
//  lives here, so each approved state is a unit test rather than a device
//  pass.
//

//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

import Foundation

/// A hub tile, identified by what it does; the hub maps the id to its action.
nonisolated enum HubTileID: String, Equatable, Sendable {
    case weigh, transferTag, unlink, addAnotherTag, linkTag
    case createNewSpool, spoolsWithFilament, searchSpoolmanDB, revertToTagData
    /// The Spool page's own tiles (2026-11-03); the hub never emits them.
    case writeTag, setLocation
}

extension HubTileID {
    /// Greyed out while the server can't be reached: the tile writes to it.
    var needsServer: Bool {
        switch self {
        case .weigh, .transferTag, .unlink, .addAnotherTag, .linkTag, .createNewSpool, .writeTag, .setLocation:
            return true
        case .spoolsWithFilament, .searchSpoolmanDB, .revertToTagData:
            return false
        }
    }
}

/// An item in the hub's ⋯ menu (D10).
nonisolated enum HubMenuItemID: String, Equatable, Sendable {
    case writeSpoolID, writeSpoolDataOntoTag, cloneTag, inspectTag, emptyTag, reviewScannedData
}

extension HubMenuItemID {
    /// Clone and Empty move or release the tag's links on the server.
    var needsServer: Bool { self == .cloneTag || self == .emptyTag }

    var title: String {
        switch self {
        case .writeSpoolID: return String(localized: "Write Spool ID to Tag", comment: "Item in the Scan Result ⋯ menu: write the spool ID onto the scanned tag.")
        case .writeSpoolDataOntoTag: return String(localized: "Write a Spool's Data onto This Tag", comment: "Item in the Scan Result ⋯ menu: choose a spool and write its data onto the scanned tag.")
        case .cloneTag: return String(localized: "Clone Tag", comment: "Item in the Scan Result ⋯ menu: copy this tag byte for byte onto another tag.")
        case .inspectTag: return String(localized: "Inspect Tag", comment: "Item in the Scan Result ⋯ menu: open the tag inspector.")
        case .emptyTag: return String(localized: "Empty This Tag…", comment: "Item in the Scan Result ⋯ menu: erase everything written on the tag.")
        case .reviewScannedData: return String(localized: "Review Scanned Data", comment: "Item in the Scan Result ⋯ menu: open the scanned label text for review.")
        }
    }

    var systemImage: String {
        switch self {
        case .writeSpoolID: return "tag"
        case .writeSpoolDataOntoTag: return "square.and.pencil"
        case .cloneTag: return "doc.on.doc"
        case .inspectTag: return "info.circle"
        case .emptyTag: return "eraser"
        case .reviewScannedData: return "text.viewscan"
        }
    }
}

nonisolated struct HubAction: Equatable, Sendable {
    let id: HubTileID
    let title: String
    let systemImage: String
    var isPrimary = false
    var isEnabled = true
    /// A second line under the title (D14). Nil for almost every tile.
    var detail: String? = nil
}

nonisolated enum HubSectionKind: Equatable, Sendable {
    case spool, filament
}

nonisolated struct HubSection: Equatable, Sendable {
    let kind: HubSectionKind
    let tiles: [HubAction]
    /// D8: the Tag / backend switch. Filament section only.
    var showsSourceSwitch = false
}

struct HubActionPlan: Equatable {
    /// Tiles every screen draws the same way, wherever they appear.
    static let createTile = HubAction(id: .createNewSpool, title: String(localized: "Create New Spool", comment: "Action tile on the Scan Result screen: create a new spool."), systemImage: "plus", isPrimary: true)
    static let transferTile = HubAction(id: .transferTag, title: String(localized: "Transfer Tag", comment: "Action tile on the Scan Result screen: move this tag to another spool or filament."), systemImage: "arrow.left.arrow.right")
    static let unlinkTile = HubAction(id: .unlink, title: String(localized: "Unlink", comment: "Action tile on the Scan Result screen: remove this tag's link to its spool or filament."), systemImage: "xmark.circle")

    var spoolSection: HubSection?
    var filamentSection: HubSection?
    var menuItems: [HubMenuItemID]

    struct Input {
        let result: UnifiedScanResult
        let linkState: HubLinkState
        let tagFormat: ScanResult.DetectedFormat?
        let identity: TagIdentityPolicy
        let secondTagState: ScanResultHubView.UIDMappingActionState
        let isSecondTagScanning: Bool
        let workingFilamentId: Int?
        let hasAdoptedFilament: Bool
        let offersClone: Bool
        let offersErase: Bool
        let offersScanReview: Bool
        var offersInspect = false
        /// Add Another Tag reads the second tag with the device's own NFC, so
        /// a device without it never offers the tile (no dead buttons).
        var deviceReadsNFC = true
        /// The catalogue the backend reads, as the search tile names it.
        var catalogName = "SpoolmanDB"
    }

    static func make(_ input: Input) -> HubActionPlan {
        let linkTag = HubAction(id: .linkTag, title: String(localized: "Link Tag…", comment: "Action tile on the Scan Result screen: link this tag to a spool or filament."), systemImage: "link")
        // Creating links follows the mode; Unlink never does (links are read
        // in every mode, so a wrong one must stay removable). Spec §2.
        let offersLinkTag = input.identity.writesLinks && input.linkState.offersLinkTag
        // Outside Tag Links an unlinked tag is claimed by WRITING a spool onto
        // it, so a scan that carried a UID always offers that.
        let claimsByWriting = !input.identity.writesLinks && !(input.result.uid ?? "").isEmpty
        let unlink = unlinkTile
        let create = createTile
        let maintenance = maintenanceItems(
            offersClone: input.offersClone, offersInspect: input.offersInspect, offersErase: input.offersErase
        )

        switch input.result {
        case .spool(let spool, let tagData, _):
            // "Known" means the tag belongs to the spool the hub shows — the
            // only case where Transfer and the tag-move checklist apply.
            var isKnown = false
            if case .mapped(let spoolID, _) = input.linkState { isKnown = spoolID == spool.id }

            // The link action (Unlink or Link Tag) takes the first slot and
            // Weigh the last, in every state (owner, 2026-09-27).
            var tiles: [HubAction] = []
            var menu: [HubMenuItemID] = []
            if isKnown {
                if input.linkState.unlinkSpoolID != nil { tiles.append(unlink) }
                if input.identity.writesLinks {
                    // Only a tag SpoolKid can release can move (I1): an
                    // `rfid_uid` link would stay on this spool.
                    if case .mapped(_, true) = input.linkState {
                        tiles.append(transferTile)
                    }
                    if input.deviceReadsNFC, case .scanSecondTag(let enabled) = input.secondTagState {
                        tiles.append(HubAction(
                            id: .addAnotherTag,
                            title: input.isSecondTagScanning ? String(localized: "Scanning…", comment: "Action tile on the Scan Result screen while a second tag is being read.") : String(localized: "Add Another Tag", comment: "Action tile on the Scan Result screen: link one more tag to this spool."),
                            systemImage: "wave.3.right",
                            isEnabled: enabled
                        ))
                    }
                }
                if shouldShowWriteSpoolIdButton(
                    result: input.result, tagFormat: input.tagFormat, writeSpoolIdEnabled: input.identity.writesSpoolID
                ) {
                    menu.append(.writeSpoolID)
                }
            } else {
                if offersLinkTag { tiles.append(linkTag) }
                if input.linkState.unlinkSpoolID != nil { tiles.append(unlink) }
                menu.append(.writeSpoolDataOntoTag)
            }
            tiles.append(HubAction(id: .weigh, title: String(localized: "Weigh", comment: "Action tile on the Scan Result screen: weigh the spool on a scale."), systemImage: "scalemass"))
            return HubActionPlan(
                spoolSection: HubSection(kind: .spool, tiles: tiles),
                filamentSection: HubSection(kind: .filament, tiles: [create], showsSourceSwitch: tagData != nil),
                menuItems: menu + maintenance
            )

        case .filament:
            var spoolSection: HubSection?
            if shouldShowMapToExistingSpoolButton(result: input.result) {
                var tiles: [HubAction] = []
                if offersLinkTag { tiles.append(linkTag) }
                if input.linkState.unlinkSpoolID != nil { tiles.append(unlink) }
                if !tiles.isEmpty { spoolSection = HubSection(kind: .spool, tiles: tiles) }
            }
            var tiles = [create]
            tiles.append(input.workingFilamentId != nil
                ? HubAction(id: .spoolsWithFilament, title: String(localized: "Spools with This Filament", comment: "Action tile on the Scan Result screen: list the spools of this filament."), systemImage: "shippingbox")
                : HubAction(id: .searchSpoolmanDB, title: String(localized: "Search \(input.catalogName)", comment: "Action tile on the Scan Result screen: search a filament catalogue. %@ is the catalogue name, such as SpoolmanDB."), systemImage: "magnifyingglass"))
            if input.hasAdoptedFilament {
                tiles.append(HubAction(id: .revertToTagData, title: String(localized: "Revert to Tag Data", comment: "Action tile on the Scan Result screen: show the values from the tag again."), systemImage: "arrow.uturn.backward"))
            }
            // Review Scanned Data is offered only here because every OCR scan
            // resolves to `.filament` (no UID).
            return HubActionPlan(
                spoolSection: spoolSection,
                filamentSection: HubSection(kind: .filament, tiles: tiles),
                menuItems: (claimsByWriting ? [.writeSpoolDataOntoTag] : [])
                    + (input.offersScanReview ? [.reviewScannedData] : []) + maintenance
            )

        case .uidOnly:
            var tiles = [create]
            if offersLinkTag { tiles.append(linkTag) }
            if input.linkState.unlinkSpoolID != nil { tiles.append(unlink) }
            return HubActionPlan(
                spoolSection: HubSection(kind: .spool, tiles: tiles),
                filamentSection: nil,
                menuItems: (claimsByWriting ? [.writeSpoolDataOntoTag] : []) + maintenance
            )
        }
    }

    /// Clone, Inspect, then Empty: the destructive item always comes last (D10).
    nonisolated static func maintenanceItems(
        offersClone: Bool, offersInspect: Bool = false, offersErase: Bool
    ) -> [HubMenuItemID] {
        (offersClone ? [.cloneTag] : []) + (offersInspect ? [.inspectTag] : []) + (offersErase ? [.emptyTag] : [])
    }

    /// Drops the items that write the scanned tag when neither the iPhone nor a
    /// printer reader can write it. Clone stays: it writes another tag.
    nonisolated static func writableItems(_ items: [HubMenuItemID], scannedUID: String?) -> [HubMenuItemID] {
        guard TagReaderOption.isUnwritable(uid: scannedUID) else { return items }
        return items.filter { ![.writeSpoolID, .writeSpoolDataOntoTag, .emptyTag].contains($0) }
    }

    /// The "From Backend" half's two text lines. Swapped mode (an Anycubic
    /// scan) headlines the vendor•material•variant descriptor and puts the
    /// filament's name below it; normal mode reproduces the half's original
    /// rendering exactly, including the "Unknown Filament" fallback.
    static func backendLabels(
        spool: Spool,
        tagData: FilamentTagData?,
        nameBelowDescriptor: Bool
    ) -> (headline: String, secondary: String?) {
        let descriptor = [
            spool.filament.vendor?.name ?? tagData?.brand ?? String(localized: "Generic", comment: "Stands in for the brand on a Scan Result row when neither the spool nor the tag names one."),
            spool.filament.material ?? tagData?.material ?? "PLA",
            spool.filament.variant,
        ]
        .joined(separator: " • ")
        let name = spool.filament.name

        if nameBelowDescriptor {
            return (descriptor, name)
        }
        return (name ?? tagData?.displayName ?? String(localized: "Unknown Filament", comment: "Stands in for the filament name on a Scan Result row when nothing names it."), descriptor)
    }

    // MARK: - Row text

    /// The spool row's second line: remaining weight, location, and either
    /// how many tags the spool holds or that the scanned tag is not one of them.
    static func spoolRowSubtitle(spool: Spool, scannedUID: String?, isLinked: Bool) -> String {
        var parts: [String] = []
        if let remaining = spool.remainingWeight { parts.append(String(localized: "\(Int(remaining)) g left", comment: "Second line of a spool row on the Scan Result screen. %lld is the remaining weight in grams.")) }
        if let location = spool.location, !location.isEmpty { parts.append(location) }
        if scannedUID == nil || isLinked {
            let count = spool.mappedCardUIDs.count
            if count > 0 { parts.append(String(localized: "\(count) tags", comment: "Part of the second line of a spool row on the Scan Result screen: how many tags the spool holds. %lld is the count; the catalog has plural forms.")) }
        } else {
            parts.append(String(localized: "this tag isn't linked", comment: "Part of the second line of a spool row: the scanned tag is not linked to this spool."))
        }
        return parts.joined(separator: " · ")
    }

    /// The Spool row when the scan resolved to no spool. It names the spool
    /// that holds the tag rather than guessing why resolution passed it by:
    /// it used to say "an archived spool", which was false the moment the
    /// hub's own Create or Link Tag wrote the tag (final review, 2026-09-27).
    nonisolated static func unresolvedSpoolRowTitle(linkState: HubLinkState, spools: [Spool]) -> String {
        let spoolID: Int
        switch linkState {
        case .notLinked:
            return String(localized: "No spool uses this tag", comment: "Title of the Spool row on the Scan Result screen when no spool holds the tag.")
        case .mapped(let id, _), .ledger(let id):
            spoolID = id
        }
        guard let spool = spools.first(where: { $0.id == spoolID }) else { return String(localized: "Linked to a spool", comment: "Title of the Spool row on the Scan Result screen when the spool that holds the tag is not in the list.") }
        return String(localized: "Linked to \(spool.listTitle)", comment: "Title of the Spool row on the Scan Result screen. %@ is the spool's name.")
    }

    /// D8: the tag disagrees with the backend on material, colour or brand.
    /// A field is compared only when both sides have it; the name never is,
    /// because names differ across ecosystems for the same filament.
    static func tagDiffers(tagData: FilamentTagData, filament: Filament) -> Bool {
        func differ(_ a: String?, _ b: String?) -> Bool {
            let lhs = a?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let rhs = b?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard !lhs.isEmpty, !rhs.isEmpty else { return false }
            return lhs.caseInsensitiveCompare(rhs) != .orderedSame
        }
        return differ(tagData.material, filament.material)
            || differ(ColorMatching.normalize(tagData.colorHex), ColorMatching.normalize(filament.colors.primaryHex))
            || differ(tagData.brand, filament.vendor?.name)
    }

    // MARK: - Gates for tag-mapping buttons

    /// Whether the `.filament` scenario should offer to map the scanned tag
    /// to an existing spool. True only for a scan that actually carried a UID
    /// (NFC — not QR, a URL, or OCR) on a backend that can store the mapping.
    /// `.spool` and `.uidOnly` render their own mapping buttons and are not
    /// this helper's business.
    ///
    /// Which tiles it holds follows the identity mode (spec §2); an empty
    /// section is not shown.
    nonisolated static func shouldShowMapToExistingSpoolButton(
        result: UnifiedScanResult
    ) -> Bool {
        guard case .filament(_, _, let scannedUID) = result else { return false }
        return !(scannedUID ?? "").isEmpty
    }

    // MARK: - Explanations (D6) and footer (D13)

    /// One line per tile shown, then how to edit. Today's captions, moved into
    /// the section's (i) popover. `unlinkTargetTitle` is the spool Unlink
    /// releases, which is not always the spool the section shows: an
    /// embedded-ID scan can display one spool while its tag is linked to
    /// another.
    static func infoLines(
        for section: HubSection, spoolTitle: String?, unlinkTargetTitle: String?, backendName: String,
        filamentRowCreates: Bool, offersFilamentTargets: Bool = false, catalogName: String = "SpoolmanDB"
    ) -> [String] {
        var lines = section.tiles.map { tile -> String in
            switch tile.id {
            case .weigh:
                return String(localized: "Weigh — Update this spool's remaining weight from your scale.", comment: "Explanation of the Weigh tile in the (i) popover of the Scan Result screen. Weigh is the tile name; the part after the dash is its description.")
            case .transferTag:
                return offersFilamentTargets
                    ? String(localized: "Transfer Tag — Move this tag to another spool or a filament. You choose which of this spool's tags move.", comment: "Explanation of the Transfer Tag tile in the (i) popover of the Scan Result screen.")
                    : String(localized: "Transfer Tag — Move this tag to another spool. You choose which of this spool's tags move.", comment: "Explanation of the Transfer Tag tile in the (i) popover of the Scan Result screen.")
            case .unlink:
                return String(localized: "Unlink — Remove this tag from \(unlinkTargetTitle ?? "its spool") in \(backendName). Nothing on the tag is erased.", comment: "Explanation of the Unlink tile in the (i) popover. First %@ is the spool's name, second %@ is the backend's name.")
            case .linkTag:
                return offersFilamentTargets
                    ? String(localized: "Link Tag — Record this tag against a spool or a filament in \(backendName). The tag itself is not written to.", comment: "Explanation of the Link Tag tile in the (i) popover. %@ is the backend's name.")
                    : String(localized: "Link Tag — Record this tag against a spool in \(backendName). The tag itself is not written to.", comment: "Explanation of the Link Tag tile in the (i) popover. %@ is the backend's name.")
            case .addAnotherTag:
                return String(localized: "Add Another Tag — Link one more tag to this spool, for example the one on its other side.", comment: "Explanation of the Add Another Tag tile in the (i) popover.")
            case .createNewSpool:
                return section.kind == .spool
                    ? String(localized: "Create New Spool — Create a spool and link this tag to it.", comment: "Explanation of the Create New Spool tile in the Spool section (i) popover.")
                    : String(localized: "Create New Spool — Create a spool of this filament. If this tag belongs to a spool, you choose which tags move to the new one.", comment: "Explanation of the Create New Spool tile in the Filament section (i) popover.")
            case .spoolsWithFilament:
                return String(localized: "Spools with This Filament — List the spools in \(backendName) that use this filament.", comment: "Explanation of the Spools with This Filament tile in the (i) popover. %@ is the backend's name.")
            case .searchSpoolmanDB:
                return String(localized: "Search \(catalogName) — Find this filament in the \(catalogName) catalogue and start a spool from it.", comment: "Explanation of the catalogue search tile in the (i) popover. Both %@ are the catalogue name, such as SpoolmanDB.")
            case .revertToTagData:
                return String(localized: "Revert to Tag Data — Show the tag's values again. The filament you saved stays in \(backendName).", comment: "Explanation of the Revert to Tag Data tile in the (i) popover. %@ is the backend's name.")
            case .writeTag:
                return String(localized: "Write Tag — Write this spool onto a tag.", comment: "Explanation of the Write Tag tile on the Spool page.")
            case .setLocation:
                return String(localized: "Location — Put this spool on a shelf, by scanning its location tag or choosing from the list.", comment: "Explanation of the Location tile on the Spool page.")
            }
        }
        if section.showsSourceSwitch {
            lines.append(String(localized: "Tag / \(backendName) — Switch between what the tag says and what \(backendName) has. \"Tag differs\" means the material, color or brand disagree.", comment: "Explanation of the Tag / backend switch in the (i) popover. Both %@ are the backend's name."))
        }
        switch section.kind {
        case .spool:
            if spoolTitle != nil { lines.append(String(localized: "Tap the spool to edit it.", comment: "Last line of the Spool section (i) popover.")) }
        case .filament:
            lines.append(filamentRowCreates
                ? String(localized: "Tap the filament to save it to \(backendName).", comment: "Last line of the Filament section (i) popover when tapping creates the filament. %@ is the backend's name.")
                : String(localized: "Tap the filament to edit it.", comment: "Last line of the Filament section (i) popover."))
        }
        return lines
    }

    /// A tag linked to a filament (spec 4; layout 2026-10-11): the filament's
    /// own section, with the tiles the other sections use. Transfer only where
    /// links are written; Unlink wherever the backend keeps filament links,
    /// in every mode.
    static func filamentTagSection(canTransfer: Bool, canUnlink: Bool) -> HubSection {
        var tiles = [createTile]
        if canTransfer { tiles.append(transferTile) }
        if canUnlink { tiles.append(unlinkTile) }
        return HubSection(kind: .filament, tiles: tiles)
    }

    /// The filament-tag section's (i) lines.
    static func filamentTagInfoLines(
        for section: HubSection, filamentTitle: String, backendName: String, offersFilamentTargets: Bool = false
    ) -> [String] {
        var lines = [String(localized: "This tag identifies this filament.", comment: "First line of the (i) popover of a tag that is linked to a filament.")]
        for tile in section.tiles {
            switch tile.id {
            case .createNewSpool:
                lines.append(String(localized: "Create New Spool — Create a spool of this filament. The tag stays with the filament.", comment: "Explanation of the Create New Spool tile in the (i) popover of a tag linked to a filament."))
            case .transferTag:
                lines.append(offersFilamentTargets
                    ? String(localized: "Transfer Tag — Move this tag from the filament to a spool or another filament.", comment: "Explanation of the Transfer Tag tile in the (i) popover of a tag linked to a filament.")
                    : String(localized: "Transfer Tag — Move this tag from the filament to a spool.", comment: "Explanation of the Transfer Tag tile in the (i) popover of a tag linked to a filament."))
            case .unlink:
                lines.append(String(localized: "Unlink — Remove this tag from \(filamentTitle) in \(backendName). Nothing on the tag is erased.", comment: "Explanation of the Unlink tile in the (i) popover of a tag linked to a filament. First %@ is the filament's name, second %@ is the backend's name."))
            default:
                break
            }
        }
        lines.append(String(localized: "Tap the filament to edit it, or a spool below to edit that spool.", comment: "Last line of the (i) popover of a tag linked to a filament."))
        return lines
    }

    /// D13: the footer's second part — how the hub found its answer.
    /// `backendName` names the backend a record-only hit is not linked on.
    nonisolated static func footerResolutionPart(
        _ source: ScanResultHubView.HubResolutionSource?, backendName: String
    ) -> String? {
        switch source {
        // Any link: `card_uids`, Spoolman Tags or the Library's Tags.
        case .spoolLinkMapping: return String(localized: "found by its tag link", comment: "Footer of the Scan Result screen: how the spool was found. Lowercase fragment joined with other parts by a separator.")
        case .embeddedSpoolID: return String(localized: "found by the spool ID on the tag", comment: "Footer of the Scan Result screen: how the spool was found. Lowercase fragment.")
        case .onDeviceLedger: return String(localized: "found only by this iPhone's record of this tag, not linked on \(backendName)", comment: "Footer of the Scan Result screen: how the spool was found. Lowercase fragment. %@ is the backend's name.")
        case .spoolIDMigration: return String(localized: "linked using the spool ID on the tag", comment: "Footer of the Scan Result screen: how the spool was found. Lowercase fragment.")
        case .backendLabel: return String(localized: "found by its printed label", comment: "Footer of the Scan Result screen: how the spool was found. Lowercase fragment.")
        case .manualChoice: return String(localized: "spool chosen by you", comment: "Footer of the Scan Result screen: how the spool was found. Lowercase fragment.")
        case .heuristicMatch, nil: return nil
        }
    }

    static func shouldShowWriteSpoolIdButton(
        result: UnifiedScanResult,
        tagFormat: ScanResult.DetectedFormat?,
        writeSpoolIdEnabled: Bool
    ) -> Bool {
        guard case .spool(_, let tagData, _) = result else { return false }
        guard writeSpoolIdEnabled else { return false }
        guard tagFormat == .openSpool else { return false }
        guard tagData?.spoolmanId == nil else { return false }
        return true
    }
}
