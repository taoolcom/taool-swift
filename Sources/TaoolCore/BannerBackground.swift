// Copyright (c) 2026 Primetic
// SPDX-License-Identifier: MIT
// TaoolKit: https://taool.com/docs

import SwiftUI

extension View {
    /// A banner's background, TaoolUpdates' and TaoolAnnouncements': the system's glass, or its material where there's none
    /// (before glass, and on visionOS, whose windows are glass).
    @ViewBuilder package func bannerBackground() -> some View {
        #if os(visionOS)
        background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        #else
        if #available(iOS 26, macOS 26, watchOS 26, tvOS 26, *) {
            glassEffect(.regular, in: .rect(cornerRadius: 20))
        } else {
            background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        #endif
    }
}
