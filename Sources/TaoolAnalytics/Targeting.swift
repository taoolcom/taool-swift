// Copyright (c) 2026 Primetic
// SPDX-License-Identifier: MIT
// TaoolKit: https://taool.com/docs

import Foundation
import StoreKit
import TaoolCore

/// What a targeting condition compares, as taool sends it with a flag's rules (TaoolFlags) and an announcement's audience
/// (TaoolAnnouncements): an attribute or operator this version doesn't know never holds, so a rule from a newer taool is passed
/// over rather than guessed at.
package struct TargetCondition: Codable, Sendable, Equatable {
    package let attribute: String
    package let op: String
    package let values: [String]

    package init(attribute: String, op: String, values: [String]) {
        (self.attribute, self.op, self.values) = (attribute, op, values)
    }
}

/// What the device knows about itself for targeting: read where it runs, never sent for it.
package struct TargetFacts: Codable, Sendable, Equatable {
    /// StoreKit's appTransactionID: the same for this Apple Account on every device and after a reinstall.
    package var appTransactionID: String?
    /// The app's own ID for whoever's signed in (`Targeting.canonical`), which a percentage goes by when there is one, as a
    /// server does; never kept, set from who's signed in as the values are worked out.
    package var userID: String?
    /// A TestFlight or development build, as StoreKit says.
    package var isTestBuild = false
    package var appVersion: String?
    package var osVersion: String?
    /// "phone", "pad", "mac", "watch", "vision" or "tv", whose OS an OS version rule can name.
    package var deviceKind: String?
    /// The App Store country, as StoreKit names it ("SWE").
    package var territory: String?
    /// The language the app runs in ("en", "pt-BR").
    package var language: String?
    /// When this Apple Account first downloaded the app; App Store builds only (`AppTransactionFacts.downloadedAt`), so a
    /// new users rule matches no one in TestFlight.
    package var downloadedAt: Date?
    /// The products that give access now (`Targeting.products`).
    package var products: Set<String> = []
    /// Where the user stands with what they bought (`Targeting.standing`), Family Sharing too, never a grant: a subscriber
    /// right now, past any free trial, and the non-consumables they have now, of which a paying rule counts those it names
    /// (the lifetime purchases in the app's access groups); nil until read.
    package var subscriber: Bool?
    package var nonConsumables: Set<String>?
    /// The milestones this Apple Account reached, lowercased: taool's answer, on any of its devices, and what this device
    /// recorded (`FlagStore.values`, `AnnouncementState.facts(recorded:checksIn:)`). Nil where the device can't know (analytics
    /// off), when a milestone rule can't say.
    package var milestones: Set<String>?

    package init(appTransactionID: String? = nil, userID: String? = nil, isTestBuild: Bool = false, appVersion: String? = nil,
                 osVersion: String? = nil, deviceKind: String? = nil, territory: String? = nil, language: String? = nil,
                 downloadedAt: Date? = nil, products: Set<String> = [], milestones: Set<String>? = nil) {
        (self.appTransactionID, self.userID, self.isTestBuild, self.appVersion, self.osVersion) =
            (appTransactionID, userID, isTestBuild, appVersion, osVersion)
        (self.deviceKind, self.territory, self.language, self.downloadedAt, self.products) =
            (deviceKind, territory, language, downloadedAt, products)
        self.milestones = milestones
    }

    /// What's kept on the device: what StoreKit says, which takes a moment at launch or may not come. Never the user ID,
    /// which is whoever's signed in now, nor the running app's version, OS, kind of device and language, read as it
    /// launches (`readRunningApp`), so an update's version applies from the first screen.
    private enum CodingKeys: String, CodingKey {
        case appTransactionID, isTestBuild, territory, downloadedAt, products, subscriber, nonConsumables
    }

    /// What was just read, with what's known from before where StoreKit didn't answer (offline, or before it can say):
    /// the Apple Account, with its download date, and the storefront. Never forgotten for a read that failed, which would
    /// take the user out of every percentage until the next. Never the environment, which is the build's: the App Store's
    /// install of the build TestFlight had isn't TestFlight.
    package func keepingKnown(from previous: TargetFacts) -> TargetFacts {
        var facts = self
        if facts.appTransactionID == nil {
            facts.appTransactionID = previous.appTransactionID
            facts.downloadedAt = previous.downloadedAt
        }
        if facts.territory == nil { facts.territory = previous.territory }
        return facts
    }

    /// The running app's own facts, which never wait: its version, OS, kind of device and language.
    @MainActor package mutating func readRunningApp() {
        (appVersion, osVersion, deviceKind, language) = (RunningApp.version, RunningApp.osVersion, RunningApp.deviceKind, RunningApp.language)
    }

    /// What the device knows about itself, read as the check-in reads it (`DeviceFacts`), so a rule and the taool app's
    /// view of the user see the same.
    @MainActor package static func device() async -> TargetFacts {
        // Neither waits on the other: both ask StoreKit.
        async let territory = DeviceFacts.storefront()
        async let appTransaction = AppTransactionFacts.read()
        var facts = TargetFacts()
        facts.readRunningApp()
        facts.territory = await territory
        if let transaction = await appTransaction {
            (facts.appTransactionID, facts.isTestBuild, facts.downloadedAt) = (transaction.id, transaction.isTestBuild, transaction.downloadedAt)
        }
        return facts
    }
}

