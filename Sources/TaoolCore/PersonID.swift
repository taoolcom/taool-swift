// Copyright (c) 2026 Primetic
// SPDX-License-Identifier: MIT
// TaoolKit: https://taool.com/docs

import Foundation

/// Who a user is, as TaoolExperiments counts them and every product that names a user finds them: the developer's own user ID when the
/// app passes one, hashed, else Apple's appTransactionID (one per Apple Account and app, the same on every device and after a
/// reinstall), else, until StoreKit has said, the install's random ID (`InstallID`, every product's). Only the hash of a user ID
/// ever leaves the device.
package enum PersonID {
    /// The app's user ID as it leaves the device: a SHA-256 in lowercase hex; nil for no one signed in.
    package static func hash(userID: String?) -> String? { Kit.userID(userID).map(Hash.sha256) }

    package static func of(userHash: String?, appTransactionID: String?, installID: UUID) -> String {
        userHash ?? appTransactionID ?? installID.uuidString.lowercased()
    }
}
