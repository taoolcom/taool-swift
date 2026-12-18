// Copyright (c) 2026 Primetic
// SPDX-License-Identifier: MIT
// TaoolKit: https://taool.com/docs

import Foundation
import TaoolCore
import Testing
@testable import TaoolAnalytics
@testable import TaoolRatings

/// Answers requests from a closure. One test at a time uses it (the suite that does is serialized).
final class StubProtocol: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var respond: (URLRequest) -> (Int, Data)? = { _ in nil }
    nonisolated(unsafe) static var requests: [URLRequest] = []

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        Self.requests.append(request)
        guard let (status, data) = Self.respond(request) else {
            client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
            return
        }
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

extension RatingRules {
    /// Turned on in the taool app, with its starting numbers.
    static let on = RatingRules(days: 3, sessions: 3, versions: 1)
}

@Suite struct RatingPolicyTests {
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    let day: TimeInterval = 86_400

    /// Installed a week ago, five sessions in, never asked.
    var settled: RatingState {
        var state = RatingState()
        state.sessions = 5
        state.versions = ["2.0"]
        return state
    }

    func holdback(_ moment: String = "workout-finished", rules: RatingRules? = .on, state: RatingState? = nil,
                  facts: TargetFacts = TargetFacts(appTransactionID: "account-1"), version: String? = "2.0", installed: TimeInterval? = 7,
                  error: Bool = false, updateAvailable: Bool = false, debugBuild: Bool = false) -> RatingPolicy.Holdback? {
        RatingPolicy.holdback(moment, rules: rules, state: state ?? settled, facts: facts, version: version,
                              installedAt: installed.map { now.addingTimeInterval(-$0 * day) }, errorThisSession: error,
                              updateAvailable: updateAvailable, debugBuild: debugBuild, now: now)
    }

    @Test func nothingAsksUntilTaoolSays_norInAWayThisVersionDoesntKnow() {
        #expect(holdback(rules: nil) == .rules, "no rules heard: none of TaoolKit's own")
        #expect(holdback(rules: RatingRules(off: true)) == .rules, "never turned on in the taool app")
        #expect(holdback(rules: RatingRules(ask: "banner")) == nil && RatingRules(ask: "banner").way == .banner)
        #expect(holdback(rules: RatingRules(ask: "hologram")) == .rules, "a way from a newer taool is passed over")
    }

