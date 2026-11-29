//
//  KeyboardDoneBar.swift
//  SpoolKid
//
//  Purpose: One app-wide way out of the keyboard — a floating "Done" capsule
//  that rides above it on every screen that can raise one.
//

//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

import Combine
import SwiftUI

extension View {
    /// Puts a "Done" capsule above the keyboard for as long as one is on screen.
    ///
    /// Apply it to a SCREEN — a form, a sheet's root, a tab's content — never to
    /// an individual field.
    ///
    /// **Why it exists.** `.decimalPad` and `.numberPad` have no return key, so
    /// without a bar there is no way to dismiss them: the keyboard covers the
    /// rest of the form until the user navigates away. That is what the weight
    /// fields did until 2026-08-24, and the rule the owner then set is app-wide
    /// — every keyboard SpoolKid raises has a way out.
    ///
    /// **Why it answers to the keyboard, not to focus.** An earlier version took
    /// a `FocusState` binding, which is more precise but only covers fields the
    /// screen has declared in a focus enum. Screens whose text fields live in
    /// child components (`SpoolmanConnectionForm`, `FilaManConnectionForm`,
    /// `CustomSearchBar`) could not use it at all without threading a binding
    /// through the component, and `WriteTagView`'s thirty fields would have
    /// needed thirty enum cases to state something that is true of all of them.
    /// A keyboard notification says exactly what the bar needs to know. Screens
    /// that track focus for their own reasons (`SpoolFormView` scrolls to the
    /// weight section) still do — the two concerns are simply not the same one.
    ///
    /// **NOT `ToolbarItemGroup(placement: .keyboard)`.** The toolbar form is
    /// the documented one and was tried first; it was verified on the
    /// simulator to render nothing at all in `SpoolFormView` — inside a
    /// `NavigationStack`, inside a sheet, which is exactly where it is
    /// supposed to work.
    ///
    /// **Placed from the keyboard's own frame, NOT from the keyboard safe
    /// area** (issue #27). A screen that comes back while the keyboard is
    /// reappearing — focus the Library search, open a filament, go back — is
    /// never given the keyboard safe area by SwiftUI, so a bar inset there sat
    /// at the bottom of the screen, behind the keyboard (logged at y 745 of
    /// 874, against 493 before the push). The keyboard notification's end
    /// frame is right in either case.
    func keyboardDoneBar() -> some View {
        modifier(KeyboardDoneBarModifier())
    }
}

private struct KeyboardDoneBarModifier: ViewModifier {
    /// The keyboard's top edge in window coordinates, while one is on screen.
    @State private var keyboardTop: CGFloat?

    func body(content: Content) -> some View {
        content
            // An invisible copy reserves the bar's height, so the screen's
            // last rows can still scroll clear of it.
            .safeAreaInset(edge: .bottom) {
                if keyboardTop != nil {
                    KeyboardDoneBar().hidden().accessibilityHidden(true)
                }
            }
            // The overlay ignores the keyboard safe area, so its bottom is the
            // same whether SwiftUI avoided the keyboard or not, and the bar
            // rises by exactly the part of it the keyboard covers.
            .overlay {
                GeometryReader { proxy in
                    if let keyboardTop {
                        KeyboardDoneBar()
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                            .padding(.bottom, max(0, proxy.frame(in: .global).maxY - keyboardTop))
                            .transition(.opacity)
                    }
                }
                .ignoresSafeArea(.keyboard)
            }
            .animation(.easeInOut(duration: 0.2), value: keyboardTop)
            .onReceive(
                NotificationCenter.default.publisher(for: UIResponder.keyboardWillChangeFrameNotification)
            ) { note in
                keyboardTop = Self.keyboardTop(in: note)
            }
            .onReceive(
                NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)
            ) { _ in
                keyboardTop = nil
            }
    }

    /// The keyboard's end frame is in screen coordinates; `.global` is the
    /// window's, which differ in an iPad window that does not fill the screen.
    /// The key window is the one holding the field the keyboard serves.
    private static func keyboardTop(in note: Notification) -> CGFloat? {
        guard let end = note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect,
              let window = UIApplication.shared.connectedScenes
                .compactMap({ $0 as? UIWindowScene })
                .flatMap(\.windows)
                .first(where: \.isKeyWindow)
        else { return nil }
        let top = window.convert(end, from: window.screen.coordinateSpace).minY
        return top < window.bounds.maxY ? top : nil
    }
}

/// A floating "Done" capsule above the keyboard. Deliberately NOT a full-width
/// opaque bar: the app is liquid glass throughout (`writeTagButtonStyle`), and
/// an opaque strip across the keyboard's top edge reads as a foreign control.
private struct KeyboardDoneBar: View {
    var body: some View {
        HStack {
            Spacer()
            // Untargeted sends are usually a guess about the responder chain;
            // here the bar is on screen only while a keyboard is, so there is
            // by construction something to resign.
            Button("Done") {
                UIApplication.shared.sendAction(
                    #selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil
                )
            }
            .font(.body.weight(.semibold))
            .padding(.horizontal, 20)
            .padding(.vertical, 10)
            .glassCapsule()
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 6)
    }
}

extension View {
    /// Liquid glass on iOS 26+, a material capsule below it — the same
    /// version split `writeTagButtonStyle` uses.
    @ViewBuilder
    func glassCapsule() -> some View {
        if #available(iOS 26.0, *) {
            self.glassEffect(.regular.interactive(), in: .capsule)
        } else {
            self.background(.thinMaterial, in: Capsule())
        }
    }
}
