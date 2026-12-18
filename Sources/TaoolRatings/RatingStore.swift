// Copyright (c) 2026 Primetic
// SPDX-License-Identifier: MIT
// TaoolKit: https://taool.com/docs

import Foundation
import Observation
import os
import TaoolAnalytics
import TaoolCore

/// The app's rating prompt on this device: the moments the app records, checked against the rules from taool (asked for
/// at each launch, then at most hourly, `RefreshSchedule`; none ask until it has answered) and what the device has seen
/// (`RatingPolicy`). A moment that may ask shows the App Store's prompt through an active scene with the modifier
/// (`asker(for:_:)`), or makes the banner due (`banner`), which a scene shows; only once either is on screen is the ask
/// counted, so a scene that isn't active never uses up a version's ask. Each ask, the banner's answer and `ReviewLink`'s
/// taps ride with the next check-in (`CheckInRider`), never a request of their own.
@MainActor @Observable
final class RatingStore: CheckInRider {
    /// The one TaoolRatings uses.
    static let shared = RatingStore()

    /// The moment whose banner is due or showing this session, nil while there's none.
    private(set) var banner: String?
    /// The scene showing the banner: only that one draws it.
    private(set) var bannerScene: UUID?

    @ObservationIgnored private var state: RatingState
    @ObservationIgnored private var saved: RatingState
    private let file: StateFile<RatingState>
    private let rulesFile: KitFile.Fetcher<RatingRules>
    private let checkIns: CheckIns
    /// When this Apple Account first downloaded the app, as StoreKit says; nil outside the App Store.
    private let downloadedAt: @MainActor () async -> Date?
    /// What the device knows about itself (`TargetFacts.device`), for an audience and whose Apple Account this is.
    private let readFacts: @MainActor () async -> TargetFacts
    /// The running build's version (`RunningApp.version`).
    private let version: @MainActor () -> String?
    /// A DEBUG build (`RatingPolicy.holdback`'s `debugBuild`).
    private let debugBuild: Bool
    @ObservationIgnored private var scenes = ScenesInUse()
    /// The App Store's prompt, by each scene with the modifier that's active now: an ask shows through one of them.
    @ObservationIgnored private var askers: [UUID: @MainActor () -> Void] = [:]
    /// The app has come to the foreground since it launched: the first time is a session whatever came before.
    @ObservationIgnored private var launched = false
    /// When the app last left this launch, which a session counts from; a launch is a session whatever came before.
    @ObservationIgnored private var leftAt: Date?
    @ObservationIgnored private var errorThisSession = false
    /// The banner due came on screen, so it's counted.
    @ObservationIgnored private var bannerCounted = false
    /// This launch asked taool for the milestones an audience needs.
    @ObservationIgnored private var askedMilestones = false
    private let log = Logger(subsystem: "TaoolKit", category: "ratings")

    /// Asks, answers, taps and moments a check-in carries at most; the rest wait for the next.
    static let maxAsksSent = 10
    static let maxMomentsSent = 20

    init(file: StateFile<RatingState> = .standard, session: URLSession = Kit.session, baseURL: URL = Kit.baseURL,
         checkIns: CheckIns = .shared, downloadedAt: @escaping @MainActor () async -> Date? = { await AppTransactionFacts.read()?.downloadedAt },
         readFacts: @escaping @MainActor () async -> TargetFacts = { await TargetFacts.device() },
         version: @escaping @MainActor () -> String? = { RunningApp.version }, debugBuild: Bool = RatingStore.isDebugBuild) {
        self.file = file
        rulesFile = .init(RatingRules.self, path: "v1/ratings", session: session, baseURL: baseURL)
        self.checkIns = checkIns
        self.downloadedAt = downloadedAt
        self.readFacts = readFacts
        self.version = version
        self.debugBuild = debugBuild
        state = file.read() ?? RatingState()
        state.facts.readRunningApp()
        saved = state
    }

    #if DEBUG
    static let isDebugBuild = true
    #else
    static let isDebugBuild = false
    #endif

    /// The rules taool last sent, nil until it has: none asks then.
    var rules: RatingRules? { state.rules }

    // MARK: - Scenes

    /// A scene with the modifier became active; the first, as the app comes to the foreground, is a new session at a
    /// launch or after `RatingPolicy.sessionGap` away, which a banner left unanswered doesn't outlive (on screen, it was
    /// this version's ask), and asks taool for the rules when that's due, then reads what the device knows while they ask
    /// at all; in a task of its own, so the scene going inactive (a system alert, Face ID, Control Center) never cancels
    /// it halfway.
    func becameActive(scene: UUID, now: Date = .now) async {
        guard scenes.becameActive(scene) else { return }
        if !launched || leftAt.map({ now.timeIntervalSince($0) >= RatingPolicy.sessionGap || $0 > now }) ?? true {
            state.sessions += 1
            errorThisSession = false
            (banner, bannerScene) = (nil, nil)
        }
        launched = true
        if state.firstRunAt == nil { state.firstRunAt = now }
        if let version = self.version() { state.ran(version) }
        save()
        await Task {
            await fetchIfDue(now: now)
            await readFactsIfAsking()
        }.value
    }

