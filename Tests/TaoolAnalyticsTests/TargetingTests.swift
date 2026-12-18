// Copyright (c) 2026 Primetic
// SPDX-License-Identifier: MIT
// TaoolKit: https://taool.com/docs

import Foundation
import TaoolCore
import Testing
@testable import TaoolAnalytics

@Suite struct TargetingTests {
    private func holds(_ attribute: String, _ op: String = "is", values: [String] = [], subscriber: Bool?,
                       nonConsumables: Set<String>? = nil) -> Bool {
        var facts = TargetFacts()
        (facts.subscriber, facts.nonConsumables) = (subscriber, nonConsumables)
        return Targeting.matches([TargetCondition(attribute: attribute, op: op, values: values)], facts)
    }

    @Test func payingIsASubscriberOrALifetimePurchaseItNames() {
        let lifetime = ["com.example.pro.lifetime"]
        #expect(holds("paying", subscriber: true) && holds("paying", values: lifetime, subscriber: true))
        #expect(holds("paying", values: lifetime, subscriber: false, nonConsumables: ["com.example.pro.lifetime"]))
        #expect(!holds("paying", values: lifetime, subscriber: false, nonConsumables: ["com.example.remove.ads"]),
                "a non-consumable no access group has")
        #expect(holds("paying", "isnot", values: lifetime, subscriber: false, nonConsumables: ["com.example.remove.ads"]))
    }

    @Test func payingNamingNoneIsSubscriber() {
        let owned: Set<String> = ["com.example.pro.lifetime"]
        #expect(!holds("paying", subscriber: false, nonConsumables: owned) && holds("paying", "isnot", subscriber: false, nonConsumables: owned))
        #expect(holds("paying", subscriber: true) == holds("subscriber", subscriber: true))
    }

    @Test func neitherBeforeStoreKitHasSaid() {
        for op in ["is", "isnot"] {
            #expect(!holds("paying", op, subscriber: nil) && !holds("subscriber", op, subscriber: nil))
            #expect(!holds("paying", op, values: ["com.example.pro.lifetime"], subscriber: false, nonConsumables: nil),
                    "what it owns not yet read")
        }
    }

    @Test func keptWithItsNonConsumables_anOlderFilesPayingLeftBehind() throws {
        var facts = TargetFacts(appTransactionID: "7001")
        (facts.subscriber, facts.nonConsumables) = (false, ["com.example.pro.lifetime"])
        let kept = try Kit.decoder.decode(TargetFacts.self, from: Kit.encoder.encode(facts))
        #expect(kept.nonConsumables == ["com.example.pro.lifetime"] && kept.subscriber == false)
        let older = try Kit.decoder.decode(TargetFacts.self, from: Data(#"{"appTransactionID":"7001","isTestBuild":false,"products":[],"subscriber":false,"paying":true}"#.utf8))
        #expect(older.subscriber == false && older.nonConsumables == nil, "read again before an audience asks")
    }
}
