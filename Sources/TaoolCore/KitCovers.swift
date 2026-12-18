// Copyright (c) 2026 Primetic
// SPDX-License-Identifier: MIT
// TaoolKit: https://taool.com/docs

import Foundation
import Observation

/// What TaoolKit itself has over the app, one for every scene, so no product shows over another's: TaoolUpdates'
/// update-required screen, whose version mustn't be used, and the sheets TaoolKit presents (What's New's, an announcement's),
/// one at a time. A rating prompt or an announcement waits while any is up. A sheet is its scene's: another window never takes it
/// down, and its own window going away does (`sheet(_:in:isUp:)` from the modifier's `onDisappear`). Its banners (an
/// announcement's, TaoolRatings') cover nothing, but show one at a time (`banner(_:in:isUp:)`).
@MainActor @Observable
package final class KitCovers {
    package static let shared = KitCovers()

    /// TaoolUpdates covers the app: this version must update.
    package var updateRequired = false
    /// TaoolUpdates knows a newer version this device can install: TaoolRatings asks nothing until it's installed, so no
    /// one rates a version already fixed.
    package var updateAvailable = false
    /// TaoolKit's banners up now, by who shows them and where.
    package private(set) var banners: Set<Sheet> = []
    /// TaoolKit's sheets up now, by who presented them and where.
    package private(set) var sheets: Set<Sheet> = []

    package struct Sheet: Hashable, Sendable {
        let owner: String
        let scene: UUID
    }

    package init() {}

    /// Anything of TaoolKit's over the app but `owner`'s own sheet.
    package func isCovered(besides owner: String? = nil) -> Bool {
        updateRequired || sheets.contains { $0.owner != owner }
    }

    /// A sheet of `owner`'s went up or came down in `scene`.
    package func sheet(_ owner: String, in scene: UUID, isUp: Bool) {
        let sheet = Sheet(owner: owner, scene: scene)
        if isUp { sheets.insert(sheet) } else { sheets.remove(sheet) }
    }

    /// A banner of TaoolKit's but `owner`'s is up.
    package func hasBanner(besides owner: String) -> Bool {
        banners.contains { $0.owner != owner }
    }

    /// A banner of `owner`'s went up or came down in `scene`.
    package func banner(_ owner: String, in scene: UUID, isUp: Bool) {
        let banner = Sheet(owner: owner, scene: scene)
        if isUp { banners.insert(banner) } else { banners.remove(banner) }
    }
}
