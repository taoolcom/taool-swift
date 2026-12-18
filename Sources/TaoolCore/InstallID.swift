// Copyright (c) 2026 Primetic
// SPDX-License-Identifier: MIT
// TaoolKit: https://taool.com/docs

import Foundation

/// The install's own random ID: who a user is (`PersonID`) until StoreKit or the app says, one for every TaoolKit product in
/// the app, so every product that names a user names them alike whichever came first. Kept in TaoolKit's install.json;
/// an install from before TaoolCore kept it adopts the one TaoolExperiments made (experiments.json), so no one's variant moves.
package enum InstallID {
    /// install.json's, and the `installId` TaoolExperiments kept in experiments.json before TaoolCore did, and still carries
    /// there (its other keys left unread).
    package struct Kept: FileState {
        package var installId: UUID?
        package init() {}
    }

    /// This install's, read or made once a launch.
    package static let current = load(file: .inAppSupport("install.json"), older: .inAppSupport("experiments.json"))

    /// The kept one; else the older one TaoolExperiments made, kept from now; else a new one, kept. Before the device's first
    /// unlock, when a file is there but can't be read, one for this launch alone, never kept over what the file holds.
    package static func load(file: StateFile<Kept>, older: StateFile<Kept>) -> UUID {
        if let id = file.read()?.installId { return id }
        if file.isUnreadable { return UUID() }
        let made = older.read()
        if made == nil && older.isUnreadable { return UUID() }
        let id = made?.installId ?? UUID()
        var kept = Kept()
        kept.installId = id
        file.write(kept)
        return id
    }
}
