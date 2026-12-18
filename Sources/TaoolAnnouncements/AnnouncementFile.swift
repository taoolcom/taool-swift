// Copyright (c) 2026 Primetic
// SPDX-License-Identifier: MIT
// TaoolKit: https://taool.com/docs

import Foundation
import TaoolAnalytics
import TaoolCore

/// The app's announcements as taool sends them, the same for every device: those published and not yet ended, in the order
/// they started. Each device picks the one it shows (`AnnouncementFile.due`).
struct AnnouncementFile: Codable, Sendable, Equatable {
    var announcements: [Announcement]

    struct Announcement: Codable, Sendable, Equatable {
        /// Random, made with the announcement: how a device remembers it showed, and counts it.
        let id: String
        /// "banner", "sheet" or "custom"; a style this version doesn't know is never shown.
        let style: String
        let title: String
        var body: String?
        var button: Button?
        /// When it starts and ends, nil for at once and until it's ended in the taool app.
        var from: Date?
        var until: Date?
        /// Its audience: every condition holds, as a flag's rule's do (`Targeting`); nil for everyone.
        var when: [TargetCondition]?
    }

    /// An announcement's button: a link it opens, or with none, a button that closes it.
    struct Button: Codable, Sendable, Equatable {
        let title: String
        var url: URL?
    }

    /// The announcements that could still show on this device: not shown yet, between their dates, of a style it knows.
    func open(seen: [String], now: Date) -> [Announcement] {
        announcements.filter { announcement in
            !seen.contains(announcement.id) && TaoolAnnouncement.Style(rawValue: announcement.style) != nil
                && (announcement.from ?? .distantPast) <= now && now < (announcement.until ?? .distantFuture)
        }
    }

    /// The announcement this device shows now: the first that could, whose audience it's in.
    func due(seen: [String], facts: TargetFacts, now: Date) -> Announcement? {
        open(seen: seen, now: now).first { Targeting.matches($0.when ?? [], facts) }
    }

    /// What `announcements`' audiences need read: what the device knows about itself, for any audience at all, from StoreKit
    /// what the user has bought and where they stand (a subscriber, paying), for one that asks it, and from taool the milestones they reached, for
    /// one that asks those.
    static func needs(_ announcements: [Announcement]) -> (facts: Bool, products: Bool, standing: Bool, milestones: Bool) {
        (announcements.contains { !($0.when ?? []).isEmpty }, announcements.contains { Targeting.asksForProducts($0.when ?? []) },
         announcements.contains { Targeting.asksStanding($0.when ?? []) }, announcements.contains { Targeting.asksMilestones($0.when ?? []) })
    }
}

/// What TaoolAnnouncements keeps on the device between launches: the announcements as taool last sent them, those this device has
/// shown (each shows once), what it last knew about itself for their audiences, and the counts waiting for the check-in.
struct AnnouncementState: FileState, Equatable {
    var file: AnnouncementFile?
    /// When taool last answered, `RefreshSchedule`'s.
    var fetchedAt: Date?
    var seen: [String] = []
    var facts = TargetFacts()
    /// The milestones this device's Apple Account reached on any of its devices, as taool last answered; nil until it has.
    var milestones: ReachedMilestones?
    var shownToSend: [String] = []
    var tappedToSend: [String] = []
    /// The app version taool was last told has a design of its own for the Custom style (`AnnouncementStore.drawsCustom`),
    /// so each version says it once from this device; nil until one has.
    var customSentFor: String?

    /// What an audience goes by: what the device knows, with a milestone condition going by taool's answer for this Apple
    /// Account and what this device recorded (`recorded`, TaoolMilestones'), never without the check-in (`checksIn`), as
    /// TaoolFlags' rules do.
    func facts(recorded: Set<String>, checksIn: Bool) -> TargetFacts {
        var facts = facts
        let heard = milestones.flatMap { $0.account == facts.appTransactionID ? $0.names : nil } ?? []
        facts.milestones = checksIn ? heard.union(recorded) : nil
        return facts
    }

    /// How long a file taool sent is shown from while it can't be reached.
    static let keptFor: TimeInterval = 24 * 60 * 60
    /// Announcements remembered as shown at most: long past those any file still has.
    static let maxSeen = 200
    /// Counts kept waiting at most, a device offline for months sending its last.
    static let maxWaiting = 50

    mutating func shown(_ id: String, counted: Bool) {
        seen = Array((seen.filter { $0 != id } + [id]).suffix(Self.maxSeen))
        if counted, !shownToSend.contains(id) { shownToSend = Array((shownToSend + [id]).suffix(Self.maxWaiting)) }
    }

    mutating func tapped(_ id: String) {
        if !tappedToSend.contains(id) { tappedToSend = Array((tappedToSend + [id]).suffix(Self.maxWaiting)) }
    }
}

extension StateFile where State == AnnouncementState {
    static var standard: StateFile { inAppSupport("announcements.json") }
}

extension TaoolAnnouncement {
    init?(_ announcement: AnnouncementFile.Announcement) {
        guard let style = Style(rawValue: announcement.style) else { return nil }
        let body = announcement.body?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.init(id: announcement.id, style: style, title: announcement.title, body: body?.isEmpty == false ? body : nil,
                  button: announcement.button.map { Button(title: $0.title, url: $0.url) })
    }
}
