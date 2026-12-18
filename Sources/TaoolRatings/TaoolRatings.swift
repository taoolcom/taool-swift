// Copyright (c) 2026 Primetic
// SPDX-License-Identifier: MIT
// TaoolKit: https://taool.com/docs

import StoreKit
import SwiftUI
@_exported import TaoolAnalytics
// `.taoolTint`, which the banner's Rate takes, as TaoolUpdates' and TaoolAnnouncements' buttons do.
@_exported import TaoolCore

#if !os(iOS) && !os(macOS) && !os(visionOS)
// The App Store's rating prompt (`requestReview`) is on iOS, iPadOS, the Mac and visionOS alone.
#error("TaoolRatings supports iOS, macOS and visionOS apps, where the App Store has a rating prompt.")
#endif

/// Asks for an App Store rating at the moments your app names as good, by rules you set in the taool app with no app
/// update: how it asks (the App Store's prompt, or a banner whose Rate opens the App Store's page for writing a review),
/// which moments ask, who's asked (subscribers, users who reached a milestone…, taool Pro), how many days after install
/// and how many sessions in, and how many versions apart. The rules are the taool app's alone: your code names the moments
/// and where the banner goes, never when or whom it asks.
///
/// ```swift
/// ContentView()
///     .taoolRatings(key: "taool_public_…")   // each scene's root view
///
/// TaoolRatings.record("workout-finished")   // a good moment: asks, when the rules allow it
/// TaoolRatings.recordError()                // something went wrong: no ask for a day
///
/// ReviewLink()                              // a row in your Settings: the App Store's page for writing a review
/// ```
///
/// Nothing asks until the device has heard from taool and you've turned it on in the taool app. It never asks in the first
/// day after install or the first session (but in DEBUG builds, so it can be checked on a fresh install), after an error
/// the app reports, twice in one version, more than three times a year, while a newer version is out, in a version whose
/// ratings are dropping, once the banner was answered on any of the user's devices, or over TaoolKit's update screen,
/// sheets or another of its banners. Asks, the banner's answers and `ReviewLink`'s taps are counted with TaoolAnalytics'
/// check-in, which it includes, so the taool app shows them beside the ratings that came in; no request of its own.
public enum TaoolRatings {
    /// Records a good moment: the user finished something, reached a milestone, came back for the tenth time. It asks
    /// for a rating now if the rules allow it, and taool learns the moment's name, for the taool app's list of which ones
    /// ask. Call it every time; the rules decide. Name moments like experiment goals: letters, digits, ".", "_" and "-",
    /// up to 64. Safe to call from any thread.
    public static func record(_ moment: String) {
        Task { @MainActor in await RatingStore.shared.moment(moment) }
    }

    /// Records that something went wrong for the user (a failed sync, a purchase that didn't go through): no rating
    /// prompt for the rest of the session, nor for a day. Safe to call from any thread.
    public static func recordError() {
        Task { @MainActor in RatingStore.shared.error() }
    }

    /// Forgets that this device asked, that the banner was answered and the last error, so the next moment the rules allow
    /// asks again, to check it as many times as you like. Only in DEBUG builds.
    @MainActor
    public static func reset() {
        #if DEBUG
        RatingStore.shared.reset()
        #endif
    }

    /// Where the banner shows, when the taool app asks with it.
    public enum BannerPlacement: Sendable {
        /// At the top, over a navigation bar there, the app's content moving down for it.
        case top
        /// Only where you put `TaoolRatings.Banner()`, such as the top of a home screen's scroll view, scrolling with it.
        case inline
    }

    /// The rating banner where you put it, with `.taoolRatings(key:banner: .inline)` on the root view around it, which
    /// tells it when to show. Nothing until a moment asks with the banner, nor once it's answered; it waits on screens
    /// without it until the user comes to one with it, for the rest of the session. It's as wide as you give it, with no
    /// padding of its own.
    ///
    /// ```swift
    /// ScrollView {
    ///     TaoolRatings.Banner()
    ///     …
    /// }
    /// ```
    ///
    /// Or in your own design: TaoolKit still decides when it shows, opens the App Store's page for writing a review, and
    /// remembers the answer.
    ///
    /// ```swift
    /// TaoolRatings.Banner { ask in
    ///     MyCard {
    ///         Text(ask.title).font(.headline)
    ///         Text(ask.message)
    ///         Button(ask.button, action: ask.rate)
    ///         Button("Not Now", action: ask.dismiss)
    ///     }
    /// }
    /// ```
    public struct Banner<Content: View>: View {
        @Environment(\.taoolRatingsScene) private var scene
        @Environment(\.scenePhase) private var scenePhase
        @Environment(\.openURL) private var openURL
        /// Nil: TaoolKit's own banner.
        let content: ((BannerAsk) -> Content)?
        private var store: RatingStore { .shared }
        private var covers: KitCovers { .shared }

