// Copyright (c) 2026 Primetic
// SPDX-License-Identifier: MIT
// TaoolKit: https://taool.com/docs

import Foundation
import os

/// Apple's appTransactionID for the Apple Account the app is on, once StoreKit has said it: who a user is (`PersonID`) when the
/// app passes no user ID, alike in every product and from launch on, whichever product's read heard it. Kept in TaoolKit's
/// apple-account.json; an install from before TaoolCore kept it adopts the one TaoolExperiments kept (experiments.json). A read
/// that fails keeps it, so a user never goes back to being the install; another Apple Account's replaces it.
package final class AppleAccount: Sendable {
    package static let shared = AppleAccount(file: .inAppSupport("apple-account.json"), older: .inAppSupport("experiments.json"))

    /// apple-account.json's, and the `appTransactionId` TaoolExperiments kept in experiments.json before TaoolCore did (its
    /// other keys left unread).
    package struct Kept: FileState {
        package var appTransactionId: String?
        package init() {}
    }

    private let file: StateFile<Kept>
    private let kept: OSAllocatedUnfairLock<Kept>

    package init(file: StateFile<Kept>, older: StateFile<Kept>? = nil) {
        self.file = file
        var state = file.read()
        // Not kept yet: the older file's, looked at once (as `InstallID` does) and, when it's there, kept from now even holding
        // no ID, so no later launch parses it again. Not while this file is there but can't be read (before the device's first
        // unlock), when what it holds isn't known.
        if state == nil, !file.isUnreadable, let adopted = older?.read() {
            state = adopted
            file.write(adopted)
        }
        kept = OSAllocatedUnfairLock(initialState: state ?? Kept())
    }

    /// The appTransactionID StoreKit last said; nil before it ever has.
    package var id: String? { kept.withLock { $0.appTransactionId } }

    /// StoreKit said `id`.
    package func heard(_ id: String) {
        let changed: Kept? = kept.withLock { state in
            guard state.appTransactionId != id else { return nil }
            state.appTransactionId = id
            return state
        }
        if let changed { file.write(changed) }
    }
}
