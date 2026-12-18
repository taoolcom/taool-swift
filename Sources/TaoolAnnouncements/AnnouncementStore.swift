// Copyright (c) 2026 Primetic
// SPDX-License-Identifier: MIT
// TaoolKit: https://taool.com/docs

import Foundation
import Observation
import os
import TaoolAnalytics
import TaoolCore

/// The app's announcements on this device: the file from taool (asked for at each launch, then at most hourly,
/// `RefreshSchedule`; kept for when taool can't be reached, for a day, `AnnouncementState.keptFor`), the announcement due as of when
/// the app last came to the foreground, once this launch has asked taool (`due`), and the one a scene shows (`presented`). One shows a launch at most, and
/// each once on this device. Shown and tapped ride with the next check-in (`CheckInRider`), never a request of their own.
@MainActor @Observable
final class AnnouncementStore: CheckInRider {
    /// The one TaoolAnnouncements uses.
    static let shared = AnnouncementStore()

    /// The announcement due now, worked out as the app comes to the foreground; nil once one showed this launch.
    private(set) var due: TaoolAnnouncement?
    /// The announcement a scene shows now, and which scene: only that one draws it.
    private(set) var presented: (announcement: TaoolAnnouncement, scene: UUID)?

    /// The app has a design of its own for the Custom style (`.taoolAnnouncements(key:mode: .custom)`): a Custom
    /// announcement waits for `TaoolAnnouncements.Custom`, and taool is told this version has one. Set before any view reads it.
    @ObservationIgnored var drawsCustom = false
    @ObservationIgnored private var notedUndeclared = false
    /// The running app's version, which taool is told once has a design of its own.
    private let appVersion: String

    @ObservationIgnored private var state: AnnouncementState
    @ObservationIgnored private var saved: AnnouncementState
    private let file: StateFile<AnnouncementState>
    private let announcementsFile: KitFile.Fetcher<AnnouncementFile>
    private let checkIns: CheckIns
    private let readFacts: @MainActor () async -> TargetFacts
    @ObservationIgnored private var scenes = ScenesInUse()
    /// An announcement showed this launch: no other until the next.
    @ObservationIgnored private var shownThisLaunch = false
    /// When the app last came to the foreground, what the announcement due is worked out as of.
    @ObservationIgnored private var activeAt: Date?
    /// This launch asked taool for the milestones an audience needs.
    @ObservationIgnored private var askedMilestones = false
    @ObservationIgnored private var refreshing: Task<Void, Never>?
    private let log = Logger(subsystem: "TaoolKit", category: "announcements")

    /// Counts a check-in carries at most of each; the rest wait for the next.
    static let maxSent = 20

    init(file: StateFile<AnnouncementState> = .standard, session: URLSession = Kit.session, baseURL: URL = Kit.baseURL,
         checkIns: CheckIns = .shared, appVersion: String? = RunningApp.version,
         readFacts: @escaping @MainActor () async -> TargetFacts = { await TargetFacts.device() }) {
        self.file = file
        self.appVersion = appVersion ?? ""
        announcementsFile = .init(AnnouncementFile.self, path: "v1/announcements", session: session, baseURL: baseURL)
        self.checkIns = checkIns
        self.readFacts = readFacts
        state = file.read() ?? AnnouncementState()
        state.facts.readRunningApp()
        saved = state
    }

    /// What the app shows or could: the one shown, else the one due.
    var current: TaoolAnnouncement? { presented?.announcement ?? due }

    /// The announcement `scene` shows, nil while it shows none.
    func shown(in scene: UUID) -> TaoolAnnouncement? {
        presented?.scene == scene ? presented?.announcement : nil
    }

    /// `TaoolAnnouncements.Custom` draws it, in the app's own design: a Custom one in an app that has that view. Any other,
    /// and a Custom one in an app without it (as a banner), is the modifier's.
    func isAppDrawn(_ announcement: TaoolAnnouncement) -> Bool {
        announcement.style == .custom && drawsCustom
    }

    /// `TaoolAnnouncements.Custom` is in an app whose modifier doesn't say so: it draws nothing, said once.
    func noteUndeclaredCustom() {
        guard !notedUndeclared else { return }
        notedUndeclared = true
        log.warning("TaoolAnnouncements.Custom shows nothing until .taoolAnnouncements(key:mode: .custom) says the app has it; a Custom announcement shows as a banner.")
    }

    // MARK: - Scenes

    /// A scene with the modifier became active: the first, as the app comes to the foreground, asks taool when that's
    /// due, reads what the device knows when an announcement's audience needs it, and works out the announcement due again. A call
    /// while one runs waits for it.
    func becameActive(scene: UUID, now: Date = .now) async {
        guard scenes.becameActive(scene) else { return }
        if let refreshing { return await refreshing.value }
        let task = Task { await refresh(now: now) }
        refreshing = task
        await task.value
        refreshing = nil
    }

    func left(scene: UUID) {
        _ = scenes.left(scene)
    }

    /// A scene's modifier going away: what it showed comes down with it, unseen again only if it never showed.
    func sceneGone(_ scene: UUID) {
        if presented?.scene == scene { presented = nil }
    }