    @Test func theAudienceSays() {
        let subscribers = RatingRules(when: [TargetCondition(attribute: "subscriber", op: "is", values: [])])
        var facts = TargetFacts(appTransactionID: "account-1")
        #expect(holdback(rules: subscribers, facts: facts) == .audience, "never before StoreKit has said")
        facts.subscriber = false
        #expect(holdback(rules: subscribers, facts: facts) == .audience, "a free trial, a grant, or nothing bought")
        facts.subscriber = true
        #expect(holdback(rules: subscribers, facts: facts) == nil)
        // Paying: a subscriber, or a lifetime purchase the condition names, as taool fills in its access groups' ones.
        let paying = RatingRules(when: [TargetCondition(attribute: "paying", op: "is", values: ["com.example.pro.lifetime"])])
        (facts.subscriber, facts.nonConsumables) = (false, ["com.example.pro.lifetime"])
        #expect(holdback(rules: subscribers, facts: facts) == .audience && holdback(rules: paying, facts: facts) == nil,
                "a lifetime purchase is paying, never a subscriber")
        facts.nonConsumables = ["com.example.remove.ads"]
        #expect(holdback(rules: paying, facts: facts) == .audience, "a non-consumable no access group has never counts")
        let payingAlone = RatingRules(when: [TargetCondition(attribute: "paying", op: "is", values: [])])
        facts.nonConsumables = ["com.example.pro.lifetime"]
        #expect(holdback(rules: payingAlone, facts: facts) == .audience, "naming none, the same as Subscriber")
        let swedes = RatingRules(when: [TargetCondition(attribute: "country", op: "in", values: ["SWE"])])
        facts.territory = "USA"
        #expect(holdback(rules: swedes, facts: facts) == .audience)
    }

    @Test func neverOnceAnswered_inAPausedVersion_orWithAnUpdateOut() {
        var answered = settled
        answered.answeredAt = now.addingTimeInterval(-400 * day)
        #expect(holdback(state: answered) == .answered, "answered here: never again, Apple's prompt either")
        var elsewhere = settled
        elsewhere.answeredAccounts = ["account-1"]
        #expect(holdback(state: elsewhere) == .answered, "answered on another of this Apple Account's devices")
        #expect(holdback(state: elsewhere, facts: TargetFacts(appTransactionID: "account-2")) == nil, "another Apple Account's answer")
        #expect(holdback(rules: RatingRules(paused: ["2.0"])) == .paused, "ratings dropping since this version")
        #expect(holdback(rules: RatingRules(paused: ["1.9"])) == nil)
        #expect(holdback(updateAvailable: true) == .update, "no one rates the version a newer one may have fixed")
    }

    @Test func debugBuildsSkipDaysAndSessions() {
        var first = settled
        first.sessions = 1
        #expect(holdback(state: first, installed: 0, debugBuild: true) == nil, "a fresh install's first session asks")
        #expect(holdback(installed: nil, debugBuild: true) == nil, "without knowing when it was installed too")
        var asked = settled
        asked.askedVersion = "2.0"
        #expect(holdback(state: asked, installed: 0, debugBuild: true) == .version, "still once a version")
        #expect(holdback(installed: 0, error: true, debugBuild: true) == .error, "still never after an error")
        #expect(holdback("other", rules: RatingRules(moments: ["workout-finished"]), installed: 0, debugBuild: true) == .rules)
    }

    @Test func asksOnceTheAppIsSettledIn() {
        #expect(holdback() == nil)
        #expect(holdback(installed: 2) == .tooNew, "3 days to start with")
        #expect(holdback(installed: nil) == .tooNew, "never without knowing when it was installed")
        var early = settled
        early.sessions = 2
        #expect(holdback(state: early) == .tooNew, "3 sessions to start with")
    }

    @Test func theRulesSay() {
        #expect(holdback(rules: RatingRules(off: true)) == .rules)
        let some = RatingRules(moments: ["level-up"])
        #expect(holdback(rules: some) == .rules && holdback("level-up", rules: some) == nil)
        #expect(holdback(rules: RatingRules(days: 10)) == .tooNew && holdback(rules: RatingRules(days: 7)) == nil)
        // No rule asks in the first day or session.
        #expect(holdback(rules: RatingRules(days: 0), installed: 0.5) == .tooNew)
        var first = settled
        first.sessions = 1
        #expect(holdback(rules: RatingRules(sessions: 0), state: first) == .tooNew)
    }

    @Test func onceAVersion_andAsManyApartAsTheRulesSay() {
        var asked = settled
        asked.askedVersion = "2.0"
        asked.askedAt = [now.addingTimeInterval(-30 * day)]
        #expect(holdback(state: asked) == .version)
        asked.ran("2.1")
        #expect(holdback(state: asked, version: "2.1") == nil)
        #expect(holdback(rules: RatingRules(versions: 2), state: asked, version: "2.1") == .version)
        asked.ran("2.2")
        #expect(holdback(rules: RatingRules(versions: 2), state: asked, version: "2.2") == nil)
        #expect(holdback(version: nil) == .version, "never without a version")
    }

    @Test func neverMoreThanApplesThreeAYear() {
        var asked = settled
        asked.askedVersion = "1.0"
        asked.askedAt = [100, 200, 300].map { now.addingTimeInterval(-$0 * day) }
        #expect(holdback(state: asked) == .yearly)
        #expect(holdback(rules: RatingRules(ask: "banner"), state: asked) == .yearly, "the banner too")
        asked.askedAt[0] = now.addingTimeInterval(-400 * day)
        #expect(holdback(state: asked) == nil, "one is over a year old")
    }

    @Test func neverAfterAnError() {
        #expect(holdback(error: true) == .error)
        var errored = settled
        errored.errorAt = now.addingTimeInterval(-3_600)
        #expect(holdback(state: errored) == .error, "for a day")
        errored.errorAt = now.addingTimeInterval(-2 * day)
        #expect(holdback(state: errored) == nil)
    }

    @Test func eachMomentIsToldOnce() {
        var state = RatingState()
        state.recorded("level-up")
        state.recorded("level-up")
        #expect(state.momentsToSend == ["level-up"])
        state.momentsSent = ["streak"]
        state.recorded("streak")
        #expect(state.momentsToSend == ["level-up"], "told already")
        state.momentsSent = (1..<RatingState.maxMoments).map { "level-\($0)" }
        state.recorded("one-more")
        #expect(state.momentsToSend == ["level-up"], "past what taool keeps none is told, so no name is told twice")
    }
}

