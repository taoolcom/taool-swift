// Copyright (c) 2026 Primetic
// SPDX-License-Identifier: MIT
// TaoolKit: https://taool.com/docs

import Foundation
import TaoolAnalytics
import TaoolCore

/// taool's signed statement of the grants an Apple Account has (`KitSignature`), which is all that gives a grant's access:
/// for the account's key and the app's bundle ID, the Apple Account by its appTransactionID, carrying back the nonce of the
/// check-in it answered, from when taool signed it until `validUntil`. A grant can't be added to taool's answer on its way
/// or to what the device keeps, handed to another Apple Account, or kept past `validUntil` by keeping taool out of reach.
struct GrantsStatement: Decodable, Sendable, Equatable {
    let key: String
    let bundleId: String
    let appTransactionId: String
    let nonce: String
    let grants: [Grant]
    let issuedAt: Date
    /// How long it holds without a newer one: a check-in brings one each time, so only a device that stays out of reach
    /// gets here.
    let validUntil: Date

    static let type = "taool-grants"

    /// What `statement` says, when taool signed it (one of `keys`); nil otherwise.
    static func verified(_ statement: String, keys: [String: String]) -> GrantsStatement? {
        KitSignature.payload(of: statement, type: type, keys: keys).flatMap { try? Kit.decoder.decode(GrantsStatement.self, from: $0) }
    }

    /// Whether it's this app's and this Apple Account's, each checked once known: `app` from the first modifier, `account`
    /// once StoreKit has said this launch. Until then what was kept stands, for the moment it takes.
    func isFor(app: (key: String, bundleID: String?)?, account: String?) -> Bool {
        (app.map { $0.key == key && $0.bundleID == bundleId } ?? true) && (account.map { $0 == appTransactionId } ?? true)
    }

    /// Its grants still running at `now`, none once it's past `validUntil`: by the device's clock, never taken as earlier
    /// than when taool signed it, so a clock set back keeps nothing.
    func running(at now: Date) -> [Grant] {
        let now = max(now, issuedAt)
        guard now < validUntil else { return [] }
        return grants.filter { $0.expirationDate.map { $0 > now } ?? true }
    }
}
