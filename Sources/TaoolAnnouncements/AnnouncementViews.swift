// Copyright (c) 2026 Primetic
// SPDX-License-Identifier: MIT
// TaoolKit: https://taool.com/docs

import SwiftUI
import TaoolCore

/// A banner announcement over the top of the screen (`KitBanner`): its title and body, its button, and a close button but beside a
/// button that only closes it (`buttonCloses`). `close` opens the button's link when it's tapped.
struct AnnouncementBanner: View {
    let announcement: TaoolAnnouncement
    let close: (_ tapped: Bool) -> Void

    var body: some View {
        KitBanner(title: announcement.title, message: announcement.body, button: announcement.button?.title, showsClose: !announcement.buttonCloses,
                  closeLabel: AnnouncementText.close, close: close)
    }
}

/// A sheet announcement: its title and body, which scroll where they don't fit, its button below them, and a close button over
/// its top corner but with a button that only closes it (`buttonCloses`); a swipe down closes it either way. As tall as
/// what it says, never taller: a few words are a short sheet, and the most a sheet can be still scrolls.
struct AnnouncementSheet: View {
    let announcement: TaoolAnnouncement
    let close: (_ tapped: Bool) -> Void
    /// How tall its title and body are, and its button: the sheet's height. Until they're measured, medium.
    @State private var textHeight: CGFloat?
    @State private var buttonHeight: CGFloat = 0

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text(announcement.title)
                        .font(.title.bold())
                        // Clear of the close button.
                        .padding(.trailing, announcement.buttonCloses ? 0 : 32)
                    if let body = announcement.body {
                        Text(body)
                            .font(.body)
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 24)
                // Its first line level with the close button.
                .padding(.top, 20)
                .padding(.bottom, announcement.button == nil ? 24 : 0)
                .onGeometryChange(for: CGFloat.self, of: \.size.height) { textHeight = $0 }
            }
            .scrollBounceBehavior(.basedOnSize)
            // What a sheet that fits its content (the Mac's, an iPad's) takes it to be.
            .frame(idealHeight: textHeight)
            if let button = announcement.button {
                AccentButton { close(true) } label: {
                    Text(button.title)
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                }
                .padding(24)
                .onGeometryChange(for: CGFloat.self, of: \.size.height) { buttonHeight = $0 }
            }
        }
        .overlay(alignment: .topTrailing) {
            if !announcement.buttonCloses {
                Button { close(false) } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.title2)
                        .symbolRenderingMode(.hierarchical)
                        .foregroundStyle(.secondary)
                        .frame(width: 44, height: 44)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .padding(12)
                .accessibilityLabel(AnnouncementText.close)
            }
        }
        #if os(iOS)
        .presentationDetents([textHeight.map { .height($0 + buttonHeight) } ?? .medium])
        .modifier(FittedOnIPad())
        #endif
        #if os(macOS)
        .frame(minWidth: 360, idealWidth: 420, minHeight: 120, maxHeight: 640)
        #endif
    }
}

#if os(iOS)
/// An iPad's sheet is a form whose height ignores detents: there, its content's height, from iOS 18.
private struct FittedOnIPad: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 18, *) {
            content.presentationSizing(.form.fitted(horizontal: false, vertical: true))
        } else {
            content
        }
    }
}
#endif

/// TaoolAnnouncements' own text, in the developer's language lock or the language the app runs in, never the device's, as every
/// product's (`KitLanguage.current`): the developer writes the announcement, so only the close button's label is TaoolKit's.
enum AnnouncementText {
    /// Read once: the app's language doesn't change while it runs, and a lock heard later this launch reaches it at the next.
    static let close = text("announcement.close", language: KitLanguage.current)

    /// The text in the table closest to `language`, as update prompts pick theirs (`KitLanguage`), else English's.
    static func text(_ key: String, language: String) -> String {
        KitLanguage.text(key, language: KitLanguage.closest(to: language), tables: tables)
    }

    /// Each language's `.lproj`, by its name in `KitLanguage.all`.
    static let tables = KitLanguage.tables(in: .module)
}