/// The store against a stubbed taool, one test at a time.
@Suite(.serialized) struct RatingStoreTests {
    init() {
        StubProtocol.requests = []
        StubProtocol.respond = { _ in nil }
    }

    /// A store as a launch has it, starting from `kept`, its app installed `installedDaysAgo`, with a check-in of its own.
    /// What a test's device knows about itself.
    static let facts = TargetFacts(appTransactionID: "account-1")

    /// Four sessions in, with the taool app's rules (turned on, every moment) heard before.
    static func settled(_ rules: RatingRules = .on) -> RatingState {
        var state = RatingState()
        state.sessions = 4
        state.rules = rules
        return state
    }

    @MainActor private func store(kept: RatingState? = nil, installedDaysAgo: Double = 30) -> (RatingStore, CheckIns, URL) {
        let folder = FileManager.default.temporaryDirectory.appending(path: "taoolkit-\(UUID())")
        let file = StateFile<RatingState>(url: folder.appending(path: "ratings.json"))
        if let kept { file.write(kept) }
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [StubProtocol.self]
        let checkIns = CheckIns(file: StateFile(url: folder.appending(path: "check-in.json")))
        checkIns.start(.ratings, key: "taool_key", level: .automatic, bundleID: "com.example.app")
        let installed = Date.now.addingTimeInterval(-installedDaysAgo * 86_400)
        let store = RatingStore(file: file, session: URLSession(configuration: config), baseURL: URL(string: "https://api.test")!,
                                checkIns: checkIns, downloadedAt: { installed }, readFacts: { Self.facts }, version: { "2.0" },
                                debugBuild: false)
        return (store, checkIns, folder)
    }

    /// The App Store's prompts a scene's asker showed.
    @MainActor final class Prompts {
        var shown = 0
    }

    /// `scene` active, its asker counting into `prompts`.
    @MainActor private func activate(_ store: RatingStore, _ scene: UUID, _ prompts: Prompts) {
        store.asker(for: scene) { prompts.shown += 1 }
    }