/// Targeting rules' conditions, worked out alike for a flag's rules and an announcement's audience.
package enum Targeting {
    /// Every condition holds.
    package static func matches(_ conditions: [TargetCondition], _ facts: TargetFacts) -> Bool {
        conditions.allSatisfy { holds($0, facts) }
    }

    /// Whether any condition asks what the user has bought, which only then is read from StoreKit.
    package static func asksForProducts(_ conditions: [TargetCondition]) -> Bool {
        conditions.contains { $0.attribute == "subscribed" }
    }

    /// Whether any condition asks whether the user is a subscriber or paying, which only then is read from StoreKit.
    package static func asksStanding(_ conditions: [TargetCondition]) -> Bool {
        conditions.contains { $0.attribute == "subscriber" || $0.attribute == "paying" }
    }

    /// Whether any condition asks what milestones the user reached, which the check-in answers.
    package static func asksMilestones(_ conditions: [TargetCondition]) -> Bool {
        conditions.contains { $0.attribute == "milestone" }
    }

    private static func holds(_ condition: TargetCondition, _ facts: TargetFacts) -> Bool {
        let values = condition.values
        switch (condition.attribute, condition.op) {
        case ("appversion", "atleast"), ("appversion", "below"), ("osversion", "atleast"), ("osversion", "below"):
            let (version, wanted) = condition.attribute == "appversion"
                ? (facts.appVersion, values.first)
                : (facts.osVersion, osVersion(for: facts.deviceKind, in: values))
            guard let version, let wanted else { return false }
            let isOlder = Versions.compare(version, wanted) == .orderedAscending
            return condition.op == "atleast" ? !isOlder : isOlder
        case ("device", "in"), ("device", "notin"), ("country", "in"), ("country", "notin"):
            let fact = condition.attribute == "device" ? facts.deviceKind : facts.territory
            return isIn(fact, values, op: condition.op) { $0.caseInsensitiveCompare($1) == .orderedSame }
        case ("language", "in"), ("language", "notin"):
            // "en" is English wherever: "en", "en-GB".
            return isIn(facts.language, values, op: condition.op) { language, value in
                language.caseInsensitiveCompare(value) == .orderedSame || language.lowercased().hasPrefix(value.lowercased() + "-")
            }
        case ("downloaded", "onorafter"), ("downloaded", "before"):
            guard let downloaded = facts.downloadedAt, let day = values.first.flatMap(utcDay) else { return false }
            return condition.op == "onorafter" ? downloaded >= day : downloaded < day
        case ("subscribed", "is"), ("subscribed", "isnot"):
            let has = values.isEmpty ? !facts.products.isEmpty : values.contains(where: facts.products.contains)
            return condition.op == "is" ? has : !has
        case ("subscriber", "is"), ("subscriber", "isnot"), ("paying", "is"), ("paying", "isnot"):
            // Neither before StoreKit has said.
            guard let holds = condition.attribute == "subscriber" ? facts.subscriber : paying(values, facts) else { return false }
            return condition.op == "is" ? holds : !holds
        case ("milestone", "is"), ("milestone", "isnot"):
            // Reached any of the names, whatever their case; neither while the device can't know (analytics off).
            guard let reached = facts.milestones else { return false }
            let has = values.contains { reached.contains($0.lowercased()) }
            return condition.op == "is" ? has : !has
        default:
            return false
        }
    }

    /// Paying: a subscriber, or with a non-consumable the condition names (taool fills in the lifetime purchases the app's
    /// access groups unlock); naming none, a subscriber alone, so a Remove Ads or a sticker pack never counts. Nil while
    /// StoreKit hasn't said.
    private static func paying(_ values: [String], _ facts: TargetFacts) -> Bool? {
        guard let subscriber = facts.subscriber else { return nil }
        guard !subscriber, !values.isEmpty else { return subscriber }
        return facts.nonConsumables.map { owned in values.contains(where: owned.contains) }
    }

    /// In (or not in, for `notin`) the list; never either while the device doesn't know the fact.
    private static func isIn(_ fact: String?, _ values: [String], op: String, same: (String, String) -> Bool) -> Bool {
        guard let fact else { return false }
        return values.contains { same(fact, $0) } == (op == "in")
    }

    /// A user ID as taool's server writes it, so both hash the same text: trimmed, and a UUID lowercase with its dashes,
    /// whatever form the app passed it in; nil for none.
    package static func canonical(_ userID: String?) -> String? {
        guard let id = Kit.userID(userID) else { return nil }
        return Kit.uuid(id).map { $0.uuidString.lowercased() } ?? id
    }

    /// The version an OS version rule asks of a device of this kind: its own kind's where the rule names one ("pad:18.0",
    /// iPadOS 18), else any Apple OS's ("26.0", 26 or later), as a platform's own wins over Swift's `anyAppleOS`; nil when
    /// it names neither.
    package static func osVersion(for kind: String?, in values: [String]) -> String? {
        var any: String?
        for value in values {
            let parts = value.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
            if parts.count == 1 { any = value } else if String(parts[0]) == kind { return String(parts[1]) }
        }
        return any
    }

    /// The start of a UTC day written "2026-10-15".
    private static func utcDay(_ text: String) -> Date? {
        try? Date.ISO8601FormatStyle(timeZone: .gmt).year().month().day().parse(text)
    }

    /// Where this Apple Account stands, its own purchases or a family member's (Family Sharing), as an audience asks the
    /// users who stayed, though taool's counts leave family members out: a subscriber, with an auto-renewable subscription
    /// right now past its free trial (a paid introductory offer counts), for a subscriber rule and a paying one; and the
    /// non-consumables it has, which a paying rule counts where it names them. Never a grant of taool's, which StoreKit
    /// never has.
    @MainActor package static func standing() async -> (subscriber: Bool, nonConsumables: Set<String>) {
        var standing = (subscriber: false, nonConsumables: Set<String>())
        for await result in Transaction.currentEntitlements {
            guard case .verified(let transaction) = result, transaction.revocationDate == nil else { continue }
            switch transaction.productType {
            case .autoRenewable where !isFreeTrial(transaction): standing.subscriber = true
            case .nonConsumable: standing.nonConsumables.insert(transaction.productID)
            default: continue
            }
        }
        return standing
    }

    /// In a free trial: Transaction.offer's, or before it, an introductory offer at no price.
    private static func isFreeTrial(_ transaction: Transaction) -> Bool {
        guard #available(iOS 17.2, macOS 14.2, tvOS 17.2, watchOS 10.2, visionOS 1.1, *) else {
            return transaction.offerType == .introductory && transaction.price == 0
        }
        return transaction.offer?.paymentMode == .freeTrial
    }

    /// The products that give access now, for a subscribed rule: in an app with TaoolPurchases, its own once it has read
    /// StoreKit, so taool's grants count too and a rule goes by what the app gives; else what StoreKit says.
    @MainActor package static func products(checkIns: CheckIns) async -> Set<String> {
        if let access = checkIns.accessProducts { return access }
        var products = Set<String>()
        for await result in Transaction.currentEntitlements {
            // A non-renewing subscription stays here after it ends, so it gives nothing, as in TaoolPurchases.
            if case .verified(let transaction) = result, transaction.revocationDate == nil, transaction.productType != .nonRenewable {
                products.insert(transaction.productID)
            }
        }
        return products
    }
}
