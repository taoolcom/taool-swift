// Copyright (c) 2026 Primetic
// SPDX-License-Identifier: MIT
// TaoolKit: https://taool.com/docs

import Foundation
import TaoolAnalytics
import TaoolCore

/// When and how the app asks for a rating, as set in the taool app: one file for every device of the app, and nothing else.
/// None asks until the device has heard from taool, nor while the developer hasn't turned it on there, so no rule in the
/// code and none of TaoolKit's own ever asks someone the developer's audience leaves out. Each number is kept within its
/// limits, so no file can ask in the first day or the first session.
struct RatingRules: Codable, Sendable, Equatable {
    /// Turned off in the taool app, or never turned on: nothing asks, whatever the moment.
    var off: Bool?
    /// The app's App Store ID, whose page for writing a review the banner and `ReviewLink` open.
    var appId: UInt64?
    /// How it asks: "banner" for TaoolKit's banner, left out for the App Store's prompt (`way`).
    var ask: String?
    /// The moments that ask, by name; nil for every moment the app records.
    var moments: [String]?
    /// Days since the app was first downloaded (or first ran with TaoolRatings, where StoreKit can't say).
    var days: Int?
    /// Sessions the app has had on this device: launches, and coming back after half an hour away.
    var sessions: Int?
    /// New versions since the last ask before another: 1 for every version.
    var versions: Int?
    /// Who's asked: every condition holds (`Targeting`), as an announcement's audience's do; nil for everyone.
    var when: [TargetCondition]?
    /// Versions nothing asks in: the app's ratings since them are dropping (the taool app's Pause When Ratings Drop).
    var paused: [String]?

    /// What the taool app starts a new app's rules with, for a file that leaves a number out.
    static let defaultDays = 3, defaultSessions = 3, defaultVersions = 1

    /// The fewest and most each number may be: never the first day or before a second session.
    static let dayLimits = 1...365
    static let sessionLimits = 2...100
    static let versionLimits = 1...10

    var minimumDays: Int { clamp(days ?? Self.defaultDays, Self.dayLimits) }
    var minimumSessions: Int { clamp(sessions ?? Self.defaultSessions, Self.sessionLimits) }
    var versionsBetween: Int { clamp(versions ?? Self.defaultVersions, Self.versionLimits) }

    /// How it asks; nil for a way this version of TaoolKit doesn't know, which never asks rather than guessing.
    var way: RatingWay? {
        guard let ask else { return .prompt }
        return RatingWay(rawValue: ask)
    }

    /// Asking at all: turned on, in a way this version knows.
    var isOn: Bool { off != true && way != nil }

    /// Whether `moment` may ask: every moment while the list is left out.
    func counts(_ moment: String) -> Bool {
        isOn && (moments?.contains(moment) ?? true)
    }

    private func clamp(_ value: Int, _ limits: ClosedRange<Int>) -> Int {
        min(max(value, limits.lowerBound), limits.upperBound)
    }
}

/// How the app asks for a rating, picked in the taool app.
enum RatingWay: String, Sendable, Equatable {
    /// The App Store's prompt, which Apple shows or doesn't.
    case prompt
    /// TaoolKit's banner, whose Rate opens the App Store's page for writing a review.
    case banner
}

/// What TaoolRatings keeps on the device between launches: the rules as taool last sent them, what they're checked
/// against (when the app first ran, its sessions, the versions it has run, the asks of the last year, the last error the
/// app reported, what the device knows about itself for an audience, the banner's answer), and what's waiting to ride
/// with the next check-in.
struct RatingState: FileState, Equatable {
    var rules: RatingRules?
    /// When taool last answered for the rules, `RefreshSchedule`'s.
    var rulesFetchedAt: Date?
    /// When TaoolRatings first ran here: the install's age where StoreKit gives no download date (TestFlight, Xcode).
    var firstRunAt: Date?
    var sessions = 0
    /// The app's versions this device has run, the latest last.
    var versions: [String] = []
    /// The version the last ask came in, and every ask of the last `RatingPolicy.year`.
    var askedVersion: String?
    var askedAt: [Date] = []
    /// When the app last reported an error.
    var errorAt: Date?
    /// What the device last knew about itself, for an audience and for whose Apple Account this is.
    var facts = TargetFacts()
    /// The milestones this device's Apple Account reached on any of its devices, as taool last answered; nil until it has.
    var milestones: ReachedMilestones?
    /// When the banner was answered on this device, Rate or its close button: it never asks here again.
    var answeredAt: Date?
    /// Apple Accounts taool says answered the banner on another device, by their appTransactionID.
    var answeredAccounts: [String] = []
    /// Asks, answers and `ReviewLink` taps not yet told to taool, and moments this device has recorded but not yet told of.
    var asksToSend: [CheckInReport.Ratings.Ask] = []
    var answersToSend: [CheckInReport.Ratings.Answer] = []
    var linksToSend: [Date] = []
    var momentsToSend: [String] = []
    /// Moments told of already, so each name goes once from this device.
    var momentsSent: [String] = []