    /// A scene went to the background or closed: with the last, the app left, and an ask no scene showed goes with it,
    /// never held for the next session.
    func left(scene: UUID, now: Date = .now) {
        guard scenes.left(scene) else { return }
        leftAt = now
    }

    /// `scene` became active and can show the App Store's prompt (`ask`), or stopped being active or went away (nil).
    func asker(for scene: UUID, _ ask: (@MainActor () -> Void)?) {
        askers[scene] = ask
    }

    /// What the device knows about itself, read while the rules ask at all: StoreKit's purchases and where the user stands (a
    /// subscriber, paying) only for an audience that asks them; and while one asks about milestones before taool has said what this Apple
    /// Account reached, a check-in at once, once a launch, as an announcement's audience asks.
    private func readFactsIfAsking() async {
        guard let rules = state.rules, rules.isOn else { return }
        let when = rules.when ?? []
        var facts = await readFacts()
        if Targeting.asksForProducts(when) { facts.products = await Targeting.products(checkIns: checkIns) }
        if Targeting.asksStanding(when) { (facts.subscriber, facts.nonConsumables) = await Targeting.standing() }
        state.facts = facts.keepingKnown(from: state.facts)
        save()
        if Targeting.asksMilestones(when), checkIns.checksIn, !askedMilestones, let account = state.facts.appTransactionID,
           state.milestones?.account != account {
            askedMilestones = true
            _ = await checkIns.checkIn(.milestone, at: .atOnce)
        }
    }

    // MARK: - Moments

    /// The app recorded a good moment: an ask when the rules and the device allow it, and a scene with the modifier is
    /// active with nothing of TaoolKit's over it: the App Store's prompt, counted once it's asked, or the banner made due,
    /// counted once it's on screen. Its name is told to taool once from this device, for the taool app's list.
    func moment(_ name: String, now: Date = .now) async {
        guard CodeName.isValid(name) else {
            Notice.once("TaoolRatings.record(\"\(name)\"): a moment's name is letters, digits, \".\", \"_\" and \"-\", up to 64, so it isn't counted.", log: log)
            return
        }
        if checkIns.checksIn { state.recorded(name) }
        defer { save() }
        guard banner == nil, !askers.isEmpty, !KitCovers.shared.isCovered() else { return }
        let installedAt = await downloadedAt() ?? state.firstRunAt
        let version = self.version()
        let facts = state.facts(recorded: checkIns.recordedMilestones(for: state.facts.appTransactionID), checksIn: checkIns.checksIn)
        if let holdback = RatingPolicy.holdback(name, rules: state.rules, state: state, facts: facts, version: version, installedAt: installedAt,
                                                errorThisSession: errorThisSession, updateAvailable: KitCovers.shared.updateAvailable,
                                                debugBuild: debugBuild, now: now) {
            log.debug("No rating prompt for \(name, privacy: .public) now: \(String(describing: holdback), privacy: .public).")
            return
        }
        // Looked at again after StoreKit's read, which a scene can stop being active during.
        guard let ask = askers.values.first, !KitCovers.shared.isCovered(), banner == nil else { return }
        switch state.rules?.way {
        case .prompt:
            ask()
            asked(at: name, version: version, now: now)
        case .banner:
            (banner, bannerCounted) = (name, false)
        case nil:
            return
        }
    }

    /// The app reported an error: no ask for the rest of the session, nor for `RatingPolicy.afterError`.
    func error(now: Date = .now) {
        errorThisSession = true
        state.errorAt = now
        save()
    }

    /// An ask at `moment` reached the screen: this version's, and counted.
    private func asked(at moment: String, version: String?, now: Date) {
        state.askedVersion = version
        state.askedAt = state.askedAt.filter { now.timeIntervalSince($0) < RatingPolicy.year && $0 <= now } + [now]
        if checkIns.checksIn {
            state.asksToSend = Array((state.asksToSend + [.init(moment: moment, at: now)]).suffix(Self.maxAsksSent))
        }
    }

    // MARK: - The banner

    /// `scene` shows the banner due, and none other does.
    func presentBanner(in scene: UUID) {
        guard banner != nil, bannerScene == nil else { return }
        bannerScene = scene
    }

    /// The banner shown came on screen: counted once, as an ask of this version.
    func bannerAppeared(now: Date = .now) {
        guard let banner, !bannerCounted else { return }
        bannerCounted = true
        asked(at: banner, version: version(), now: now)
        save()
    }

