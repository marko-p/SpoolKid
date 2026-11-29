//
//  BulkActionResult.swift
//  SpoolKid
//
//  Purpose: Outcome of a bulk archive/delete over a selection of list items.
//

import Foundation

nonisolated struct BulkActionResult {
    let succeeded: Int
    let failed: Int
    var isCompleteSuccess: Bool { failed == 0 }
    var total: Int { succeeded + failed }

    /// What to tell the user when some rows did not make it. `reason` is the
    /// backend's last message; without one the count has to speak alone.
    func partialFailureMessage(reason: String? = nil) -> String {
        let stated = reason?.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let stated, !stated.isEmpty else {
            return String(localized: "Deleted \(succeeded) of \(total). \(failed) could not be deleted.", comment: "Alert message after a bulk delete where some rows failed. First %lld is how many were deleted, second %lld is how many were selected, third %lld is how many failed.")
        }
        return String(localized: "Deleted \(succeeded) of \(total). \(failed) could not be deleted: \(stated)", comment: "Alert message after a bulk delete where some rows failed. First %lld is how many were deleted, second %lld is how many were selected, third %lld is how many failed, %@ is the reason the server gave.")
    }
}
