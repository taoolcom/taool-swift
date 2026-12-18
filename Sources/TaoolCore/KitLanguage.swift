// Copyright (c) 2026 Primetic
// SPDX-License-Identifier: MIT
// TaoolKit: https://taool.com/docs

import Foundation
import os

/// Which language TaoolKit's own text speaks, a product's screens alike (TaoolUpdates' prompts,
/// TaoolAnnouncements' and TaoolRatings'): the app's, never the device's, in the closest of TaoolKit's languages.
package enum KitLanguage {
    /// The language TaoolKit's own text speaks in every product: the developer's lock as taool last said it (`LanguageLock`),
    /// else the language the app runs in.
    package static var current: String { LanguageLock.shared.spoken }

    /// The languages TaoolKit's own text comes in, BCP 47, English first.
    package static let all = [
        "en", "ar", "ca", "cs", "da", "de", "el", "es", "es-MX", "fi", "fr", "fr-CA", "he", "hi", "hr", "hu",
        "id", "it", "ja", "ko", "ms", "nb", "nl", "pl", "pt-BR", "pt-PT", "ro", "ru", "sk", "sv", "th", "tr",
        "uk", "vi", "zh-Hans", "zh-Hant", "zh-HK",
    ]

    /// The closest of `candidates` to `identifier`: the same one, else the same language and
    /// script in the nearest region ("es-AR" → "es-MX", "pt" → "pt-BR"). Never another script:
    /// "zh-HK" is never "zh-Hans". Nil when none is in that language.
    package static func closest(to identifier: String, in candidates: [String]) -> String? {
        let wanted = normalized(identifier)
        if let same = candidates.first(where: { normalized($0).caseInsensitiveCompare(wanted) == .orderedSame }) { return same }

        let target = Locale.Language(identifier: Locale.Language(identifier: wanted).maximalIdentifier)
        let regions = containingRegions(target.region)
        var best: (candidate: String, distance: Int, hasRegion: Bool)?
        for candidate in candidates {
            let given = Locale.Language(identifier: normalized(candidate))
            let language = Locale.Language(identifier: given.maximalIdentifier)
            guard language.languageCode == target.languageCode, language.script == target.script else { continue }
            // How far up the target's regions the nearest one both are in: a country, then its
            // part of the world, then the world.
            let distance = containingRegions(language.region).compactMap { regions.firstIndex(of: $0) }.min() ?? regions.count
            // A tie goes to the language's general form ("fr" over "fr-CA" for Belgium), then the list's order.
            let hasRegion = given.region != nil
            if best.map({ distance < $0.distance || distance == $0.distance && !hasRegion && $0.hasRegion }) ?? true {
                best = (candidate, distance, hasRegion)
            }
        }
        return best?.candidate
    }

    /// The one of TaoolKit's own languages (`all`) closest to `identifier`, else English: whose table a product's text is read from.
    package static func closest(to identifier: String) -> String { closest(to: identifier, in: all) ?? "en" }

    /// Hyphens, and Norwegian as Bokmål: iOS says "nb", some apps' folders "no".
    package static func normalized(_ identifier: String) -> String {
        let hyphenated = identifier.replacingOccurrences(of: "_", with: "-")
        let parts = hyphenated.split(separator: "-", maxSplits: 1)
        guard parts.first?.lowercased() == "no" else { return hyphenated }
        return (["nb"] + parts.dropFirst()).joined(separator: "-")
    }

    /// Each of `all`'s `.lproj` in a product's bundle, by its name in `all`: read straight from its table, since the bundle's
    /// own lookup follows the device's languages and not the app's.
    package static func tables(in bundle: Bundle) -> [String: Bundle] {
        var tables: [String: Bundle] = [:]
        for name in bundle.localizations {
            let normalized = normalized(name)
            guard let language = all.first(where: { $0.caseInsensitiveCompare(normalized) == .orderedSame }),
                  let path = bundle.path(forResource: name, ofType: "lproj"), let table = Bundle(path: path)
            else { continue }
            tables[language] = table
        }
        return tables
    }

    /// The text for `key` in `language`'s table, or English's where it lacks it, or the key.
    package static func text(_ key: String, language: String, tables: [String: Bundle]) -> String {
        let english = tables["en"]?.localizedString(forKey: key, value: key, table: nil) ?? key
        return tables[language]?.localizedString(forKey: key, value: english, table: nil) ?? english
    }

    /// A region and the ones it's in, up to the world. Latin America ("es-419") is in the Americas.
    private static func containingRegions(_ region: Locale.Region?) -> [String] {
        var chain: [String] = []
        var next = region
        while let region = next {
            chain.append(region.identifier)
            next = region.identifier == "419" ? Locale.Region("019") : region.containingRegion
        }
        return chain
    }
}

/// The language the developer locked TaoolKit's own text to in the taool app (the update prompts' language, for an app in one
/// language whose bundle doesn't say which), as the last of taool's answers that carries it said: update prompts' policy, or
/// another product's. Kept in a file, so a product without an answer of its own yet speaks it from launch. Nil: the app's.
package final class LanguageLock: Sendable {
    package static let shared = LanguageLock(file: .inAppSupport("language.json"))

    package struct Kept: FileState {
        package var language: String?
        package var heardAt: Date?
        package init() {}
    }

    /// Heard again this soon, the same lock isn't written again.
    package static let keptFor: TimeInterval = 24 * 60 * 60

    private let file: StateFile<Kept>
    private let kept: OSAllocatedUnfairLock<Kept>

    package init(file: StateFile<Kept>) {
        self.file = file
        kept = OSAllocatedUnfairLock(initialState: file.read() ?? Kept())
    }

    /// The lock, BCP 47 ("sv"); nil for none, or none heard yet.
    package var language: String? { kept.withLock { $0.language } }

    /// The language TaoolKit's own text speaks by this lock: it, else the language the app runs in (`KitLanguage.current` is
    /// the shared one's).
    package var spoken: String { language ?? RunningApp.language }

    /// Nothing of taool's has said for `keptFor`, or ever: a product with no answer of its own asks.
    package func isStale(now: Date = .now) -> Bool { kept.withLock { Self.isStale($0, now: now) } }

    private static func isStale(_ kept: Kept, now: Date) -> Bool { kept.heardAt.map { now.timeIntervalSince($0) >= keptFor } ?? true }

    /// An answer said the lock is `language` (nil: none).
    package func heard(_ language: String?, now: Date = .now) {
        let changed: Kept? = kept.withLock { state in
            guard state.language != language || Self.isStale(state, now: now) else { return nil }
            state.language = language
            state.heardAt = now
            return state
        }
        if let changed { file.write(changed) }
    }
}
