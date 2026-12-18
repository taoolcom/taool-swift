// Copyright (c) 2026 Primetic
// SPDX-License-Identifier: MIT
// TaoolKit: https://taool.com/docs

import Foundation
import TaoolCore
import Testing
@testable import TaoolAnalytics
@testable import TaoolAnnouncements

/// Answers requests from a closure. One test at a time uses it (the suite that does is serialized).
final class StubProtocol: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var respond: (URLRequest) -> (Int, Data)? = { _ in nil }
    nonisolated(unsafe) static var requests: [URLRequest] = []

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        var request = request
        // URLProtocol sees an upload's body (a check-in's) as a stream.
        if request.httpBody == nil, let stream = request.httpBodyStream {
            stream.open()
            var data = Data()
            var buffer = [UInt8](repeating: 0, count: 4096)
            while stream.hasBytesAvailable {
                let count = stream.read(&buffer, maxLength: buffer.count)
                if count <= 0 { break }
                data.append(buffer, count: count)
            }
            stream.close()
            request.httpBody = data
        }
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

@Suite struct AnnouncementFileTests {
    let now = Date(timeIntervalSince1970: 1_800_000_000)

    func announcement(_ id: String, style: String = "banner", from: TimeInterval? = nil, until: TimeInterval? = nil,
                 when: [TargetCondition]? = nil) -> AnnouncementFile.Announcement {
        .init(id: id, style: style, title: "New: Widgets", body: "Add one from your Home Screen.",
              from: from.map { now.addingTimeInterval($0) }, until: until.map { now.addingTimeInterval($0) }, when: when)
    }

    @Test func theFirstNotShownBetweenItsDates() {
        let file = AnnouncementFile(announcements: [
            announcement("later", from: 3_600), announcement("over", until: -60), announcement("toast", style: "toast"), announcement("seen"), announcement("due"),
        ])
        #expect(file.due(seen: ["seen"], facts: TargetFacts(), now: now)?.id == "due")
        #expect(file.due(seen: ["seen", "due"], facts: TargetFacts(), now: now) == nil)
        #expect(file.due(seen: ["seen", "due"], facts: TargetFacts(), now: now.addingTimeInterval(3_600))?.id == "later", "once it starts")
    }

    @Test func itsAudienceAsFlagsRulesAre() {
        let swedes = announcement("swedes", when: [TargetCondition(attribute: "country", op: "in", values: ["SWE"]),
                                              TargetCondition(attribute: "appversion", op: "atleast", values: ["2.0"])])
        let file = AnnouncementFile(announcements: [swedes])
        #expect(file.due(seen: [], facts: TargetFacts(appVersion: "2.1", territory: "SWE"), now: now) != nil)
        #expect(file.due(seen: [], facts: TargetFacts(appVersion: "1.9", territory: "SWE"), now: now) == nil, "every condition holds")
        #expect(file.due(seen: [], facts: TargetFacts(appVersion: "2.1"), now: now) == nil, "not while the device doesn't know")
        let needs = AnnouncementFile.needs(file.announcements)
        #expect(needs.facts && !needs.products && !needs.standing)
        let paying = AnnouncementFile(announcements: [announcement("paying", when: [TargetCondition(attribute: "paying", op: "is", values: ["com.example.pro.lifetime"])])])
        var lifetime = TargetFacts()
        #expect(AnnouncementFile.needs(paying.announcements).standing && paying.due(seen: [], facts: lifetime, now: now) == nil, "not before StoreKit has said")
        (lifetime.subscriber, lifetime.nonConsumables) = (false, ["com.example.pro.lifetime"])
        #expect(paying.due(seen: [], facts: lifetime, now: now) != nil, "a lifetime purchase the condition names")
        #expect(AnnouncementFile.needs(file.open(seen: ["swedes"], now: now)).facts == false, "none read for an announcement shown already")
    }

    @Test func decodesTaoolsFile() throws {
        let json = #"{"announcements":[{"id":"k3j9x2m7q1w8e5r4","style":"sheet","title":"Pro is 30% off","body":"This week only.","button":{"title":"See Pro","url":"https://example.com/pro"},"until":"2027-01-15T08:00:00Z","when":[{"attribute":"subscribed","op":"isnot","values":[]}]}]}"#
        let file = try Kit.decoder.decode(AnnouncementFile.self, from: Data(json.utf8))
        let announcement = try #require(file.announcements.first.flatMap(TaoolAnnouncement.init))
        #expect(announcement.style == .sheet && announcement.button?.url?.host() == "example.com" && AnnouncementFile.needs(file.announcements).products)
    }

