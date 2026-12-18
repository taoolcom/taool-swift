// Copyright (c) 2026 Primetic
// SPDX-License-Identifier: MIT
// TaoolKit: https://taool.com/docs

import Foundation
import TaoolCore

/// What a part of your app is unlocked by, under a key taool keeps for it (`pro`): any subscription in its App Store
/// subscription group, from a level up where it says so, and the lifetime purchases you add to it in the taool app. Check
/// it rather than product IDs, so a new product in the group (a price test, another period) and a lifetime purchase added
/// later unlock it with no app update. Copy Swift on the taool app's Access page (TaoolKit → Access → the app)
/// writes each as a constant, so no key is typed by hand:
///
/// ```swift
/// extension TaoolAccess {
///     /// App Store Connect: "Pro" (21482736), with Pro Lifetime.
///     static let pro = TaoolAccess("pro", subscriptionGroups: ["21482736"], products: ["com.example.pro.lifetime"])
/// }
///
/// if purchases.has(.pro) { … }
/// ```
///
/// Its subscription groups and products are its fallback: what unlocks it until the device has heard from taool, and
/// whenever taool has no access group by its key. Once heard, taool's group wins. A key you rename in the taool app keeps
/// working as the group's past key, so a build already out checks the same group.
public struct TaoolAccess: Sendable, Hashable {
    /// The access group's key, as the taool app shows it.
    public let key: String
    /// Apple's subscription group IDs (StoreKit's `subscriptionGroupID`) all of whose subscriptions unlock it.
    public let subscriptionGroups: [String]
    /// Product IDs that unlock it: lifetime purchases, and a subscription group's subscriptions from a level up.
    public let products: [String]

    public init(_ key: String, subscriptionGroups: [String] = [], products: [String] = []) {
        (self.key, self.subscriptionGroups, self.products) = (key, subscriptionGroups, products)
    }

    /// Whether `entitlement` unlocks it, by taool's group for its key where the device has one (`group`), else by its own
    /// subscription groups and products. A grant unlocks it by its product.
    func isUnlocked(by entitlement: TaoolPurchases.Entitlement, group: AccessFile.Group?) -> Bool {
        let (groups, products) = group.map { ($0.subscriptionGroups ?? [], $0.products ?? []) } ?? (subscriptionGroups, self.products)
        return entitlement.subscriptionGroupID.map(groups.contains) == true || products.contains(entitlement.productID)
    }
}

/// taool's answer for the app's access groups: its signed statement of them (`AccessFile`), which is all TaoolKit reads.
struct SignedAccessFile: Decodable, Sendable, Equatable {
    var signed: String?
}

/// The app's access groups as taool's signed statement says them (`KitSignature`), the same for every device: each by its
/// key and the keys it had before, with what unlocks it, the groups that also unlock it already worked in; for the
/// account's key and the app's bundle ID, from when taool signed it. Signed, so no one who owns a cheaper product rewrites
/// it to unlock more with that. Only what the app sells, nothing about its users.
struct AccessFile: Decodable, Sendable, Equatable {
    let key: String
    let bundleId: String
    /// When taool signed it: a device never goes back to an older one than the one it keeps.
    let issuedAt: Date
    /// None before any is made.
    var groups: [Group]?

    static let type = "taool-access"

    /// What `statement` says, when taool signed it (one of `keys`); nil otherwise.
    static func verified(_ statement: String, keys: [String: String]) -> AccessFile? {
        KitSignature.payload(of: statement, type: type, keys: keys).flatMap { try? Kit.decoder.decode(AccessFile.self, from: $0) }
    }

    /// Whether it's this app's: the account's key and the app's bundle ID, as the modifiers pass them.
    func isFor(key: String, bundleID: String?) -> Bool {
        self.key == key && bundleId == bundleID
    }

    struct Group: Decodable, Sendable, Equatable {
        let key: String
        /// The keys it had before a rename, which builds already out still check.
        var pastKeys: [String]?
        /// Apple's subscription group IDs all of whose subscriptions unlock it.
        var subscriptionGroups: [String]?
        /// Every product that unlocks it: lifetime purchases, a group's subscriptions from a level up, and a whole group's
        /// subscriptions too, so a grant of one counts.
        var products: [String]?
    }

    /// Each group by its key and its past keys, a key before another group's past key.
    var byKey: [String: Group] {
        var byKey: [String: Group] = [:]
        for group in groups ?? [] where byKey[group.key] == nil { byKey[group.key] = group }
        for group in groups ?? [] {
            for key in group.pastKeys ?? [] where byKey[key] == nil { byKey[key] = group }
        }
        return byKey
    }
}
