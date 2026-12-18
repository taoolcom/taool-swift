// Copyright (c) 2026 Primetic
// SPDX-License-Identifier: MIT
// TaoolKit: https://taool.com/docs

import SwiftUI
@_exported import TaoolAnalytics
// `.taoolTint`, which TaoolUpdates re-exports too.
@_exported import TaoolCore

/// Announcements you write in the taool app and send with no app update: a banner, a sheet or your own design
/// (`TaoolAnnouncements.Custom`), with a title, a body and a button that opens a link or closes it, from a day and until one
/// if you like, to everyone or to the users your rules pick (taool Pro).
///
/// ```swift
/// ContentView()
///     .taoolAnnouncements(key: "taool_public_…")                 // each scene's root view
///     .taoolAnnouncements(key: "taool_public_…", mode: .held)    // while your onboarding or paywall is up
///     .taoolAnnouncements(key: "taool_public_…", mode: .custom)  // with `TaoolAnnouncements.Custom` somewhere in the app
/// ```
///
/// Each announcement shows once on a device, one a launch at most, never over TaoolKit's update screen or What's New page.
/// Its audience is worked out on the device, so nothing is sent for it. With no answer from taool there's no announcement.
/// Shown and tapped are counted with TaoolAnalytics' check-in, which it includes; no request of its own.
public enum TaoolAnnouncements {
    /// The announcement showing now, or due to show: for your own UI's logic, such as holding a tip back while one is up.
    /// Views reading it update with it. Nil without `.taoolAnnouncements`, or before this launch has heard from taool.
    @MainActor public static var current: TaoolAnnouncement? { AnnouncementStore.shared.current }

    /// When `.taoolAnnouncements` shows an announcement.
    public enum Mode: Sendable, Equatable {
        /// As the announcement's style says, once this launch has heard from taool: TaoolKit's banner or sheet, and a
        /// Custom one as the banner.
        case automatic
        /// Not yet, while your onboarding, paywall or a sheet of your own is up: it shows as soon as this goes back to
        /// `.automatic` or `.custom`.
        case held
        /// As `.automatic`, in an app with `TaoolAnnouncements.Custom` somewhere: an announcement of the Custom style
        /// waits for that view, in your own design, and the taool app says this version has it. A banner or a sheet
        /// is still TaoolKit's.
        case custom
    }

    /// An announcement of the Custom style in your own design, with `.taoolAnnouncements(key:mode: .custom)` around it, which
    /// tells it what to show. Nothing while none is due: a banner or a sheet stays TaoolKit's. TaoolKit still decides when
    /// it shows, counts it once it's on the screen, and remembers it showed.
    ///
    /// ```swift
    /// TaoolAnnouncements.Custom { announcement in
    ///     MyCard {
    ///         Text(announcement.title).font(.headline)
    ///         if let body = announcement.body { Text(body) }
    ///         if let button = announcement.button { Button(button.title, action: announcement.tap) }   // opens its link, or closes it
    ///         if !announcement.buttonCloses { Button("Close", action: announcement.dismiss) }
    ///     }
    /// }
    /// ```
    public struct Custom<Content: View>: View {
        @Environment(\.taoolAnnouncementsScene) private var scene
        @Environment(\.taoolAnnouncementsHeld) private var held
        @Environment(\.scenePhase) private var scenePhase
        @Environment(\.openURL) private var openURL
        private let content: (Presented) -> Content
        private var store: AnnouncementStore { .shared }

        public init(@ViewBuilder content: @escaping (Presented) -> Content) {
            self.content = content
        }

        public var body: some View {
            if let scene, let announcement = mine(in: scene) {
                content(Presented(announcement: announcement, tap: { store.close(tapped: true, opening: openURL) },
                                  dismiss: { store.close(tapped: false, opening: openURL) }))
                .onAppear {
                    store.present(in: scene)
                    store.appeared()
                }
            }
        }