    @Test func aButtonWithoutALinkIsTheCloseButton() {
        var closes = announcement("closes"), opens = announcement("opens")
        closes.button = .init(title: "Got It")
        opens.button = .init(title: "Show Me", url: URL(string: "myapp://widgets"))
        #expect(TaoolAnnouncement(closes)?.buttonCloses == true)
        #expect(TaoolAnnouncement(opens)?.buttonCloses == false && TaoolAnnouncement(announcement("none"))?.buttonCloses == false)
    }

    @Test func eachShowsOnce() {
        var state = AnnouncementState()
        state.shown("a", counted: true)
        state.shown("a", counted: true)
        state.tapped("a")
        #expect(state.seen == ["a"] && state.shownToSend == ["a"] && state.tappedToSend == ["a"])
        state.shown("b", counted: false)
        #expect(state.seen == ["a", "b"] && state.shownToSend == ["a"], "analytics off: shown, never counted")
    }

    @Test @MainActor func milestonesByTaoolsAnswerForThisAppleAccount_andWhatThisDeviceRecorded() {
        let file = AnnouncementFile(announcements: [announcement("onboarded", when: [TargetCondition(attribute: "milestone", op: "is", values: ["Onboarding-Done"])])])
        var state = AnnouncementState()
        (state.file, state.fetchedAt, state.facts.appTransactionID) = (file, now, "7001")
        #expect(AnnouncementFile.needs(file.announcements).milestones)
        #expect(AnnouncementStore.due(state, now: now) == nil, "nothing heard or recorded")
        #expect(AnnouncementStore.due(state, recorded: ["onboarding-done"], now: now) != nil, "recorded on this device")
        state.milestones = ReachedMilestones(account: "7001", names: ["onboarding-done"])
        #expect(AnnouncementStore.due(state, now: now) != nil, "reached on another of its devices, as taool said")
        #expect(AnnouncementStore.due(state, checksIn: false, now: now) == nil, "never without the check-in")
        state.milestones = ReachedMilestones(account: "7002", names: ["onboarding-done"])
        #expect(AnnouncementStore.due(state, now: now) == nil, "another Apple Account's")
    }
}

/// The store against a stubbed taool, one test at a time.
@Suite(.serialized) struct AnnouncementStoreTests {
    init() {
        StubProtocol.requests = []
        StubProtocol.respond = { _ in nil }
    }

    @MainActor private func store(kept: AnnouncementState? = nil, facts: TargetFacts = TargetFacts(),
                                  appVersion: String = "2.0") -> (AnnouncementStore, CheckIns, URL) {
        let folder = FileManager.default.temporaryDirectory.appending(path: "taoolkit-\(UUID())")
        let file = StateFile<AnnouncementState>(url: folder.appending(path: "announcements.json"))
        if let kept { file.write(kept) }
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [StubProtocol.self]
        let checkIns = CheckIns(file: StateFile(url: folder.appending(path: "check-in.json")))
        checkIns.start(.announcements, key: "taool_key", level: .automatic, bundleID: "com.example.app")
        let store = AnnouncementStore(file: file, session: URLSession(configuration: config), baseURL: URL(string: "https://api.test")!,
                                 checkIns: checkIns, appVersion: appVersion, readFacts: { facts })
        return (store, checkIns, folder)
    }

