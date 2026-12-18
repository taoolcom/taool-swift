// Copyright (c) 2026 Primetic
// SPDX-License-Identifier: MIT
// TaoolKit: https://taool.com/docs

import Foundation
import os

/// A file taool serves for the app, the same for every device (TaoolRatings' rules, TaoolAnnouncements' announcements, TaoolPurchases'
/// access groups), asked for with the key and bundle ID, and with the last answer's ETag, so asking when nothing changed has
/// a short answer.
package enum KitFile {
    package enum Answer<Value: Sendable>: Sendable {
        /// What taool sends now, and its version.
        case changed(Value, etag: String?)
        /// The same as the ETag sent.
        case unchanged
        /// The key and bundle ID aren't an account's app.
        case unknownApp
        /// Offline, or taool didn't answer: what was kept stays.
        case failed

        /// What a store keeps after it, from what it kept (`value`): taool's new file, the same, or none for an app taool
        /// doesn't know, each answered `now`; nil when taool didn't answer, everything kept as it was.
        package func kept(_ value: Value?, now: Date) -> (value: Value?, fetchedAt: Date)? {
            switch self {
            case .changed(let new, _): (new, now)
            case .unchanged: (value, now)
            case .unknownApp: (nil, now)
            case .failed: nil
            }
        }
    }

    /// `GET /{path}/{bundleID}?key=` on kit.taool.com, then `query`.
    package static func fetch<Value: Decodable & Sendable>(_ type: Value.Type, path: String, key: String, bundleID: String,
                                                           query: [URLQueryItem] = [], etag: String?, session: URLSession = Kit.session,
                                                           baseURL: URL = Kit.baseURL) async -> Answer<Value> {
        var url = baseURL.appending(path: "\(path)/\(bundleID)")
        url.append(queryItems: [URLQueryItem(name: "key", value: key)] + query)
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 10)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let etag { request.setValue(etag, forHTTPHeaderField: "If-None-Match") }
        do {
            let (data, response) = try await session.data(for: request)
            let http = response as? HTTPURLResponse
            switch http?.statusCode {
            case 200:
                return .changed(try Kit.decoder.decode(Value.self, from: data), etag: http?.value(forHTTPHeaderField: "ETag"))
            case 304:
                return .unchanged
            case 404:
                return .unknownApp
            default:
                return .failed
            }
        } catch {
            return .failed
        }
    }

    /// Said once when taool answers that it doesn't know the app for the key, whichever product asked.
    package static func noticeUnknownApp(_ bundleID: String, log: Logger) {
        Notice.once("taool doesn't know \(bundleID) for this key. Is it one of your apps in taool, and is the key right?", log: log)
    }

    /// A store's file: asked for at each launch, then at most hourly (`RefreshSchedule`), with the last answer's ETag, the
    /// key checked as it's first used (`ServerKeyGuard`) and an unknown app said once. The store keeps what it answers.
    @MainActor package final class Fetcher<Value: Decodable & Sendable> {
        private let path: String
        private let session: URLSession
        private let baseURL: URL
        /// When it was last asked for this launch, and the version taool last sent.
        private var askedAt: Date?
        private var etag: String?

        package init(_ type: Value.Type, path: String, session: URLSession = Kit.session, baseURL: URL = Kit.baseURL) {
            (self.path, self.session, self.baseURL) = (path, session, baseURL)
        }

        /// The answer when the file is due, else nil: no key or bundle ID, or asked for lately (`fetchedAt`, when taool
        /// last answered, kept by the store).
        package func fetchIfDue(key: String, bundleID: String?, fetchedAt: Date?, now: Date, log: Logger) async -> Answer<Value>? {
            guard !key.isEmpty, let bundleID, RefreshSchedule.isDue(askedAt: askedAt, fetchedAt: fetchedAt, now: now) else { return nil }
            ServerKeyGuard.check(key, log: log)
            askedAt = now
            let answer = await KitFile.fetch(Value.self, path: path, key: key, bundleID: bundleID, etag: etag, session: session, baseURL: baseURL)
            switch answer {
            case .changed(_, let etag): self.etag = etag
            case .unknownApp:
                // Whatever taool sends next is new to the store, which keeps nothing for an app taool doesn't know.
                etag = nil
                KitFile.noticeUnknownApp(bundleID, log: log)
            case .unchanged, .failed: break
            }
            return answer
        }
    }
}