    @Test @MainActor func aGoodMomentAsks_andRidesWithTheCheckIn() async throws {
        var kept = RatingState()
        kept.sessions = 4
        let (store, _, folder) = store(kept: kept)
        StubProtocol.respond = { _ in (200, Data(#"{"moments":["workout-finished"],"days":3,"sessions":3,"versions":1}"#.utf8)) }
        let scene = UUID()
        await store.becameActive(scene: scene)
        let request = try #require(StubProtocol.requests.first)
        #expect(request.url?.absoluteString == "https://api.test/v1/ratings/com.example.app?key=taool_key")
        #expect(store.rules?.moments == ["workout-finished"])

        let prompts = Prompts()
        activate(store, scene, prompts)
        activate(store, UUID(), prompts)
        await store.moment("app-opened")
        #expect(prompts.shown == 0, "a moment the rules leave out")
        await store.moment("workout-finished")
        #expect(prompts.shown == 1, "one scene shows it")
        await store.moment("workout-finished")
        #expect(prompts.shown == 1, "once a version")

        var report = CheckInReport(reason: .launch, appTransaction: nil, device: nil, purchases: nil)
        store.ride(&report)
        let ratings = try #require(report.ratings)
        #expect(ratings.asks?.map(\.moment) == ["workout-finished"])
        #expect(ratings.moments == ["app-opened", "workout-finished"], "every moment's name, for the taool app's list")
        store.rode(report)
        var next = CheckInReport(reason: .launch, appTransaction: nil, device: nil, purchases: nil)
        store.ride(&next)
        #expect(next.ratings == nil, "told once")
        try FileManager.default.removeItem(at: folder)
    }

    @Test @MainActor func nothingAsksUntilTaoolAnswers_norInTheBackground() async throws {
        var kept = RatingState()
        kept.sessions = 4
        let (fresh, _, folder) = store(kept: kept)
        let prompts = Prompts()
        let scene = UUID()
        await fresh.becameActive(scene: scene)
        activate(fresh, scene, prompts)
        await fresh.moment("workout-finished")
        #expect(prompts.shown == 0 && fresh.rules == nil, "offline from the start: no rules, so none of TaoolKit's own ask")
        try FileManager.default.removeItem(at: folder)

        let (settled, _, other) = store(kept: Self.settled())
        await settled.moment("workout-finished")
        #expect(prompts.shown == 0, "no scene is active")
        await settled.becameActive(scene: scene)
        activate(settled, scene, prompts)
        await settled.moment("workout-finished")
        #expect(prompts.shown == 1, "offline now: the rules heard before stay")
        try FileManager.default.removeItem(at: other)
    }

    @Test @MainActor func theBannerAsks_countedOnScreen_andOneAnswerEndsIt() async throws {
        let (store, _, folder) = store(kept: Self.settled(RatingRules(ask: "banner", days: 3, sessions: 3, versions: 1)))
        let prompts = Prompts()
        let scene = UUID()
        await store.becameActive(scene: scene)
        activate(store, scene, prompts)
        var waiting = CheckInReport(reason: .launch, appTransaction: nil, device: nil, purchases: nil)
        store.ride(&waiting)
        #expect(waiting.ratings == .init(), "empty while it asks with the banner, so taool says whether it was answered elsewhere")

        await store.moment("workout-finished")
        #expect(prompts.shown == 0 && store.banner == "workout-finished", "the banner, never Apple's prompt")
        var due = CheckInReport(reason: .launch, appTransaction: nil, device: nil, purchases: nil)
        store.ride(&due)
        #expect(due.ratings?.asks == nil, "not on screen yet, so not counted")
        store.presentBanner(in: scene)
        store.bannerAppeared()
        store.bannerAppeared()
        store.answerBanner(rated: true)
        #expect(store.banner == nil)

        var report = CheckInReport(reason: .launch, appTransaction: nil, device: nil, purchases: nil)
        store.ride(&report)
        #expect(report.ratings?.asks?.count == 1, "counted once, as it came on screen")
        #expect(report.ratings?.answers?.map(\.answer) == ["rated"] && report.ratings?.answers?.first?.moment == "workout-finished")
        store.rode(report)
        var after = CheckInReport(reason: .launch, appTransaction: nil, device: nil, purchases: nil)
        store.ride(&after)
        #expect(after.ratings == nil, "answered: nothing more to tell or hear")

        await store.becameActive(scene: UUID())
        store.reset()
        await store.moment("workout-finished")
        #expect(store.banner == "workout-finished", "reset, in DEBUG builds: it asks again")
        try FileManager.default.removeItem(at: folder)
    }

    @Test @MainActor func answeredOnAnotherDevice_neverHere() async throws {
        let (store, _, folder) = store(kept: Self.settled(RatingRules(ask: "banner", days: 3, sessions: 3, versions: 1)))
        let prompts = Prompts()
        let scene = UUID()
        await store.becameActive(scene: scene)
        activate(store, scene, prompts)
        store.heardRatingAnswered(account: "account-2")
        await store.moment("workout-finished")
        #expect(store.banner == "workout-finished", "another Apple Account's answer")
        store.heardRatingAnswered(account: "account-1")
        #expect(store.banner == nil, "a banner not yet on screen goes")
        await store.moment("workout-finished")
        #expect(store.banner == nil)
        var report = CheckInReport(reason: .launch, appTransaction: nil, device: nil, purchases: nil)
        store.ride(&report)
        #expect(report.ratings == .init(moments: ["workout-finished"]), "only the moment's name: no need to hear it again")
        try FileManager.default.removeItem(at: folder)
    }

    @Test @MainActor func reviewLinksTapsRideWithTheCheckIn() async throws {
        let (store, _, folder) = store(kept: Self.settled(RatingRules(off: true, appId: 1_234_567_890)))
        store.linkTapped()
        let url = await store.writeReviewURL()
        #expect(url?.absoluteString.hasSuffix("apps.apple.com/app/id1234567890?action=write-review") == true,
                "the App Store ID taool sent, even while nothing asks")
        var report = CheckInReport(reason: .launch, appTransaction: nil, device: nil, purchases: nil)
        store.ride(&report)
        #expect(report.ratings?.links?.count == 1)
        try FileManager.default.removeItem(at: folder)
    }

    @Test @MainActor func anErrorHoldsItBack_andACoverDoes() async throws {
        let kept = Self.settled()
        let (store, _, folder) = store(kept: kept)
        let prompts = Prompts()
        let scene = UUID()
        await store.becameActive(scene: scene)
        activate(store, scene, prompts)
        store.error()
        await store.moment("workout-finished")
        #expect(prompts.shown == 0)
        try FileManager.default.removeItem(at: folder)

        let (covered, _, other) = self.store(kept: kept)
        await covered.becameActive(scene: scene)
        activate(covered, scene, prompts)
        KitCovers.shared.updateRequired = true
        await covered.moment("workout-finished")
        KitCovers.shared.updateRequired = false
        #expect(prompts.shown == 0, "never over the update screen")
        await covered.moment("workout-finished")
        #expect(prompts.shown == 1)
        try FileManager.default.removeItem(at: other)
    }

    @Test @MainActor func analyticsOffAsksButCountsNothing() async throws {
        let (store, checkIns, folder) = store(kept: Self.settled())
        checkIns.start(.ratings, key: "taool_key", level: .off, bundleID: nil)
        let prompts = Prompts()
        let scene = UUID()
        await store.becameActive(scene: scene)
        activate(store, scene, prompts)
        await store.moment("workout-finished")
        #expect(prompts.shown == 1)
        var report = CheckInReport(reason: .launch, appTransaction: nil, device: nil, purchases: nil)
        store.ride(&report)
        #expect(report.ratings == nil)
        try FileManager.default.removeItem(at: folder)
    }

    /// A scene in use but not active (Control Center or a system alert over it) shows no prompt, so the ask isn't counted
    /// and the version's one ask is kept for when a scene is active.
    @Test @MainActor func anInactiveSceneKeepsTheVersionsAsk() async throws {
        let (store, _, folder) = store(kept: Self.settled())
        let prompts = Prompts()
        let scene = UUID()
        await store.becameActive(scene: scene)
        await store.moment("workout-finished")
        var report = CheckInReport(reason: .launch, appTransaction: nil, device: nil, purchases: nil)
        store.ride(&report)
        #expect(report.ratings?.asks == nil, "not shown, so not counted")

        activate(store, scene, prompts)
        store.asker(for: scene, nil)
        await store.moment("workout-finished")
        #expect(prompts.shown == 0, "it stopped being active")

        activate(store, scene, prompts)
        await store.moment("workout-finished")
        #expect(prompts.shown == 1, "the version's ask was kept")
        var next = CheckInReport(reason: .launch, appTransaction: nil, device: nil, purchases: nil)
        store.ride(&next)
        #expect(next.ratings?.asks?.count == 1)
        try FileManager.default.removeItem(at: folder)
    }

    @Test @MainActor func theRulesArrive_thoughTheSceneStopsBeingActiveMeanwhile() async throws {
        let (store, _, folder) = store()
        StubProtocol.respond = { _ in (200, Data(#"{"days":3,"sessions":3,"versions":1}"#.utf8)) }
        // SwiftUI cancels the scene's task as the scene stops being active: a system alert, Face ID, Control Center.
        let opening = Task { await store.becameActive(scene: UUID()) }
        opening.cancel()
        await opening.value
        #expect(store.rules == .on, "asked for in a task of its own, which the scene's task ending never cancels")
        try FileManager.default.removeItem(at: folder)
    }

    @Test func namesLikeGoals() {
        #expect(CodeName.isValid("workout-finished") && CodeName.isValid("level_2.done"))
        #expect(!CodeName.isValid("") && !CodeName.isValid("two words") && !CodeName.isValid("é"))
        #expect(!CodeName.isValid(String(repeating: "a", count: 65)))
    }
}