    private static let twoMessages = Data(#"{"announcements":[{"id":"one","style":"banner","title":"One","button":{"title":"See","url":"https://example.com"}},{"id":"two","style":"sheet","title":"Two"}]}"#.utf8)

    @Test @MainActor func oneALaunch_eachOnce_countedWithTheCheckIn() async throws {
        let (store, _, folder) = store()
        #expect(store.current == nil, "nothing before taool answers")
        StubProtocol.respond = { _ in (200, Self.twoMessages) }
        let scene = UUID()
        await store.becameActive(scene: scene)
        let request = try #require(StubProtocol.requests.first)
        #expect(request.url?.absoluteString == "https://api.test/v1/announcements/com.example.app?key=taool_key")
        #expect(store.due?.id == "one")

        store.present(in: scene)
        #expect(store.shown(in: scene)?.id == "one" && store.due == nil)
        store.appeared()
        store.close(tapped: true)
        #expect(store.current == nil)

        // Back again: "two" waits for the next launch.
        store.left(scene: scene)
        await store.becameActive(scene: scene)
        #expect(store.due == nil, "one a launch")

        var report = CheckInReport(reason: .launch, appTransaction: nil, device: nil, purchases: nil)
        store.ride(&report)
        #expect(report.announcements == .init(shown: ["one"], tapped: ["one"]))
        store.rode(report)
        var next = CheckInReport(reason: .launch, appTransaction: nil, device: nil, purchases: nil)
        store.ride(&next)
        #expect(next.announcements == nil, "told once")

        // The next launch, from what was kept: "one" showed, so "two" is due.
        let (relaunched, _, _) = keptStore(in: folder)
        await relaunched.becameActive(scene: UUID())
        #expect(relaunched.due?.id == "two")
        try FileManager.default.removeItem(at: folder)
    }

    /// A button that only closes it is its close button: shown, never tapped.
    @Test @MainActor func aButtonThatClosesIsNeverATap() async throws {
        let (store, _, folder) = store()
        StubProtocol.respond = { _ in (200, Data(#"{"announcements":[{"id":"closes","style":"sheet","title":"Thanks","button":{"title":"Got It"}}]}"#.utf8)) }
        let scene = UUID()
        await store.becameActive(scene: scene)
        store.present(in: scene)
        store.appeared()
        store.close(tapped: true)
        var report = CheckInReport(reason: .launch, appTransaction: nil, device: nil, purchases: nil)
        store.ride(&report)
        #expect(report.announcements == .init(shown: ["closes"], tapped: nil))
        try FileManager.default.removeItem(at: folder)
    }

    /// A store for the next launch, from `folder`'s file, offline.
    @MainActor private func keptStore(in folder: URL) -> (AnnouncementStore, CheckIns, URL) {
        let file = StateFile<AnnouncementState>(url: folder.appending(path: "announcements.json"))
        let checkIns = CheckIns(file: StateFile(url: folder.appending(path: "check-in.json")))
        checkIns.start(.announcements, key: "taool_key", level: .automatic, bundleID: "com.example.app")
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [StubProtocol.self]
        StubProtocol.respond = { _ in nil }
        return (AnnouncementStore(file: file, session: URLSession(configuration: config), baseURL: URL(string: "https://api.test")!,
                             checkIns: checkIns, readFacts: { TargetFacts() }), checkIns, folder)
    }

    /// A sheet SwiftUI refused (the app showing one of its own) never came on screen: not counted, and it shows at a later
    /// launch rather than never.
    @Test @MainActor func presentedButNeverOnScreen_isntShown() async throws {
        let (store, _, folder) = store()
        StubProtocol.respond = { _ in (200, Self.twoMessages) }
        let scene = UUID()
        await store.becameActive(scene: scene)
        store.present(in: scene)
        store.sceneGone(scene)
        var report = CheckInReport(reason: .launch, appTransaction: nil, device: nil, purchases: nil)
        store.ride(&report)
        #expect(report.announcements == nil, "not counted")

        let (relaunched, _, _) = keptStore(in: folder)
        await relaunched.becameActive(scene: UUID())
        #expect(relaunched.due?.id == "one", "still unseen")
        try FileManager.default.removeItem(at: folder)
    }

    @Test @MainActor func aFileADayOldShowsNothing() async throws {
        var kept = AnnouncementState()
        kept.file = try Kit.decoder.decode(AnnouncementFile.self, from: Self.twoMessages)
        kept.fetchedAt = .now.addingTimeInterval(-2 * 86_400)
        let (store, _, folder) = store(kept: kept)
        await store.becameActive(scene: UUID())
        #expect(store.due == nil, "offline, and what was kept is too old to show from")
        try FileManager.default.removeItem(at: folder)
    }

    /// An audience asking about milestones taool hasn't answered for this Apple Account: a check-in at once, carrying the
    /// part so taool answers them, and the announcement goes by the answer as the app comes to the foreground.
    @Test @MainActor func milestonesAskedOnce_andTheMessageGoesByTheAnswer() async throws {
        let onboarded = Data(#"{"announcements":[{"id":"onboarded","style":"banner","title":"One","when":[{"attribute":"milestone","op":"is","values":["onboarding-done"]}]}]}"#.utf8)
        StubProtocol.respond = { request in
            request.url?.path().hasPrefix("/v1/announcements") == true
                ? (200, onboarded) : (200, Data(#"{"analytics":"standard","syncInterval":86400,"milestones":["Onboarding-Done"]}"#.utf8))
        }
        let folder = FileManager.default.temporaryDirectory.appending(path: "taoolkit-\(UUID())")
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [StubProtocol.self]
        let session = URLSession(configuration: config)
        let checkIns = CheckIns(file: StateFile(url: folder.appending(path: "check-in.json")),
                                client: CheckInClient(session: session, baseURL: URL(string: "https://api.test")!),
                                appTransaction: { AppTransactionFacts(signed: "app.jws.sig", id: "7001", environment: .production, downloadedAt: nil) })
        checkIns.start(.announcements, key: "taool_key", level: .automatic, bundleID: "com.example.app")
        let store = AnnouncementStore(file: StateFile(url: folder.appending(path: "announcements.json")), session: session,
                                 baseURL: URL(string: "https://api.test")!, checkIns: checkIns, readFacts: { TargetFacts(appTransactionID: "7001") })
        checkIns.attach(rider: store)

        await store.becameActive(scene: UUID())
        let checkIn = try #require(StubProtocol.requests.last { $0.url?.path().hasPrefix("/v1/sync") == true })
        let sent = try #require(try JSONSerialization.jsonObject(with: checkIn.httpBody ?? Data()) as? [String: Any])
        #expect((sent["announcements"] as? [String: Any])?.isEmpty == true, "the part, so taool answers the milestones")
        #expect(store.due?.id == "onboarded")
        try FileManager.default.removeItem(at: folder)
    }

    @Test @MainActor func onlyTheSceneThatShowsItDrawsIt() async throws {
        let (store, _, folder) = store()
        StubProtocol.respond = { _ in (200, Self.twoMessages) }
        let (first, second) = (UUID(), UUID())
        await store.becameActive(scene: first)
        await store.becameActive(scene: second)
        store.present(in: first)
        store.present(in: second)
        #expect(store.presented?.scene == first)
        store.sceneGone(first)
        #expect(store.presented == nil, "closed with its window")
        try FileManager.default.removeItem(at: folder)
    }

    /// A Custom announcement is the app's to draw only in an app that says it has `TaoolAnnouncements.Custom`: without it, it's
    /// the modifier's, as a banner. A banner or a sheet is the modifier's either way.
    @Test @MainActor func aCustomOneIsTheAppsOnlyWhereItHasAView() async throws {
        let (store, _, folder) = store()
        StubProtocol.respond = { _ in (200, Data(#"{"announcements":[{"id":"own","style":"custom","title":"Ours"}]}"#.utf8)) }
        await store.becameActive(scene: UUID())
        let custom = try #require(store.due)
        #expect(custom.style == .custom)
        #expect(!store.isAppDrawn(custom), "no view of its own: TaoolKit's banner")
        store.drawsCustom = true
        #expect(store.isAppDrawn(custom))
        #expect(!store.isAppDrawn(TaoolAnnouncement(id: "b", style: .banner, title: "B", body: nil, button: nil)), "a banner is TaoolKit's")
        try FileManager.default.removeItem(at: folder)
    }

    /// taool hears that a version draws the Custom style itself once from a device, and again from its next version.
    @Test @MainActor func aVersionWithItsOwnDesignIsToldOnce() throws {
        let (store, _, folder) = store()
        var report = CheckInReport(reason: .launch, appTransaction: nil, device: nil, purchases: nil)
        store.ride(&report)
        #expect(report.announcements == nil, "nothing to tell without a view of its own")

        store.drawsCustom = true
        store.ride(&report)
        #expect(report.announcements == .init(shown: nil, tapped: nil, custom: true))
        store.rode(report)
        var next = CheckInReport(reason: .launch, appTransaction: nil, device: nil, purchases: nil)
        store.ride(&next)
        #expect(next.announcements == nil, "told once")

        // The app's next version, from what was kept.
        let file = StateFile<AnnouncementState>(url: folder.appending(path: "announcements.json"))
        let checkIns = CheckIns(file: StateFile(url: folder.appending(path: "check-in.json")))
        checkIns.start(.announcements, key: "taool_key", level: .automatic, bundleID: "com.example.app")
        let updated = AnnouncementStore(file: file, checkIns: checkIns, appVersion: "2.1", readFacts: { TargetFacts() })
        updated.drawsCustom = true
        var later = CheckInReport(reason: .launch, appTransaction: nil, device: nil, purchases: nil)
        updated.ride(&later)
        #expect(later.announcements?.custom == true, "its next version says so again")
        try FileManager.default.removeItem(at: folder)
    }

    /// A sheet is its window's: another window's coming down leaves it up, and its own window going away takes it down.
    @Test @MainActor func aSheetCoversFromItsOwnScene() {
        let covers = KitCovers()
        let (first, second) = (UUID(), UUID())
        covers.sheet("announcements", in: first, isUp: true)
        covers.sheet("announcements", in: second, isUp: false)
        #expect(covers.isCovered(), "another window's change leaves it up")
        #expect(!covers.isCovered(besides: "announcements"), "never covering its own owner")
        covers.sheet("announcements", in: first, isUp: false)
        #expect(!covers.isCovered(), "its window gone")
    }
}