    static let maxVersions = 20
    /// Moments told of at most, as many as taool keeps for an app: past it a new name isn't told, so none is told twice.
    static let maxMoments = 100
    /// Apple Accounts kept as having answered: a device has one, or a few once shared.
    static let maxAccounts = 10

    /// A version this device runs now, kept once.
    mutating func ran(_ version: String) {
        guard versions.last != version else { return }
        versions = Array((versions.filter { $0 != version } + [version]).suffix(Self.maxVersions))
    }

    /// A moment the app recorded, queued for taool the first time.
    mutating func recorded(_ moment: String) {
        guard !momentsSent.contains(moment), !momentsToSend.contains(moment), momentsSent.count + momentsToSend.count < Self.maxMoments
        else { return }
        momentsToSend.append(moment)
    }

    /// The banner was answered, here or (`account`) on another of this Apple Account's devices: it never asks again.
    func answered(account: String?) -> Bool {
        answeredAt != nil || account.map(answeredAccounts.contains) == true
    }

    /// What an audience goes by: what the device knows, with a milestone condition going by taool's answer for this Apple
    /// Account and what this device recorded (`recorded`, TaoolMilestones'), never without the check-in (`checksIn`), as a
    /// announcement's audience does.
    func facts(recorded: Set<String>, checksIn: Bool) -> TargetFacts {
        var facts = facts
        let heard = milestones.flatMap { $0.account == facts.appTransactionID ? $0.names : nil } ?? []
        facts.milestones = checksIn ? heard.union(recorded) : nil
        return facts
    }
}

extension StateFile where State == RatingState {
    static var standard: StateFile { inAppSupport("ratings.json") }
}

/// Whether a moment asks for a rating now: the rules, and TaoolKit's own limits on top, which no rule changes.
enum RatingPolicy {
    /// Apple shows the prompt at most three times in 365 days, so TaoolKit never asks a fourth, by its banner either.
    static let year: TimeInterval = 365 * 24 * 60 * 60
    static let maxAsksAYear = 3
    /// An error the app reported holds asks for the rest of the session and a day.
    static let afterError: TimeInterval = 24 * 60 * 60
    /// Away longer than this, and coming back is a new session.
    static let sessionGap: TimeInterval = 30 * 60

    /// Why `moment` doesn't ask now, nil when it does. `facts`: what the audience goes by, and whose Apple Account this is;
    /// `installedAt`: when the app was first downloaded, or first ran here; `errorThisSession`: the app reported one since
    /// it last came to the foreground; `updateAvailable`: TaoolUpdates knows a newer version; `debugBuild`: a DEBUG build,
    /// where the days and sessions never hold it back, so its prompt can be checked on a fresh install.
    static func holdback(_ moment: String, rules: RatingRules?, state: RatingState, facts: TargetFacts, version: String?,
                         installedAt: Date?, errorThisSession: Bool, updateAvailable: Bool = false, debugBuild: Bool = false,
                         now: Date) -> Holdback? {
        guard let rules, rules.counts(moment) else { return .rules }
        if state.answered(account: facts.appTransactionID) { return .answered }
        if let version, rules.paused?.contains(version) == true { return .paused }
        if updateAvailable { return .update }
        guard Targeting.matches(rules.when ?? [], facts) else { return .audience }
        if errorThisSession { return .error }
        if let errorAt = state.errorAt, now.timeIntervalSince(errorAt) < afterError, errorAt <= now { return .error }
        if !debugBuild {
            guard let installedAt, now.timeIntervalSince(installedAt) >= TimeInterval(rules.minimumDays) * 24 * 60 * 60 else { return .tooNew }
            guard state.sessions >= rules.minimumSessions else { return .tooNew }
        }
        guard let version else { return .version }
        if let asked = state.askedVersion {
            guard asked != version else { return .version }
            // The versions run since the one asked in, this one included; all of them when it's no longer kept.
            let since = state.versions.lastIndex(of: asked).map { state.versions.count - 1 - $0 } ?? state.versions.count
            guard since >= rules.versionsBetween else { return .version }
        }
        guard state.askedAt.count(where: { now.timeIntervalSince($0) < year && $0 <= now }) < maxAsksAYear else { return .yearly }
        return nil
    }

    enum Holdback: Equatable {
        /// No rules from taool yet, turned off, or they leave the moment out.
        case rules
        /// The banner was answered, on this device or another of this Apple Account's.
        case answered
        /// The app's ratings are dropping since this version.
        case paused
        /// A newer version is out.
        case update
        /// The audience leaves this user out.
        case audience
        /// After an error.
        case error
        /// Too soon after install, or too few sessions.
        case tooNew
        /// Asked in this version already, or not enough versions since.
        case version
        /// Asked as often as Apple allows in a year.
        case yearly
    }
}
