// Copyright (c) 2026 Primetic
// SPDX-License-Identifier: MIT
// TaoolKit: https://taool.com/docs

import SwiftUI

/// A banner of TaoolKit's, an announcement's and TaoolRatings': its title and body, its button, and a close button but beside a
/// button that only closes it (`showsClose` false). Over the top of the screen (`overTop`), swiped up, it closes as its close
/// button does, a swipe down only giving a little; where the app puts it, it's as wide as it's given, with no padding of
/// its own and no swipe, which a scroll view around it would take. `close` says whether its button closed it.
package struct KitBanner: View {
    let title: String
    let message: String?
    let button: String?
    let showsClose: Bool
    /// The close button's spoken label, in the app's language.
    let closeLabel: String
    let overTop: Bool
    let close: (_ tapped: Bool) -> Void

    package init(title: String, message: String?, button: String?, showsClose: Bool, closeLabel: String, overTop: Bool = true,
                 close: @escaping (_ tapped: Bool) -> Void) {
        (self.title, self.message, self.button, self.showsClose, self.closeLabel, self.overTop, self.close) =
            (title, message, button, showsClose, closeLabel, overTop, close)
    }

    package var body: some View {
        let banner = HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline)
                if let message {
                    Text(message)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
            if let button {
                AccentButton { close(true) } label: { Text(button) }
                    .buttonBorderShape(.capsule)
            }
            if showsClose {
                Button { close(false) } label: {
                    Image(systemName: "xmark")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .padding(4)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(closeLabel)
            }
        }
        .padding(12)
        .bannerBackground()
        .accessibilityElement(children: .contain)
        .accessibilityAction(.escape) { close(false) }
        if overTop {
            banner.modifier(SwipesUp { close(false) })
        } else {
            banner
        }
    }
}

/// Over the top of the screen: swiped up 30 points, or flung past 80, it closes; less, it springs back. Past a tap's wobble
/// before it moves, so its buttons still take taps. tvOS has no drag: its close button does.
private struct SwipesUp: ViewModifier {
    let close: () -> Void
    /// How far it's being dragged, up negative.
    @State private var drag: CGFloat = 0
    /// Whether a drag is under way: false again once it ends or the system cancels it (a pull from the screen's top edge
    /// opening Notification Center), which never calls `onEnded`, so a cancelled drag springs back rather than staying.
    @GestureState private var dragging = false
    /// Swiped away, so the drag's end leaves it where it is as it goes.
    @State private var swiped = false

    func body(content: Content) -> some View {
        content
            .offset(y: drag < 0 ? drag : drag / 6)
            #if !os(tvOS)
            .gesture(
                DragGesture(minimumDistance: 8)
                    .updating($dragging) { _, dragging, _ in dragging = true }
                    .onChanged { drag = $0.translation.height }
                    .onEnded { swipe in
                        if swipe.translation.height < -30 || swipe.predictedEndTranslation.height < -80 {
                            swiped = true
                            close()
                        }
                    }
            )
            .onChange(of: dragging) { _, dragging in
                if !dragging, !swiped { withAnimation(.spring(duration: 0.3)) { drag = 0 } }
            }
            #endif
            .padding([.horizontal, .top])
            .transition(.move(edge: .top).combined(with: .opacity))
    }
}