    /// The banner was answered: Rate (`rated`), whose page the caller opens, or its close button. Never again on this
    /// device, nor on this Apple Account's others once taool has it.
    func answerBanner(rated: Bool, now: Date = .now) {
        guard let moment = banner else { return }
        if !bannerCounted { bannerAppeared(now: now) }
        state.answeredAt = now
        if checkIns.checksIn {
            let answer = CheckInReport.Ratings.Answer(moment: moment, answer: rated ? "rated" : "closed", at: now)
            state.answersToSend = Array((state.answersToSend + [answer]).suffix(Self.maxAsksSent))
        }
        (banner, bannerScene) = (nil, nil)
        save()
    }

    /// The scene showing the banner went away: another may show it.
    func bannerSceneGone(_ scene: UUID) {
        if bannerScene == scene { bannerScene = nil }
    }

    // MARK: - ReviewLink

    /// The App Store's page for writing a review of the app: by the App Store ID taool sent, else StoreKit's, which only an
    /// App Store install has; nil before either is known.
    func writeReviewURL() async -> URL? {
        let id: UInt64?
        if let appId = state.rules?.appId { id = appId } else { id = await AppTransactionFacts.read()?.appID }
        guard let id else { return nil }
        #if os(macOS)
        return URL(string: "macappstore://apps.apple.com/app/id\(id)?action=write-review")
        #else
        return URL(string: "https://apps.apple.com/app/id\(id)?action=write-review")
        #endif
    }

    /// `ReviewLink` was tapped: counted with the check-in.
    func linkTapped(now: Date = .now) {
        guard checkIns.checksIn else { return }
        state.linksToSend = Array((state.linksToSend + [now]).suffix(Self.maxAsksSent))
        save()
    }

    // MARK: - The check-in

    /// What's waiting, and while the rules ask with the banner (not yet answered) or an audience asks about milestones, the
    /// part even with nothing in it, so taool answers whether this Apple Account answered on another device, and its
    /// milestones.
    func ride(_ report: inout CheckInReport) {
        let asks = Array(state.asksToSend.prefix(Self.maxAsksSent)), moments = Array(state.momentsToSend.prefix(Self.maxMomentsSent))
        let answers = Array(state.answersToSend.prefix(Self.maxAsksSent)), links = Array(state.linksToSend.prefix(Self.maxAsksSent))
        let listens = state.rules.map { rules in
            rules.isOn && (rules.way == .banner && !state.answered(account: state.facts.appTransactionID)
                || Targeting.asksMilestones(rules.when ?? []))
        } ?? false
        guard !asks.isEmpty || !moments.isEmpty || !answers.isEmpty || !links.isEmpty || listens else { return }
        report.ratings = .init(asks: asks.isEmpty ? nil : asks, moments: moments.isEmpty ? nil : moments,
                               answers: answers.isEmpty ? nil : answers, links: links.isEmpty ? nil : links)
    }

    func rode(_ report: CheckInReport) {
        guard let sent = report.ratings else { return }
        let asks = sent.asks ?? [], moments = sent.moments ?? [], answers = sent.answers ?? [], links = sent.links ?? []
        state.asksToSend.removeAll(where: asks.contains)
        state.momentsToSend.removeAll(where: moments.contains)
        state.answersToSend.removeAll(where: answers.contains)
        state.linksToSend.removeAll(where: links.contains)
        state.momentsSent = Array((state.momentsSent + moments).suffix(RatingState.maxMoments))
        save()
    }

    func heard(_ milestones: ReachedMilestones, transition: Bool) {
        state.milestones = milestones
        save()
    }

    /// Answered on another of this Apple Account's devices: never here either, and a banner not yet on screen goes.
    func heardRatingAnswered(account: String) {
        guard !state.answeredAccounts.contains(account) else { return }
        state.answeredAccounts = Array((state.answeredAccounts + [account]).suffix(RatingState.maxAccounts))
        if bannerScene == nil, account == state.facts.appTransactionID { banner = nil }
        save()
    }

    // MARK: - The rules

    /// The rules from taool, once a launch and then at most hourly; unchanged, offline or not answered, the last ones stay.
    /// An app taool doesn't know for the key has none, so nothing asks.
    private func fetchIfDue(now: Date) async {
        guard let answer = await rulesFile.fetchIfDue(key: checkIns.key, bundleID: checkIns.bundleID, fetchedAt: state.rulesFetchedAt,
                                                      now: now, log: log) else { return }
        if let kept = answer.kept(state.rules, now: now) {
            (state.rules, state.rulesFetchedAt) = kept
        } else {
            log.info("Couldn't reach taool for the app's rating prompt rules; the last ones stay.")
        }
        save()
    }

    // MARK: - DEBUG

    /// Forgets this device's asks, answers and error (`TaoolRatings.reset()`), so the next moment the rules allow asks again.
    func reset() {
        (state.askedVersion, state.askedAt, state.answeredAt, state.answeredAccounts, state.errorAt) = (nil, [], nil, [], nil)
        (banner, bannerScene, errorThisSession) = (nil, nil, false)
        save()
    }

    private func save() {
        guard state != saved else { return }
        file.write(state)
        saved = state
    }
}
