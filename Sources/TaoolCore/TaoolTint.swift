// Copyright (c) 2026 Primetic
// SPDX-License-Identifier: MIT
// TaoolKit: https://taool.com/docs

import SwiftUI

// Public here, in TaoolCore, and reached through TaoolUpdates and TaoolAnnouncements, which both re-export it, so an app with
// either or both writes `.taoolTint` once and it's never ambiguous.
extension View {
    /// The colors TaoolKit's own buttons draw in, update prompts', What's New's and announcements': `color` fills the buttons
    /// and colors the icons, and `label` is the buttons' text. Without it they're the app's AccentColor, the label worked
    /// out as below. Like `.tint`, it reaches only what's inside it, so put it after `.taoolUpdatePrompts`,
    /// `.taoolWhatsNew` and `.taoolAnnouncements`, or on a view around them.
    ///
    /// ```swift
    /// ContentView()
    ///     .taoolUpdatePrompts(key: "taool_public_…")
    ///     .taoolTint(.orange)                  // the label white or black, whichever reads
    ///  // .taoolTint(.yellow, label: .white)   // the label as given
    /// ```
    ///
    /// - Parameters:
    ///   - color: The buttons' fill and the icons. An asset catalog color with a dark appearance follows the appearance.
    ///   - label: The buttons' text, as given, with no contrast check; an asset catalog color follows the appearance too.
    ///     Nil: black on a light `color` (a yellow, a pale gold) and white otherwise, as iOS labels its blue, green and orange.
    public func taoolTint(_ color: Color, label: Color? = nil) -> some View {
        environment(\.taoolTint, TaoolTint(fill: color, label: label))
    }
}

/// `.taoolTint`'s colors.
package struct TaoolTint: Equatable {
    package let fill: Color
    package let label: Color?

    package init(fill: Color, label: Color?) {
        (self.fill, self.label) = (fill, label)
    }
}

extension EnvironmentValues {
    @Entry package var taoolTint = TaoolTint(fill: .accentColor, label: nil)
}

/// TaoolKit's buttons' label, resolved where it's drawn: the tint's, else black past a relative luminance of 0.5 and
/// white below, so the system's blue, green and orange keep white, as iOS draws them.
package struct TaoolTintLabel: ShapeStyle {
    package init() {}

    package func resolve(in environment: EnvironmentValues) -> Color {
        let tint = environment.taoolTint
        if let label = tint.label { return label }
        let fill = tint.fill.resolve(in: environment)
        let luminance = 0.2126 * fill.linearRed + 0.7152 * fill.linearGreen + 0.0722 * fill.linearBlue
        return luminance > 0.5 ? .black : .white
    }
}

/// TaoolKit's filled button: Update's in the prompts and What's New, an announcement's own. `.borderedProminent` labels in white
/// whatever the fill, and a `.tint` can't be read, so it's filled with a color TaoolKit was given, which the label is
/// worked out from.
package struct AccentButton<Label: View>: View {
    let action: () -> Void
    let label: Label
    @Environment(\.taoolTint) private var tint

    package init(action: @escaping () -> Void, @ViewBuilder label: () -> Label) {
        self.action = action
        self.label = label()
    }

    package var body: some View {
        Button(action: action) {
            label.foregroundStyle(TaoolTintLabel())
        }
        .buttonStyle(.borderedProminent)
        .tint(tint.fill)
    }
}
