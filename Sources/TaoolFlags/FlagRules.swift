// Copyright (c) 2026 Primetic
// SPDX-License-Identifier: MIT
// TaoolKit: https://taool.com/docs

import Foundation
import TaoolAnalytics
import TaoolCore

/// The app's flags as taool sends them, each one's value worked out on the device (`FlagRules.value`).
struct FlagFile: Codable, Sendable, Equatable {
    var flags: [Flag]
    /// How many seconds the flags are asked for again after.
    var interval: Int?
    /// Users are picked for the app's flags, whose values only the check-in brings.
    var picked: Bool?

    /// Whether a rule asks what the user has bought, which only then is read from StoreKit.
    var asksForProducts: Bool { asks(Targeting.asksForProducts) }

    /// Whether a rule asks what milestones the user reached, which the check-in answers.
    var asksMilestones: Bool { asks(Targeting.asksMilestones) }

    private func asks(_ asks: ([Condition]) -> Bool) -> Bool {
        flags.contains { $0.rules?.contains { asks($0.when) } ?? false }
    }

    struct Flag: Codable, Sendable, Equatable {
        let key: String
        /// What a user's place in the flag's percentages is worked out with, the same on every device.
        let salt: String
        /// Turned off for everyone in the taool app: its default, whatever else says, the users picked and TestFlight included.
        var off: Bool?
        var rules: [Rule]?
        /// The App Store's value, for everyone no rule picks.
        let serve: Serve
        /// Its value in TestFlight and development builds; nil for the App Store's.
        var testFlight: Serve?
        /// What it gives turned off, and a percentage's others: false for a flag that's on or off, else the developer's.
        var defaultValue: JSONValue?

        private enum CodingKeys: String, CodingKey {
            case key, salt, off, rules, serve, testFlight
            case defaultValue = "default"
        }
    }

    /// A value for everyone; with `percent`, `value` for that share of users and `otherwise` for the rest; with `steps`, a
    /// rollout climbing on its own, each step's percentage from its time, held at `pausedAt`.
    struct Serve: Codable, Sendable, Equatable {
        let value: JSONValue
        var otherwise: JSONValue?
        var percent: Int?
        var steps: [Step]?
        var pausedAt: Date?
    }

    struct Step: Codable, Sendable, Equatable {
        let percent: Int
        let at: Date
    }

    /// When all its conditions hold, its own value.
    struct Rule: Codable, Sendable, Equatable {
        let when: [Condition]
        let serve: Serve
    }

    /// A rule's conditions are targeting's, as TaoolAnnouncements' audiences are (`Targeting`).
    typealias Condition = TargetCondition
}

/// What the device knows about itself for its flags' rules: read where it runs, never sent for them (`TargetFacts`).
typealias FlagFacts = TargetFacts

enum FlagRules {
    /// A flag's percentages are shares of these.
    static let buckets = 10_000

    /// A user's place in a flag's percentages, 0 to 9,999, by the flag's salt, ".", and their ID (the app's user ID, else
    /// the appTransactionID): the same user is in the same place on every device and on the app's server, each flag
    /// orders users its own way, and raising a percentage keeps everyone who was already in.
    static func bucket(salt: String, id: String) -> Int {
        Hash.bucket("\(salt).\(id)", count: buckets)
    }

    /// A value's percentage at `now`: its own, or its rollout's latest step (held where it was paused), 0 before the first.
    static func percent(of serve: FlagFile.Serve, at now: Date) -> Int {
        if let percent = serve.percent { return percent }
        let at = serve.pausedAt.map { min($0, now) } ?? now
        return serve.steps?.last { $0.at <= at }?.percent ?? 0
    }

    /// A flag's value for this user, the first that applies: its default while it's turned off for everyone, which
    /// nothing else overrides; what the developer picked for them; TestFlight's value in a TestFlight or development
    /// build; the first rule that matches; then the App Store's.
    static func value(of flag: FlagFile.Flag, picked: JSONValue?, facts: FlagFacts, now: Date) -> JSONValue {
        let fallback = flag.defaultValue ?? .bool(false)
        if flag.off == true { return fallback }
        if let picked { return picked }
        if facts.isTestBuild, let testFlight = flag.testFlight { return testFlight.value }
        if let rule = flag.rules?.first(where: { matches($0.when, facts) }) {
            return served(rule.serve, salt: flag.salt, fallback: fallback, facts: facts, now: now)
        }
        return served(flag.serve, salt: flag.salt, fallback: fallback, facts: facts, now: now)
    }

    private static func served(_ serve: FlagFile.Serve, salt: String, fallback: JSONValue, facts: FlagFacts, now: Date) -> JSONValue {
        guard serve.percent != nil || serve.steps != nil else { return serve.value }
        let otherwise = serve.otherwise ?? fallback
        let percent = percent(of: serve, at: now)
        // Everyone or no one needs no idea who this is, so a finished rollout reaches users StoreKit can't name too.
        if percent >= 100 { return serve.value }
        if percent <= 0 { return otherwise }
        // The user signed in, as the app's server knows them, else the Apple Account; out of every percentage until there's
        // one, rather than in now and out later.
        guard let user = facts.userID ?? facts.appTransactionID else { return otherwise }
        return bucket(salt: salt, id: user) < percent * (buckets / 100) ? serve.value : otherwise
    }

    static func matches(_ conditions: [FlagFile.Condition], _ facts: FlagFacts) -> Bool {
        Targeting.matches(conditions, facts)
    }

    /// A user ID as taool's server writes it (`Targeting.canonical`).
    static func canonical(_ userID: String?) -> String? {
        Targeting.canonical(userID)
    }

}