        /// The Custom announcement this draws: the one its scene shows, else the one due, and never a banner or a sheet,
        /// which are the modifier's.
        private func mine(in scene: UUID) -> TaoolAnnouncement? {
            if !store.drawsCustom { store.noteUndeclaredCustom() }
            return (store.shown(in: scene) ?? (mayPresent ? store.due : nil)).flatMap { store.isAppDrawn($0) ? $0 : nil }
        }

        /// The announcement due shows as the modifier's would: none shown, the scene active, nothing of TaoolKit's over it,
        /// and the app not holding it back.
        private var mayPresent: Bool {
            store.presented == nil && !held && scenePhase == .active && !KitCovers.shared.isCovered()
        }
    }

    /// An announcement your own design shows (`TaoolAnnouncements.Custom { announcement in … }`): what it says, and what its buttons do.
    @dynamicMemberLookup
    public struct Presented {
        public let announcement: TaoolAnnouncement
        private let tapAction: () -> Void
        private let dismissAction: () -> Void

        init(announcement: TaoolAnnouncement, tap: @escaping () -> Void, dismiss: @escaping () -> Void) {
            (self.announcement, tapAction, dismissAction) = (announcement, tap, dismiss)
        }

        public subscript<Value>(dynamicMember keyPath: KeyPath<TaoolAnnouncement, Value>) -> Value { announcement[keyPath: keyPath] }

        /// Its button was tapped: opens its link and closes it, counted as tapped; a button without a link only closes it,
        /// as `dismiss()` does, never counted.
        public func tap() { tapAction() }

        /// Closed without its button. It doesn't come back.
        public func dismiss() { dismissAction() }
    }
}

/// An announcement from the taool app, as a device shows it.
public struct TaoolAnnouncement: Identifiable, Sendable, Equatable {
    /// The same on every device: what taool counts it by.
    public let id: String
    public let style: Style
    public let title: String
    public let body: String?
    public let button: Button?

    /// How it shows: you pick it in the taool app.
    public enum Style: String, Sendable, Equatable {
        /// Over the top of the screen, the app moving down for it, until it's closed.
        case banner
        /// A sheet over the app.
        case sheet
        /// In your own design, where your code puts `TaoolAnnouncements.Custom`; TaoolKit's banner in an app without it.
        case custom
    }

    /// Its button: one that opens `url`, or with none, one that closes the announcement.
    public struct Button: Sendable, Equatable {
        public let title: String
        public let url: URL?
    }

    /// Its button only closes it, having no link: the announcement needs no close button of its own beside it.
    public var buttonCloses: Bool { button.map { $0.url == nil } ?? false }
}

extension View {
    /// Shows the app's announcements from taool: put it on the root view of each scene. It asks for them at each launch, then at
    /// most hourly as the app comes to the foreground, and checks in through TaoolAnalytics, which counts them. An announcement's
    /// button takes `.taoolTint`'s colors, else the app's AccentColor.
    ///
    /// - Parameters:
    ///   - key: The account's key, from the taool app's TaoolKit page. Public: it's fine to ship in the app.
    ///   - mode: When an announcement shows: `.held` while your onboarding, paywall or own sheet is up, and `.custom` in
    ///     an app with `TaoolAnnouncements.Custom`, your own design for announcements of the Custom style, which
    ///     otherwise show as TaoolKit's banner.
    ///   - analytics: How much the device tells taool about itself (`TaoolAnalytics.Level`). `.automatic` (recommended) is
    ///     switched between standard and expanded in the taool app; any other level is a code override. `.off` sends
    ///     nothing, so announcements still show but aren't counted.
    ///   - bundleID: The App Store app's bundle ID, when a debug build uses a different one.
    public func taoolAnnouncements(key: String, mode: TaoolAnnouncements.Mode = .automatic, analytics: TaoolAnalytics.Level = .automatic,
                              bundleID: String? = nil) -> some View {
        CheckIns.shared.start(.announcements, key: key, level: analytics, bundleID: bundleID)
        CheckIns.shared.attach(rider: AnnouncementStore.shared)
        // The app's from then on, whichever scene says so, and through a `.held` after it.
        if mode == .custom { AnnouncementStore.shared.drawsCustom = true }
        return modifier(TaoolAnnouncementsModifier(mode: mode))
    }
}

