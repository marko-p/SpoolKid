//
//  TagStoreText.swift
//  SpoolKid
//
//  Purpose: Every sentence the tag-store screens show, in one place so the
//  wording is tested and stays consistent between the copy and delete flows.
//

//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

import Foundation

nonisolated enum TagStoreText {
    /// Linking a second tag to a spool when FilaMan Tags is the only store.
    static func filamanOneTagNote(existing: String) -> String {
        String(localized: "FilaMan keeps one tag per spool, and this spool already has tag \(existing). Unlink it first, or link again and choose Replace Tag.", comment: "Note shown when linking a second tag to a spool whose backend (FilaMan) keeps only one tag per spool. %@ is the UID of the tag already linked.")
    }

    /// An Add with several tags listed when FilaMan Tags is the only store:
    /// the create links the first, and names the rest. Nil when nothing was
    /// left out.
    static func filamanCreateUnlinkedNote(listed: [String], targets: Set<TagStore>) -> String? {
        guard targets == [.filamanTags], listed.count > 1 else { return nil }
        let left = Array(listed.dropFirst())
        if left.count == 1 {
            return String(localized: "FilaMan keeps one tag per spool; tag \(left[0]) was not linked.", comment: "Note after creating a spool with several tags when the backend (FilaMan) keeps one tag per spool: exactly one tag was left out. %@ is that tag's UID.")
        }
        return String(localized: "FilaMan keeps one tag per spool; tags \(left.joined(separator: ", ")) were not linked.", comment: "Note after creating a spool with several tags when the backend (FilaMan) keeps one tag per spool: two or more tags were left out. %@ is their UIDs separated by commas.")
    }

    /// The Replace Tag / Cancel prompt for FilaMan's one-tag limit.
    static var replacePromptTitle: String {
        String(localized: "FilaMan Holds One Tag per Spool", comment: "Alert title when a spool already has a tag and the backend (FilaMan) keeps only one tag per spool.")
    }

    static func replacePromptMessage(spool: String, existing: String) -> String {
        String(localized: "\(spool) is linked to tag \(existing). Replace it with this tag? The old tag will no longer identify the spool in FilaMan or on its scale.", comment: "Alert message offering to replace a spool's one FilaMan tag. First %@ is the spool's name, second %@ is the UID of the tag now linked.")
    }

    /// A claim that failed after the tag was released from its holder.
    static func claimFailedNote(holder: String, restored: Bool) -> String {
        restored
            ? String(localized: "The tag could not be linked to this spool. It was put back on \(holder).", comment: "Note after a failed tag move whose rollback worked. %@ is the name of the spool or filament that still holds the tag.")
            : String(localized: "The tag was removed from \(holder) but could not be linked to this spool. Scan it again to link it.", comment: "Note after a failed tag move whose rollback failed too, so the tag is linked to nothing. %@ is the name of the spool or filament it was removed from.")
    }

    /// A write nobody is watching met a tag FilaMan has bound to another
    /// spool; only a person's link moves it.
    static func heldElsewhereNote(holder: String) -> String {
        String(localized: "This tag is linked to \(holder) in FilaMan, so it was not moved. Scan it and choose Link Tag to move it.", comment: "Note when writing a tag that FilaMan already links to another spool. %@ is that spool's name. Link Tag is the name of a button.")
    }

    /// A link control reached while the mode writes no links. The controls
    /// are hidden then; this is the honest answer if one is reached anyway.
    /// Names the backend's own row, like every other path (audit S3). The
    /// remedy is scanning the tag again, not just switching modes: the
    /// migration shows this note too, and a migrated row is not retried.
    static func linksOffNote(connectionRowLabel: String) -> String {
        String(localized: "SpoolKid isn't set to link tags, so no tag was linked. To link one, choose Tag Links in Library → \(connectionRowLabel) → Tag Identity, then scan the tag and tap Link Tag…", comment: "Note when a tag could not be linked because tag links are switched off. %@ is the name of the backend row in the Library tab, such as Spoolman. Tag Links, Tag Identity and Link Tag are names of settings and a button; Library is the tab name.")
    }

    /// A filament link on a backend with nowhere to keep one (FilaMan,
    /// Spoolman before 0.27). Not `linksOffNote`: the mode is not the cause.
    static func noFilamentStoreNote(displayName: String) -> String {
        String(localized: "\(displayName) can't keep a tag linked to a filament, so no tag was linked. Spoolman 0.27 or later and the on-device Library can.", comment: "Note when a tag could not be linked to a filament because the backend has nowhere to keep it. %@ is the backend's name, such as FilaMan.")
    }

    /// Backend → Tag Identity footer when the server has both stores.
    static var bothStoresFooter: String {
        String(localized: "Spoolman Tags appear in Spoolman's own Tags section and work with other tag readers. SpoolLink also keeps each tag in the card_uids field, which the Snapmaker U1 Extended Firmware and SpoolLink apps read. SpoolKid needs at least one of them on.", comment: "Footer under the tag store switches in Backend settings when Spoolman supports both stores. card_uids is a field name and stays as is; so does Extended Firmware, the name of the community firmware.")
    }

    /// Backend → Tag Identity footer while FilaMan Tags is on.
    static var filamanTagsFooter: String {
        String(localized: "FilaMan Tags stores a tag in the spool's own tag field, which FilaMan's scale reads. FilaMan holds one tag per spool; with SpoolLink also on, extra tags go to card_uids only. Unlinking a tag here also removes it from the scale.", comment: "Footer under the tag store switches in Backend settings while the FilaMan Tags switch is on. card_uids is a field name and stays as is.")
    }

    /// A tag the copy did not take because another spool is FilaMan's holder.
    static func filamanHeldLine(uid: String, holder: String) -> String {
        String(localized: "Tag \(uid) is already FilaMan's tag for \(holder).", comment: "Line in a copy result listing a tag that was not copied. First %@ is the tag UID, second %@ is the name of the spool that FilaMan already links it to.")
    }

    /// ACE tags carry the spool's ID in their SKU (`SM<id>`) in every mode
    /// (owner, 2026-10-09), so every "writes neither" line says so.
    static var aceSKUNote: String {
        String(localized: "ACE tags still carry the spool's ID in their SKU.", comment: "Sentence appended to Tag Identity explanations: Anycubic ACE tags always carry the spool ID. ACE and SKU stay as is.")
    }

    /// Tag Links where the backend has nowhere to keep a link (a server not
    /// connected).
    static func noTagStoreLine(_ capabilities: BackendCapabilities) -> String {
        String(localized: "\(capabilities.displayName) can't keep tag links yet, so SpoolKid writes neither a spool ID nor a link here. \(aceSKUNote)", comment: "Footer in Backend settings when Tag Links is chosen but the server is not connected. First %@ is the backend name, such as Spoolman. Second %@ is a separate sentence about ACE tags.")
    }

    /// The welcome guide's one line under the identity picker, for the
    /// backend the guide has chosen. The Library keeps links since spec 2,
    /// but no printer reads them, so its line promises SpoolKid only.
    static func welcomeModeLine(_ mode: TagIdentityMode, capabilities: BackendCapabilities) -> String {
        switch mode {
        case .tagLinks where capabilities.isOnDeviceStorage:
            String(localized: "Each tag you link is kept with its spool in your library, so SpoolKid finds the spool when you scan it.", comment: "Welcome guide line under the tag identity picker when the on-device Library is chosen.")
        case .tagLinks:
            String(localized: "Each tag you link is recorded in \(capabilities.displayName), so SpoolKid and tag-reading printers find its spool.", comment: "Welcome guide line under the tag identity picker for a server backend. %@ is the backend's name, such as Spoolman.")
        case .spoolID:
            String(localized: "SpoolKid writes the spool's ID onto each tag it writes, and reads it back.", comment: "Welcome guide line under the tag identity picker when Spool ID on Tag is chosen.")
        case .neither:
            String(localized: "SpoolKid writes neither a link nor a spool ID. Links made elsewhere still work. \(aceSKUNote)", comment: "Welcome guide line under the tag identity picker when Neither is chosen. %@ is a separate sentence about ACE tags.")
        }
    }

    /// Settings → Tag Identity footer, per spec §4. `available` is the
    /// backend's stores: both switches show whenever Spoolman Tags is among
    /// them, so the footer explaining both does too.
    static func identityFooter(
        _ identity: TagIdentityPolicy, available: Set<TagStore>, capabilities: BackendCapabilities
    ) -> String {
        switch identity.effectiveMode {
        case .spoolID:
            return String(localized: "SpoolKid writes the spool's ID onto each tag it writes, and a tag's spool ID identifies its spool. Existing tag links are still read.", comment: "Footer in Backend settings when Spool ID on Tag is chosen.")
        case .neither where identity.mode == .tagLinks:
            return noTagStoreLine(capabilities)
        case .neither:
            return String(localized: "SpoolKid writes neither a spool ID nor a tag link. Existing tag links are still read. \(aceSKUNote)", comment: "Footer in Backend settings when Neither is chosen. %@ is a separate sentence about ACE tags.")
        case .tagLinks:
            if identity.linkTargets.contains(.filamanTags) { return filamanTagsFooter }
            return available.contains(.spoolmanTags) ? bothStoresFooter : mappingFooter(capabilities)
        }
    }

    /// The SpoolLink explainer. It named Spoolman's `card_uids` field on every
    /// backend until this fix — on a FilaMan install it described a server the
    /// user does not run, and the screen it sits on is the shared backend
    /// configuration home, not Spoolman's (I4).
    ///
    /// The Library keeps its links in `card_uids` too (spec 2), but no
    /// SpoolLink client reads them there: its footer says what the links do.
    static func mappingFooter(_ capabilities: BackendCapabilities) -> String {
        guard !capabilities.isOnDeviceStorage else {
            return String(localized: "SpoolKid keeps each tag you link with its spool in your library, and finds the spool when you scan the tag.", comment: "Footer in Backend settings under the tag link switch for the on-device Library.")
        }
        return String(localized: "SpoolLink stores each tag's UID in the card_uids field on \(capabilities.displayName) so your Snapmaker U1 can recognise spools by tag.", comment: "Footer in Backend settings under the SpoolLink switch for a server backend. %@ is the backend's name, such as Spoolman. SpoolLink, card_uids and Snapmaker U1 stay as is.")
    }

    // MARK: - The one-time explanation

    static var explanationTitle: String {
        String(localized: "One Way to Identify Spools", comment: "Title of the one-time screen explaining that SpoolKid now identifies spools by one method, not two.")
    }
    static var keepTagLinks: String {
        String(localized: "Keep Tag Links", comment: "Button on the one-time tag identity screen: continue with tag links.")
    }
    static var useSpoolIDInstead: String {
        String(localized: "Use Spool ID Instead", comment: "Button on the one-time tag identity screen: write the spool ID onto tags instead of linking them.")
    }
    static var spoolIDKeepsLinks: String {
        String(localized: "Existing links still identify their tags.", comment: "Footnote under the buttons of the one-time tag identity screen.")
    }

    /// What the UI calls `store` on this backend. The Library keeps links in
    /// `card_uids` too, but no SpoolLink client reads them there, so it
    /// calls them Tags (spec 2).
    static func storeName(_ store: TagStore, capabilities: BackendCapabilities) -> String {
        store == .cardUIDs && capabilities.isOnDeviceStorage
            ? String(localized: "Tags", comment: "Name of the tag store of the on-device Library, used inside sentences about copying tag links.")
            : store.displayName
    }

    /// "Spoolman Tags and SpoolLink" — Spoolman Tags first, like the switches.
    static func storeNames(_ targets: Set<TagStore>, capabilities: BackendCapabilities) -> String {
        [TagStore.spoolmanTags, .cardUIDs].filter(targets.contains)
            .map { storeName($0, capabilities: capabilities) }
            .formatted(.list(type: .and, width: .standard))
    }

    /// The stores the explanation names: the decision's targets, else the
    /// backend's stores (a server offline at the next launch has no targets),
    /// else `card_uids`, where every link before Spoolman 0.27 went. Never
    /// empty, so the copy never reads "link them in .".
    static func explanationStoreNames(
        targets: Set<TagStore>, available: Set<TagStore>, capabilities: BackendCapabilities
    ) -> String {
        [targets, available, [.cardUIDs]]
            .map { storeNames($0, capabilities: capabilities) }
            .first { !$0.isEmpty } ?? ""
    }

    static func explanationLines(storeNames: String, connectionRowLabel: String) -> [String] {
        [
            String(localized: "SpoolKid used to write each spool's ID onto its tags and also link them in \(storeNames). It now does one of the two.", comment: "First paragraph of the one-time tag identity screen. %@ is the tag stores, such as Spoolman Tags and SpoolLink."),
            String(localized: "It will use Tag Links: tags are linked in \(storeNames), and spool IDs are no longer written onto tags.", comment: "Second paragraph of the one-time tag identity screen. %@ is the tag stores, such as Spoolman Tags and SpoolLink. Tag Links is the name of a mode."),
            String(localized: "Tags that already carry a spool ID are linked the next time you scan them — automatically when the tag's filament matches the spool, otherwise SpoolKid asks.", comment: "Third paragraph of the one-time tag identity screen."),
            String(localized: "You can change this any time in Library → \(connectionRowLabel) → Tag Identity.", comment: "Fourth paragraph of the one-time tag identity screen. %@ is the name of the backend row in the Library tab, such as Spoolman. Library is the tab name; Tag Identity a settings section."),
        ]
    }

    static func copyRowLabel(count: Int, target: TagStore = .spoolmanTags) -> String {
        String(localized: "Copy \(count) Tag Links to \(target.displayName)", comment: "Row in Backend settings that copies tag links into another store. %lld is how many links, %@ is the target store's name such as Spoolman Tags; the catalog has plural forms.")
    }

    static func copyIntoFilamanIntro(count: Int) -> String {
        String(localized: "FilaMan's scale reads a spool's own tag field. This gives \(count) spools without a FilaMan tag its first SpoolLink tag. A spool whose scale already set a tag keeps it, and a tag another spool already holds is listed, not taken. card_uids stays as it is while SpoolLink is on.", comment: "Intro of the screen that copies tag links into FilaMan Tags. %lld is how many spools get a tag; the catalog has plural forms. card_uids and SpoolLink stay as is.")
    }

    static func copyIntoNativeIntro(count: Int) -> String {
        String(localized: "Spoolman keeps tag links in its own Tags section, where Spoolman and other tag readers see them. This copies \(count) links SpoolKid knows only from card_uids into Spoolman Tags. card_uids stays as it is while SpoolLink is on.", comment: "Intro of the screen that copies tag links into Spoolman Tags. %lld is how many links; the catalog has plural forms. card_uids and SpoolLink stay as is.")
    }

    // MARK: - Copying this iPhone's tag record (issue #24)

    /// Outside Tag Links the record row is disabled; the footer says why.
    static func migrationManagementFooter(writesLinks: Bool, connectionRowLabel: String) -> String {
        guard writesLinks else { return linksOffNote(connectionRowLabel: connectionRowLabel) }
        return String(localized: "Fixes tag links that are missing on the server or in one of its stores. Each copy shows what it will do first.", comment: "Footer under the tag link repair rows in Backend settings.")
    }

    static func recordCopyRowLabel(displayName: String) -> String {
        String(localized: "Copy tag links from on-device Library to \(displayName)", comment: "Row in Backend settings that copies tag links this iPhone remembers to the server. %@ is the backend's name, such as Spoolman.")
    }

    static func recordCopyIntro(count: Int, displayName: String) -> String {
        String(localized: "This iPhone remembers which spool each tag you scanned or wrote belongs to. \(count) of those tags aren't linked on \(displayName), so other apps and printers can't find them. This links them to the same spools. A tag that now belongs to something else is listed, not taken.", comment: "Intro of the screen that copies this iPhone's tag record to the server. %lld is how many tags are not linked yet, %@ is the backend's name; the catalog has plural forms.")
    }

    static func recordSpoolGoneLine(uid: String) -> String {
        String(localized: "Tag \(uid): its spool is archived or no longer on the server.", comment: "Line in a copy result: a tag was not copied because its spool is gone. %@ is the tag UID.")
    }

    static func recordOwnedElsewhereLine(uid: String, owner: String) -> String {
        String(localized: "Tag \(uid) now belongs to \(owner).", comment: "Line in a copy result: a tag was not copied because something else owns it now. First %@ is the tag UID, second %@ is the name of its owner (a spool, filament or location).")
    }

    static func copyIntoCardUIDsIntro(count: Int) -> String {
        String(localized: "Snapmaker U1 firmware and other SpoolLink readers look for tag links in card_uids. This copies \(count) links from Spoolman Tags into card_uids. Spoolman Tags stays as it is.", comment: "Intro of the screen that copies tag links into card_uids. %lld is how many links; the catalog has plural forms. Snapmaker U1, SpoolLink and card_uids stay as is.")
    }

    static func copyResultSummary(copied: Int) -> String {
        switch copied {
        case 0: String(localized: "Nothing was copied.", comment: "Result line after copying tag links when none needed copying.")
        default: String(localized: "Copied \(copied) tag links.", comment: "Result line after copying tag links. %lld is how many were copied; the catalog has plural forms.")
        }
    }

    // MARK: - Deleting a store

    static func storeNoun(_ store: TagStore) -> String {
        store == .cardUIDs ? "card_uids" : store.displayName
    }

    static func deleteRowLabel(_ store: TagStore, displayName: String) -> String {
        store == .cardUIDs
            ? String(localized: "Delete card_uids from \(displayName)…", comment: "Destructive row in Backend settings. %@ is the backend's name, such as Spoolman. card_uids is a field name and stays as is.")
            : String(localized: "Delete Spoolman Tag Links…", comment: "Destructive row in Backend settings that unlinks every tag in Spoolman's own Tags section.")
    }

    static func deleteTitle(_ store: TagStore) -> String {
        store == .cardUIDs
            ? String(localized: "Delete card_uids?", comment: "Confirmation title before deleting the card_uids field. card_uids is a field name and stays as is.")
            : String(localized: "Delete Spoolman Tag Links?", comment: "Confirmation title before unlinking every tag in Spoolman's own Tags section.")
    }

    /// Names who stops seeing the links. Without a second store the card_uids
    /// wording is the one the retired Library-tab alert used.
    static func deleteMessage(_ store: TagStore, check: TagStoreAudit.DeletionCheck, displayName: String) -> String {
        switch (store, check) {
        case (.cardUIDs, .noOtherStore):
            return String(localized: "This permanently removes the Card UIDs field and every spool's tag mapping from \(displayName). Your Snapmaker U1 / SpoolLink app will no longer recognise these tags. This cannot be undone.", comment: "Confirmation message before deleting the card_uids field when no other tag store holds the links. %@ is the backend's name, such as Spoolman.")
        case (.cardUIDs, _):
            return String(localized: "This permanently removes the card_uids field and every spool's card_uids value from \(displayName). Every link is already in Spoolman Tags. A Snapmaker U1 whose firmware does not read Spoolman Tags, and SpoolLink apps, will no longer recognise these tags. This cannot be undone.", comment: "Confirmation message before deleting the card_uids field when Spoolman Tags holds the links too. %@ is the backend's name, such as Spoolman.")
        case (.spoolmanTags, .ready(let count, _)), (.spoolmanTags, .noOtherStore(let count)):
            return String(localized: "This unlinks \(count) tags from their spools in Spoolman. Every link is already in card_uids. Spoolman's Tags section and other tag readers will no longer recognise them, and a printer or app that writes Spoolman Tags may add them back. Filament tags are not touched. This cannot be undone.", comment: "Confirmation message before unlinking Spoolman's own tags. %lld is how many tags are unlinked; the catalog has plural forms.")
        case (.spoolmanTags, _):
            return String(localized: "This unlinks every spool's tag in Spoolman. This cannot be undone.", comment: "Confirmation message before unlinking Spoolman's own tags when the number is unknown.")
        case (.filamanTags, _):
            // Never offered: `deletionCheck` returns `.nothingToDelete` for FilaMan Tags.
            return String(localized: "This unlinks every spool's FilaMan tag. This cannot be undone.", comment: "Confirmation message before unlinking every FilaMan tag.")
        }
    }

    /// How many links a "copy first" would fix. For deleting Spoolman Tags a
    /// disagreeing card_uids copy counts: the copy is what corrects it.
    static func copyableCount(deleting: TagStore, missing: TagStoreAudit.MissingLinks) -> Int {
        missing.copyable.count + (deleting == .spoolmanTags ? missing.stale.count : 0)
    }

    static func blockedIntro(deleting: TagStore, missing: TagStoreAudit.MissingLinks) -> String {
        let other: TagStore = deleting == .cardUIDs ? .spoolmanTags : .cardUIDs
        let count = copyableCount(deleting: deleting, missing: missing)
        var parts: [String] = []
        if count > 0 {
            parts.append(String(localized: "\(count) tag links are not in \(storeNoun(other)) yet.", comment: "Sentence in the screen that blocks deleting a tag store. %lld is how many links are missing from the other store, %@ is that store's name; the catalog has plural forms."))
            parts.append(count == 1
                ? String(localized: "Copy it before deleting \(storeNoun(deleting)), so no link is lost.", comment: "Sentence in the screen that blocks deleting a tag store, for exactly one missing link. %@ is the store being deleted.")
                : String(localized: "Copy them before deleting \(storeNoun(deleting)), so no link is lost.", comment: "Sentence in the screen that blocks deleting a tag store, for two or more missing links. %@ is the store being deleted."))
        }
        parts += missing.filamentConflicts.map(filamentConflictLine)
        return parts.joined(separator: " ")
    }

    static func filamentConflictLine(_ conflict: TagStoreAudit.FilamentConflict) -> String {
        String(localized: "Spoolman lists \(conflict.link.uid) on the filament \(conflict.filamentLabel). Unlink it from the filament in Spoolman, or unlink it from \(conflict.link.spoolLabel) here, then try again.", comment: "Sentence in the screen that blocks deleting a tag store. First %@ is a tag UID, second %@ is a filament's name, third %@ is a spool's name.")
    }
}