    private func refresh(now: Date) async {
        await fetchIfDue(now: now)
        // Read only for announcements that could still show here, and none once one showed this launch.
        let needs = AnnouncementFile.needs(shownThisLaunch ? [] : state.file?.open(seen: state.seen, now: now) ?? [])
        if needs.facts {
            var facts = await readFacts()
            if needs.products { facts.products = await Targeting.products(checkIns: checkIns) }
            if needs.standing { (facts.subscriber, facts.nonConsumables) = await Targeting.standing() }
            state.facts = facts.keepingKnown(from: state.facts)
        } else {
            state.facts.readRunningApp()
        }
        save()
        // A milestone condition before taool has said what this Apple Account reached: asked now, once a launch, so the
        // announcement due goes by its answer rather than waiting for the next check-in.
        if needs.milestones, checkIns.checksIn, !askedMilestones, let account = state.facts.appTransactionID, state.milestones?.account != account {
            askedMilestones = true
            _ = await checkIns.checkIn(.milestone, at: .atOnce)
        }
        activeAt = now
        recompute(now: now)
    }

    // MARK: - Showing

    /// `scene` shows the announcement due, and none other this launch.
    func present(in scene: UUID) {
        guard presented == nil, let announcement = due else { return }
        presented = (announcement, scene)
        shownThisLaunch = true
        due = nil
    }

    /// The announcement presented came on screen: this device's shown from now, and counted. A sheet SwiftUI refused (the app
    /// already showing one of its own) never does, so it's neither, and shows at a later launch.
    func appeared() {
        guard let announcement = presented?.announcement, !state.seen.contains(announcement.id) else { return }
        state.shown(announcement.id, counted: checkIns.checksIn)
        save()
    }

    /// The announcement shown was closed, by its button (`tapped`) or its close button.
    /// Only a button that opens a link counts as tapped: one that only closes it is its close button.
    func close(tapped: Bool) {
        guard let announcement = presented?.announcement else { return }
        if tapped, !announcement.buttonCloses, checkIns.checksIn { state.tapped(announcement.id) }
        presented = nil
        save()
    }

    private func recompute(now: Date) {
        let recorded = checkIns.recordedMilestones(for: state.facts.appTransactionID)
        let next = shownThisLaunch ? nil : Self.due(state, recorded: recorded, checksIn: checkIns.checksIn, now: now)
        if next != due { due = next }
    }

    /// None from a file taool sent over `AnnouncementState.keptFor` ago, so an announcement ended since never shows on a device that's
    /// been offline since; a clock set back doesn't make one fresh.
    static func due(_ state: AnnouncementState, recorded: Set<String> = [], checksIn: Bool = true, now: Date) -> TaoolAnnouncement? {
        guard let fetchedAt = state.fetchedAt, fetchedAt <= now, now.timeIntervalSince(fetchedAt) < AnnouncementState.keptFor else { return nil }
        return state.file?.due(seen: state.seen, facts: state.facts(recorded: recorded, checksIn: checksIn), now: now)
            .flatMap(TaoolAnnouncement.init)
    }

    // MARK: - The check-in

    /// What was counted; that this version has a design of its own for the Custom style, once a version from each device;
    /// and while an audience asks about milestones, the part even with nothing else in it, so taool answers them.
    func ride(_ report: inout CheckInReport) {
        let shown = Array(state.shownToSend.prefix(Self.maxSent)), tapped = Array(state.tappedToSend.prefix(Self.maxSent))
        let custom = drawsCustom && state.customSentFor != appVersion
        guard !shown.isEmpty || !tapped.isEmpty || custom || AnnouncementFile.needs(state.file?.announcements ?? []).milestones else { return }
        report.announcements = .init(shown: shown.isEmpty ? nil : shown, tapped: tapped.isEmpty ? nil : tapped, custom: custom ? true : nil)
    }

    /// Kept for this Apple Account, applying at once for the app coming to the foreground (or this launch's own ask), any
    /// other answer's waiting for the next time it does, so an announcement never pops up in the middle of a screen.
    func heard(_ milestones: ReachedMilestones, transition: Bool) {
        state.milestones = milestones
        save()
        if transition, let activeAt { recompute(now: activeAt) }
    }

    func rode(_ report: CheckInReport) {
        guard let sent = report.announcements else { return }
        state.shownToSend.removeAll(where: (sent.shown ?? []).contains)
        state.tappedToSend.removeAll(where: (sent.tapped ?? []).contains)
        if sent.custom == true { state.customSentFor = appVersion }
        save()
    }

    // MARK: - The file

    /// The announcements from taool, once a launch and then at most hourly; unchanged, offline or not answered, the last ones
    /// stay. An app taool doesn't know for the key has none.
    private func fetchIfDue(now: Date) async {
        guard let answer = await announcementsFile.fetchIfDue(key: checkIns.key, bundleID: checkIns.bundleID, fetchedAt: state.fetchedAt,
                                                         now: now, log: log) else { return }
        if let kept = answer.kept(state.file, now: now) {
            (state.file, state.fetchedAt) = kept
        } else {
            log.info("Couldn't reach taool for the app's announcements; the last ones stay.")
        }
    }

    private func save() {
        guard state != saved else { return }
        file.write(state)
        saved = state
    }
}