extension AnnouncementStore {
    /// Closes the announcement shown, its button's link opened first when it's its button that closed it (`tapped`).
    func close(tapped: Bool, opening openURL: OpenURLAction) {
        if tapped, let url = presented?.announcement.button?.url { openURL(url) }
        withAnimation { close(tapped: tapped) }
    }
}

extension EnvironmentValues {
    /// The scene `TaoolAnnouncements.Custom` shows an announcement in, from `.taoolAnnouncements` around it, and whether
    /// that holds announcements back (`mode: .held`).
    @Entry var taoolAnnouncementsScene: UUID? = nil
    @Entry var taoolAnnouncementsHeld = false
}

struct TaoolAnnouncementsModifier: ViewModifier {
    let mode: TaoolAnnouncements.Mode

    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL
    @State private var scene = UUID()
    private var store: AnnouncementStore { .shared }
    private var covers: KitCovers { .shared }
    /// Its sheet and banner in `KitCovers`.
    static let sheetOwner = "announcements"

    /// The announcement this scene draws, as TaoolKit's banner or sheet: never one `TaoolAnnouncements.Custom` draws.
    private var shown: TaoolAnnouncement? {
        store.shown(in: scene).flatMap { store.isAppDrawn($0) ? nil : $0 }
    }

    func body(content: Content) -> some View {
        let shown = shown
        content
            .environment(\.taoolAnnouncementsScene, scene)
            .environment(\.taoolAnnouncementsHeld, mode == .held)
            .safeAreaInset(edge: .top) {
                // A Custom one too, in an app with no design of its own for it.
                if let shown, shown.style != .sheet {
                    AnnouncementBanner(announcement: shown, close: close)
                        .onAppear {
                            store.appeared()
                            covers.banner(Self.sheetOwner, in: scene, isUp: true)
                        }
                        .onDisappear { covers.banner(Self.sheetOwner, in: scene, isUp: false) }
                }
            }
            .sheet(item: Binding { shown?.style == .sheet ? shown : nil } set: { if $0 == nil { close(tapped: false) } }) { announcement in
                // Over the app from when it's on screen, never from when it's asked for: a sheet SwiftUI refuses (one of
                // the app's own is up) never covers the app for the rest of the launch.
                AnnouncementSheet(announcement: announcement, close: close)
                    .onAppear {
                        store.appeared()
                        covers.sheet(Self.sheetOwner, in: scene, isUp: true)
                    }
                    .onDisappear { covers.sheet(Self.sheetOwner, in: scene, isUp: false) }
            }
            .animation(.default, value: shown)
            // TaoolKit's draws as the scene is active, nothing of TaoolKit's is over it or showing a banner (a rating
            // banner's), and the app isn't holding it back; one the app draws waits for `TaoolAnnouncements.Custom`.
            .onChange(of: PresentWhen(due: store.due?.id, appDrawn: store.due.map(store.isAppDrawn) ?? false, mode: mode,
                                      active: scenePhase == .active,
                                      covered: covers.isCovered(besides: Self.sheetOwner) || covers.hasBanner(besides: Self.sheetOwner)),
                      initial: true) { _, when in
                if when.due != nil, !when.appDrawn, when.mode != .held, when.active, !when.covered { store.present(in: scene) }
            }
            .modifier(SceneUse { await AnnouncementStore.shared.becameActive(scene: $0) } left: { AnnouncementStore.shared.left(scene: $0) })
            .onDisappear {
                store.sceneGone(scene)
                covers.sheet(Self.sheetOwner, in: scene, isUp: false)
                covers.banner(Self.sheetOwner, in: scene, isUp: false)
            }
            .modifier(TaoolAnalyticsModifier())
    }

    private func close(tapped: Bool) {
        store.close(tapped: tapped, opening: openURL)
    }

    /// What an announcement showing waits on.
    private struct PresentWhen: Equatable {
        let due: String?
        let appDrawn: Bool
        let mode: TaoolAnnouncements.Mode
        let active: Bool
        let covered: Bool
    }
}