        /// The banner in your own design, from what `ask` says and does.
        public init(@ViewBuilder content: @escaping (BannerAsk) -> Content) {
            self.content = content
        }

        public var body: some View {
            if let scene, store.banner != nil, store.bannerScene == scene || store.bannerScene == nil && mayPresent {
                let ask = BannerAsk { store.answer(rated: $0, opening: openURL) }
                Group {
                    if let content {
                        content(ask)
                    } else {
                        KitBanner(title: ask.title, message: ask.message, button: ask.button, showsClose: true,
                                  closeLabel: RatingText.close, overTop: false) { store.answer(rated: $0, opening: openURL) }
                    }
                }
                .onAppear {
                    store.presentBanner(in: scene)
                    store.bannerAppeared()
                    covers.banner(TaoolRatingsModifier.bannerOwner, in: scene, isUp: true)
                }
                .onDisappear { covers.banner(TaoolRatingsModifier.bannerOwner, in: scene, isUp: false) }
            }
        }

        /// The banner due shows as the modifier's would: the scene active, nothing of TaoolKit's over it or another of its
        /// banners up.
        private var mayPresent: Bool {
            scenePhase == .active && !covers.isCovered() && !covers.hasBanner(besides: TaoolRatingsModifier.bannerOwner)
        }
    }

    /// What a banner shows and does (`TaoolRatings.Banner { ask in … }`): TaoolKit's words, in your app's language.
    public struct BannerAsk {
        /// "Enjoying Chequered?", with your app's name.
        public let title = RatingText.title
        /// "A rating on the App Store helps others find it."
        public let message = RatingText.message
        /// The label for the button that rates: "Rate".
        public let button = RatingText.rate
        private let answer: (_ rated: Bool) -> Void

        init(answer: @escaping (_ rated: Bool) -> Void) {
            self.answer = answer
        }

        /// Opens the App Store's page for writing a review of your app, and closes the banner for good.
        public func rate() { answer(true) }

        /// Closes the banner for good: it never asks this user again, on any of their devices.
        public func dismiss() { answer(false) }
    }
}

extension TaoolRatings.Banner where Content == EmptyView {
    /// TaoolKit's own banner.
    public init() {
        content = nil
    }
}

/// A button that opens the App Store's page for writing a review of your app, for a row in your Settings or About screen,
/// where users who want to rate go looking: it's always there and never asks by itself, so asking stays with the App
/// Store's prompt or the banner, at the moments the taool app picks. Its taps are counted in the taool app. Needs
/// `.taoolRatings(key:)` on the scene's root view.
///
/// ```swift
/// Section {
///     ReviewLink()                                                       // "Rate on the App Store", in your app's language
///     ReviewLink { title in Label(title, systemImage: "star") }           // those words in your own look
/// }
/// ```
public struct ReviewLink<Label: View>: View {
    @Environment(\.openURL) private var openURL
    private let label: Label

    /// A link with your own label.
    public init(@ViewBuilder label: () -> Label) {
        self.label = label()
    }

    /// A link in your own look with TaoolKit's words, "Rate on the App Store" in your app's language.
    public init(@ViewBuilder label: (_ title: String) -> Label) {
        self.label = label(RatingText.link)
    }

    public var body: some View {
        Button {
            Task {
                let store = RatingStore.shared
                guard let url = await store.writeReviewURL() else { return }
                store.linkTapped()
                openURL(url)
            }
        } label: {
            label
        }
    }
}

extension ReviewLink where Label == Text {
    /// "Rate on the App Store", in your app's language.
    public init() {
        label = Text(RatingText.link)
    }

    /// A link labeled with your own text, from your app's string catalog.
    public init(_ titleKey: LocalizedStringKey) {
        label = Text(titleKey)
    }
}

extension View {
    /// Asks for App Store ratings at the moments the app records (`TaoolRatings.record`), by the rules set in the taool app:
    /// put it on the root view of each scene. It reads the rules at each launch, then at most hourly, and checks in through
    /// TaoolAnalytics, which counts the asks.
    ///
    /// - Parameters:
    ///   - key: The account's key, from the taool app's TaoolKit page. Public: it's fine to ship in the app.
    ///   - banner: Where the banner shows when the taool app asks with it: at the top, the app's content moving down for
    ///     it, or `.inline`, only where you put `TaoolRatings.Banner()`.
    ///   - analytics: How much the device tells taool about itself (`TaoolAnalytics.Level`). `.automatic` (recommended) is
    ///     switched between standard and expanded in the taool app; any other level is a code override. `.off` sends
    ///     nothing, so asks still follow the rules but aren't counted, an audience's milestones never match, and the
    ///     banner's answer holds on this device alone.
    ///   - bundleID: The App Store app's bundle ID, when a debug build uses a different one.
    public func taoolRatings(key: String, banner: TaoolRatings.BannerPlacement = .top, analytics: TaoolAnalytics.Level = .automatic,
                             bundleID: String? = nil) -> some View {
        CheckIns.shared.start(.ratings, key: key, level: analytics, bundleID: bundleID)
        CheckIns.shared.attach(rider: RatingStore.shared)
        return modifier(TaoolRatingsModifier(placement: banner))
    }
}

