//
//  StatusBadge.swift
//  SpoolKid
//
//  Purpose: The small tinted capsule a card shows in its top right corner:
//  the printer card's state ("Printing") and an ACE card's "Drying". Lifted
//  out of PrinterInfoCard when the ACE card became the second user.
//

//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

import SwiftUI

struct StatusBadge: View {
    let label: String
    let tint: Color

    var body: some View {
        Text(label)
            .font(.caption.bold())
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .foregroundStyle(tint)
            .background(Capsule().fill(tint.opacity(0.15)))
    }
}
