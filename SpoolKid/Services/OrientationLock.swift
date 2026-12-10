//
//  OrientationLock.swift
//  SpoolKid
//
//  Purpose: Keeps the iPhone app in portrait, except while the camera card's
//  fullscreen view is up (owner, 2026-12-08: turning sideways there should
//  turn the picture). The Info.plist lists landscape for the iPhone so that
//  this can allow it; `AppDelegate` asks `mask` for every window. The iPad
//  turns freely, as before.
//

//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

import UIKit

enum OrientationLock {
    private(set) static var allowsLandscape = false

    /// What the app may turn to on `idiom` now.
    static func mask(for idiom: UIUserInterfaceIdiom) -> UIInterfaceOrientationMask {
        idiom == .pad || allowsLandscape ? .all : [.portrait, .portraitUpsideDown]
    }

    /// Allows landscape, or takes it back and turns the app to portrait.
    static func allowLandscape(_ allowed: Bool) {
        guard allowsLandscape != allowed else { return }
        allowsLandscape = allowed
        for scene in UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }) {
            for window in scene.windows {
                var controller = window.rootViewController
                while let current = controller {
                    current.setNeedsUpdateOfSupportedInterfaceOrientations()
                    controller = current.presentedViewController
                }
            }
            if !allowed, UIDevice.current.userInterfaceIdiom != .pad, scene.interfaceOrientation.isLandscape {
                scene.requestGeometryUpdate(.iOS(interfaceOrientations: .portrait))
            }
        }
    }
}

final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication, supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask {
        OrientationLock.mask(for: UIDevice.current.userInterfaceIdiom)
    }
}