extension EnvironmentValues {
    /// The scene `TaoolRatings.Banner` shows the banner in, from `.taoolRatings(key:banner: .inline)` around it.
    @Entry var taoolRatingsScene: UUID? = nil
}

extension RatingStore {
    /// Answers the banner, the App Store's page for writing a review opened when it's Rate.
    func answer(rated: Bool, opening openURL: OpenURLAction) {
        if rated {
            Task {
                if let url = await writeReviewURL() { openURL(url) }
            }
        }
        withAnimation { answerBanner(rated: rated) }
    }
}

/// A scene's part: its sessions, while it's active the App Store's prompt for an ask (`RatingStore.asker`), and the banner
/// over its top, unless the app puts it inline (`TaoolRatings.Banner`).
struct TaoolRatingsModifier: ViewModifier {
    let placement: TaoolRatings.BannerPlacement

    @Environment(\.requestReview) private var requestReview
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL
    @State private var scene = UUID()
    private var store: RatingStore { .shared }
    private var covers: KitCovers { .shared }
    /// Its banner in `KitCovers`.
    static let bannerOwner = "ratings"

    /// This scene draws the banner over its top now.
    private var showsBanner: Bool {
        placement == .top && store.banner != nil && store.bannerScene == scene
    }

    func body(content: Content) -> some View {
        content
            .environment(\.taoolRatingsScene, placement == .inline ? scene : nil)
            .safeAreaInset(edge: .top) {
                if showsBanner {
                    KitBanner(title: RatingText.title, message: RatingText.message, button: RatingText.rate, showsClose: true,
                              closeLabel: RatingText.close) { store.answer(rated: $0, opening: openURL) }
                        .onAppear {
                            store.bannerAppeared()
                            covers.banner(Self.bannerOwner, in: scene, isUp: true)
                        }
                        .onDisappear { covers.banner(Self.bannerOwner, in: scene, isUp: false) }
                }
            }
            .animation(.default, value: showsBanner)
            // The banner draws as the scene is active, with nothing of TaoolKit's over it or another of its banners up.
            .onChange(of: BannerWhen(due: store.banner != nil, active: scenePhase == .active,
                                     covered: covers.isCovered() || covers.hasBanner(besides: Self.bannerOwner)), initial: true) { _, when in
                if placement == .top, when.due, when.active, !when.covered { store.presentBanner(in: scene) }
            }
            .modifier(SceneUse { await RatingStore.shared.becameActive(scene: $0) } left: { RatingStore.shared.left(scene: $0) })
            .onChange(of: scenePhase == .active, initial: true) { _, active in hand(active) }
            .onDisappear {
                store.asker(for: scene, nil)
                store.bannerSceneGone(scene)
                covers.banner(Self.bannerOwner, in: scene, isUp: false)
            }
            .modifier(TaoolAnalyticsModifier())
    }

    /// The store can show the prompt here while the scene is active, and not once it isn't.
    private func hand(_ active: Bool) {
        guard active else { return store.asker(for: scene, nil) }
        let request = requestReview
        store.asker(for: scene) { request() }
    }

    /// What the banner showing waits on.
    private struct BannerWhen: Equatable {
        let due: Bool
        let active: Bool
        let covered: Bool
    }
}

/// TaoolRatings' own text, in the developer's language lock or the language the app runs in, never the device's, as every
/// product's (`KitLanguage.current`).
enum RatingText {
    /// Read once: the app's language doesn't change while it runs, and a lock heard later this launch reaches it at the next.
    static let title = String(format: text("rating.title"), RunningApp.name ?? "")
    static let message = text("rating.message")
    static let rate = text("rating.rate")
    static let close = text("rating.close")
    static let link = text("rating.link")

    static func text(_ key: String) -> String {
        KitLanguage.text(key, language: KitLanguage.closest(to: KitLanguage.current), tables: tables)
    }

    /// Each language's `.lproj`, by its name in `KitLanguage.all`.
    static let tables = KitLanguage.tables(in: .module)
}
