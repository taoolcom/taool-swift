// Copyright (c) 2026 Primetic
// SPDX-License-Identifier: MIT
// TaoolKit: https://taool.com/docs

import CryptoKit
import Foundation
@testable import TaoolAnalytics
import TaoolCore
import Testing
@testable import TaoolPurchases

private typealias Entitlement = TaoolPurchases.Entitlement

private func subscription(_ original: UInt64, product: String = "pro.yearly", ends: Date?, grace: Bool = false,
                          group: String = "21000001") -> Entitlement {
    .init(productID: product, purchaseDate: nil, originalPurchaseDate: nil, expirationDate: ends, offer: nil,
          subscriptionGroupID: ends == nil ? nil : group, originalTransactionID: original, willAutoRenew: ends != nil,
          state: ends == nil ? nil : grace ? .inGracePeriod : .subscribed)
}

/// Answers requests from a closure. One test at a time uses it (the suite that does is serialized).
final class StubProtocol: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var respond: (URLRequest) -> (Int, Data)? = { _ in nil }
    nonisolated(unsafe) static var requests: [URLRequest] = []

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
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

/// As the taool app's Copy Swift writes them.
extension TaoolAccess {
    /// App Store Connect: "Pro" (21482736), with Pro Lifetime.
    static let pro = TaoolAccess("pro", subscriptionGroups: ["21482736"], products: ["com.example.pro.lifetime"])
    /// App Store Connect: "Premium" (21482799) from level 1.
    static let proPlus = TaoolAccess("pro-plus", products: ["com.example.proplus.monthly", "com.example.proplus.yearly"])
}

/// What taool's signed access statement says, for the tests' key and app: Pro, renamed from "premium", with its group and
/// two lifetime purchases (`forever` added since the build shipped), and Pro+ from level 1 of its group, which also unlocks Pro.
private func accessJSON(key: String = "taool_public_test", bundleID: String = "com.example.app", issuedAt: String = "2026-11-10T18:00:00Z",
                        forever: Bool = true) -> String {
    #"{"key":"\#(key)","bundleId":"\#(bundleID)","issuedAt":"\#(issuedAt)","groups":[{"key":"pro","pastKeys":["premium"],"subscriptionGroups":["21482736"],"products":["com.example.pro.monthly","com.example.pro.lifetime",\#(forever ? #""com.example.pro.forever","# : "")"com.example.proplus.monthly","com.example.proplus.yearly"]},{"key":"pro-plus","products":["com.example.proplus.monthly","com.example.proplus.yearly"]}]}"#
}

/// A signing key for tests, never one of taool's: statements written as taool signs them (`KitSignature`).
private struct TestSigner {
    private let key = P256.Signing.PrivateKey()
    let keyID = "test"

    /// The public keys a TaoolPurchases under test trusts.
    var keys: [String: String] { [keyID: key.publicKey.derRepresentation.base64EncodedString()] }

    func sign(_ payload: String, type: String, algorithm: String = "ES256") throws -> String {
        let header = KitSignature.encode(Data(#"{"alg":"\#(algorithm)","kid":"\#(keyID)","typ":"\#(type)"}"#.utf8))
        let body = KitSignature.encode(Data(payload.utf8))
        let signature = try key.signature(for: Data("\(header).\(body)".utf8))
        return "\(header).\(body).\(KitSignature.encode(signature.rawRepresentation))"
    }

    /// A grants statement, by default the tests' Apple Account's Pro Lifetime, answering the check-in that sent "nonce-1".
    func grants(_ products: [String] = ["com.example.pro.lifetime"], key: String = "taool_public_test", bundleID: String = "com.example.app",
                account: String = "7001", nonce: String = "nonce-1", issuedAt: Date = .now, validFor: TimeInterval = 30 * 86_400) throws -> String {
        let list = products.map { #"{"productId":"\#($0)"}"# }.joined(separator: ",")
        return try sign(#"{"key":"\#(key)","bundleId":"\#(bundleID)","appTransactionId":"\#(account)","nonce":"\#(nonce)","grants":[\#(list)],"issuedAt":"\#(issuedAt.formatted(.iso8601))","validUntil":"\#(issuedAt.addingTimeInterval(validFor).formatted(.iso8601))"}"#,
                        type: GrantsStatement.type)
    }

    /// taool's answer for the app's access groups, signed.
    func accessAnswer(_ payload: String = accessJSON()) throws -> Data {
        Data(#"{"groups":[],"signed":"\#(try sign(payload, type: AccessFile.type))"}"#.utf8)
    }
}

@Suite struct AskingTests {
    @Test @MainActor func byProductAndForDetails() throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "taoolkit-\(UUID())/purchases.json")
        var state = PurchasesState()
        // A city guide bought for good, and a subscription.
        state.cachedEntitlements = [subscription(1, product: "guide.paris", ends: nil),
                                    subscription(2, product: "pro.yearly", ends: Date.now.addingTimeInterval(86_400))]
        StateFile<PurchasesState>(url: url).write(state)
        let purchases = TaoolPurchases(file: StateFile(url: url), checkIns: CheckIns(file: StateFile(url: url.deletingLastPathComponent().appending(path: "check-in.json"))))
        #expect(purchases.has("guide.paris") && !purchases.has("guide.rome"))
        #expect(purchases.has("pro.monthly", "pro.yearly"), "any of several")
        #expect(purchases.currentEntitlement(for: "pro.monthly", "pro.yearly")?.willAutoRenew == true)
        #expect(purchases.currentEntitlement(for: "guide.paris")?.expirationDate == nil && purchases.currentEntitlement(for: "guide.rome") == nil)
        try FileManager.default.removeItem(at: url.deletingLastPathComponent())
    }
}

@Suite struct AccessTests {
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    var later: Date { now.addingTimeInterval(86_400) }

    private func file() throws -> AccessFile {
        try Kit.decoder.decode(AccessFile.self, from: Data(accessJSON().utf8))
    }

    private func lifetime(_ product: String, _ original: UInt64 = 9) -> Entitlement {
        subscription(original, product: product, ends: nil)
    }

    @Test func decodesTaoolsFile() throws {
        let file = try file()
        #expect(file.groups?.map(\.key) == ["pro", "pro-plus"])
        #expect(file.groups?.first?.pastKeys == ["premium"] && file.groups?.last?.subscriptionGroups == nil, "lists left out when empty")
        let none = #"{"key":"taool_public_test","bundleId":"com.example.app","issuedAt":"2026-11-10T18:00:00Z""#
        #expect(try Kit.decoder.decode(AccessFile.self, from: Data((none + #","groups":[]}"#).utf8)).byKey.isEmpty, "before any is made")
        #expect(try Kit.decoder.decode(AccessFile.self, from: Data((none + "}").utf8)).byKey.isEmpty)
        #expect((try? Kit.decoder.decode(AccessFile.self, from: Data(#"{"groups":[]}"#.utf8))) == nil, "never one that doesn't say whose it is")
    }

    @Test func aWholeSubscriptionGroupByItsID_productsItDoesntList() throws {
        let group = try file().byKey["pro"]
        let priceTest = subscription(1, product: "com.example.pro.yearly.b", ends: later, group: "21482736")
        #expect(TaoolAccess.pro.isUnlocked(by: priceTest, group: group), "a price test's product, in no list")
        #expect(TaoolAccess.pro.isUnlocked(by: priceTest, group: nil), "the constant's group too, before taool is heard")
        let otherGroup = subscription(2, product: "com.example.pro.yearly.b", ends: later, group: "21000001")
        #expect(!TaoolAccess.pro.isUnlocked(by: otherGroup, group: group), "another subscription group's")
    }

    @Test func fromALevelUp_byItsProducts() throws {
        let group = try file().byKey["pro-plus"]
        let top = subscription(1, product: "com.example.proplus.yearly", ends: later, group: "21482799")
        let lower = subscription(2, product: "com.example.proplus.lite", ends: later, group: "21482799")
        #expect(TaoolAccess.proPlus.isUnlocked(by: top, group: group) && TaoolAccess.proPlus.isUnlocked(by: top, group: nil))
        #expect(!TaoolAccess.proPlus.isUnlocked(by: lower, group: group), "a level below, in the same Apple group")
        #expect(!TaoolAccess.proPlus.isUnlocked(by: lower, group: nil))
        #expect(TaoolAccess.pro.isUnlocked(by: top, group: try file().byKey["pro"]), "Pro+ also unlocks Pro, as taool worked it in")
    }

    @Test func aPastKeyIsTheGroupItWas_andAKeyBeforeAnotherGroupsPastKey() throws {
        let premium = TaoolAccess("premium", products: ["com.example.premium.old"])
        let group = try #require(try file().byKey["premium"])
        #expect(group.key == "pro", "a build out before the rename checks the same group")
        #expect(premium.isUnlocked(by: lifetime("com.example.pro.forever"), group: group))
        #expect(!premium.isUnlocked(by: lifetime("com.example.premium.old"), group: group), "taool's group wins over the constant's")
        let renamedBack = AccessFile(key: "taool_public_test", bundleId: "com.example.app", issuedAt: now,
                                     groups: [.init(key: "gold", pastKeys: ["pro"], products: ["a"]), .init(key: "pro", products: ["b"])])
        #expect(renamedBack.byKey["pro"]?.products == ["b"] && renamedBack.byKey["gold"]?.products == ["a"])
    }

    @Test func aKeyTheFileLacksIsItsOwnFallback() throws {
        let file = try file()
        let gold = TaoolAccess("gold", subscriptionGroups: ["21000009"], products: ["com.example.gold.lifetime"])
        #expect(file.byKey["gold"] == nil)
        #expect(gold.isUnlocked(by: lifetime("com.example.gold.lifetime"), group: file.byKey["gold"]))
        #expect(gold.isUnlocked(by: subscription(1, product: "com.example.gold.monthly", ends: later, group: "21000009"), group: nil))
        #expect(!gold.isUnlocked(by: lifetime("com.example.pro.lifetime"), group: nil))
    }

    @Test func grantsByTheirProduct() throws {
        let file = try file()
        let grants = [Grant(productId: "com.example.pro.monthly", expirationDate: later)]
        let merged = Entitlements.merge(storeKit: [], otherUser: [], grants: grants, signedIn: false, now: now)
        let grant = try #require(merged.first)
        #expect(grant.isGrant && grant.subscriptionGroupID == nil)
        #expect(TaoolAccess.pro.isUnlocked(by: grant, group: file.byKey["pro"]), "a whole group's subscriptions are in taool's products")
        #expect(!TaoolAccess.pro.isUnlocked(by: grant, group: nil), "the constant lists only its lifetime purchase")
        let lifetimeGrant = Entitlements.merge(storeKit: [], otherUser: [], grants: [Grant(productId: "com.example.pro.lifetime", expirationDate: nil)],
                                               signedIn: false, now: now)
        #expect(lifetimeGrant.count == 1 && TaoolAccess.pro.isUnlocked(by: lifetimeGrant[0], group: nil))
    }

    @Test @MainActor func hasAndCurrentEntitlementByGroup() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "taoolkit-\(UUID())")
        var state = PurchasesState()
        state.cachedEntitlements = [subscription(1, product: "com.example.pro.yearly.b", ends: .now.addingTimeInterval(86_400), group: "21482736"),
                                    lifetime("com.example.sticker.pack")]
        let file = StateFile<PurchasesState>(url: folder.appending(path: "purchases.json"))
        file.write(state)
        let purchases = TaoolPurchases(file: file, checkIns: CheckIns(file: StateFile(url: folder.appending(path: "check-in.json"))))
        #expect(purchases.has(.pro), "by its subscription group, before taool is heard")
        #expect(!purchases.has(.proPlus) && purchases.has(.proPlus, .pro), "any of several")
        #expect(purchases.currentEntitlement(for: .pro)?.productID == "com.example.pro.yearly.b" && purchases.currentEntitlement(for: .proPlus) == nil)
        #expect(purchases.has("com.example.sticker.pack"), "a product ID still works")
        try FileManager.default.removeItem(at: folder)
    }
}

/// TaoolPurchases against a stubbed taool, one test at a time.
@Suite(.serialized) struct AccessFileTests {
    init() {
        StubProtocol.requests = []
        StubProtocol.respond = { _ in nil }
    }

    /// A launch's TaoolPurchases trusting `signer`'s key, with what's kept in `folder`, and a check-in of its own.
    @MainActor private func launch(in folder: URL, _ signer: TestSigner) -> TaoolPurchases {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [StubProtocol.self]
        let checkIns = CheckIns(file: StateFile(url: folder.appending(path: "check-in.json")))
        checkIns.start(.purchases, key: "taool_public_test", level: .automatic, bundleID: "com.example.app")
        return TaoolPurchases(file: StateFile(url: folder.appending(path: "purchases.json")), session: URLSession(configuration: config),
                              baseURL: URL(string: "https://api.test")!, checkIns: checkIns, keys: signer.keys)
    }

    /// What's kept before taool is heard: a lifetime purchase added on the Access page after the build shipped, which the
    /// constant doesn't list.
    private func keepForever(in folder: URL) {
        var state = PurchasesState()
        state.cachedEntitlements = [subscription(9, product: "com.example.pro.forever", ends: nil)]
        StateFile<PurchasesState>(url: folder.appending(path: "purchases.json")).write(state)
    }

    @Test @MainActor func readFromTaool_keptAcrossLaunches_lastOnesStayingOffline_forgottenForAnUnknownApp() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "taoolkit-\(UUID())")
        let signer = TestSigner()
        keepForever(in: folder)
        let purchases = launch(in: folder, signer)
        #expect(!purchases.has(.pro))

        let now = Date.now
        let answer = try signer.accessAnswer()
        StubProtocol.respond = { _ in (200, answer) }
        await purchases.fetchAccessIfDue(now: now)
        #expect(StubProtocol.requests.first?.url?.absoluteString == "https://api.test/v1/access/com.example.app?key=taool_public_test")
        #expect(purchases.has(.pro), "the file wins once heard")
        await purchases.fetchAccessIfDue(now: now.addingTimeInterval(60))
        #expect(StubProtocol.requests.count == 1, "once a launch, then at most hourly")
        #expect(launch(in: folder, signer).has(.pro), "kept: the next launch has it before taool answers")
        #expect(!launch(in: folder, TestSigner()).has(.pro), "kept as taool signed it: nothing a launch can't check counts")

        StubProtocol.respond = { _ in nil }
        await purchases.fetchAccessIfDue(now: now.addingTimeInterval(2 * 3_600))
        #expect(StubProtocol.requests.count == 2 && purchases.has(.pro), "offline, the last ones stay")

        StubProtocol.respond = { _ in (404, Data()) }
        await purchases.fetchAccessIfDue(now: now.addingTimeInterval(4 * 3_600))
        #expect(!purchases.has(.pro), "an app taool doesn't know: the constant's own again")
        try FileManager.default.removeItem(at: folder)
    }

    @Test @MainActor func onlyAsTaoolSignedThem_forThisApp_neverOlderThanTheOnesKept() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "taoolkit-\(UUID())")
        let (signer, forger) = (TestSigner(), TestSigner())
        keepForever(in: folder)
        let purchases = launch(in: folder, signer)
        var now = Date.now
        /// taool's answer as `data`, asked for once it's due again.
        func hear(_ data: Data) async {
            StubProtocol.respond = { _ in (200, data) }
            now += 2 * 3_600
            await purchases.fetchAccessIfDue(now: now)
        }

        // As a taool before signatures sent them, or rewritten on their way so a product already owned unlocks more: nothing.
        await hear(Data(#"{"groups":[{"key":"pro","products":["com.example.pro.forever"]}]}"#.utf8))
        #expect(!purchases.has(.pro), "unsigned")
        await hear(try forger.accessAnswer())
        #expect(!purchases.has(.pro), "signed with a key that isn't taool's")
        await hear(try signer.accessAnswer(accessJSON(bundleID: "com.example.other")))
        #expect(!purchases.has(.pro), "another app's")
        await hear(try signer.accessAnswer(accessJSON(key: "taool_public_other")))
        #expect(!purchases.has(.pro), "another account's")
        await hear(Data(#"{"groups":[],"signed":"\#(try signer.sign(accessJSON(), type: GrantsStatement.type))"}"#.utf8))
        #expect(!purchases.has(.pro), "a statement of another kind")

        await hear(try signer.accessAnswer())
        #expect(purchases.has(.pro), "taool's own, for this key and app")
        // A copy from before the lifetime purchase was added, served again: the newer ones kept stay.
        await hear(try signer.accessAnswer(accessJSON(issuedAt: "2026-11-01T00:00:00Z", forever: false)))
        #expect(purchases.has(.pro), "never back to an older statement")
        await hear(try forger.accessAnswer(accessJSON(forever: false)))
        #expect(purchases.has(.pro), "one that doesn't check out leaves them as they were")
        // Taken out since: a newer statement says so.
        await hear(try signer.accessAnswer(accessJSON(issuedAt: "2026-11-11T00:00:00Z", forever: false)))
        #expect(!purchases.has(.pro), "a newer one wins")
        try FileManager.default.removeItem(at: folder)
    }
}

/// A statement of each kind as taool's server signed it (with its tests' key, never one taool signs with), so both codes
/// agree on what a statement is: its header, its base64url, its signature's bytes and its dates.
@Suite struct TaoolsStatementTests {
    static let keys = ["test-1": "MFkwEwYHKoZIzj0CAQYIKoZIzj0DAQcDQgAEl19L/bJH8YA2br4+7V8oT1g3cCUkEcjlg5Eo7ooFIMoBrTdVSaDa7i/0eeUz6kpL46W4t01Ik5Z7wR8dPGy/pQ=="]
    static let grants = "eyJhbGciOiJFUzI1NiIsImtpZCI6InRlc3QtMSIsInR5cCI6InRhb29sLWdyYW50cyJ9.eyJrZXkiOiJ0YW9vbF9wdWJsaWNfYWJjZGVmZ2hpamtsbW5vcHFyc3R1dnd4IiwiYnVuZGxlSWQiOiJjb20uZXhhbXBsZS5hcHAiLCJhcHBUcmFuc2FjdGlvbklkIjoiNzMwMSIsIm5vbmNlIjoiYm05dVkyVXRabTl5TFhSb2FYTXRZMmhsWTJzdGFXNCIsImdyYW50cyI6W3sicHJvZHVjdElkIjoicHJvLmxpZmV0aW1lIn0seyJwcm9kdWN0SWQiOiJwcm8ueWVhcmx5IiwiZXhwaXJhdGlvbkRhdGUiOiIyMDI2LTExLTE3VDE4OjAwOjAwWiJ9XSwiaXNzdWVkQXQiOiIyMDI2LTExLTEwVDE4OjAwOjAwWiIsInZhbGlkVW50aWwiOiIyMDI2LTEyLTEwVDE4OjAwOjAwWiJ9.UeN62H8pyBZdUoCdRawdpnfCOnSpSTIbkkCuAJzahYDsXql5PFWH8k4YPYPLUz4jayQ-xxsQ2b3FwQ0JFp3__A"
    static let access = "eyJhbGciOiJFUzI1NiIsImtpZCI6InRlc3QtMSIsInR5cCI6InRhb29sLWFjY2VzcyJ9.eyJrZXkiOiJ0YW9vbF9wdWJsaWNfYWJjZGVmZ2hpamtsbW5vcHFyc3R1dnd4IiwiYnVuZGxlSWQiOiJjb20uZXhhbXBsZS5hcHAiLCJpc3N1ZWRBdCI6IjIwMjYtMTEtMTBUMTg6MDA6MDBaIiwiZ3JvdXBzIjpbeyJrZXkiOiJwcm8iLCJwYXN0S2V5cyI6WyJwbHVzIl0sInN1YnNjcmlwdGlvbkdyb3VwcyI6WyIyMTQ4MjczNiJdLCJwcm9kdWN0cyI6WyJwcm8ubGlmZXRpbWUiLCJwcm8ubW9udGhseSJdfSx7ImtleSI6ImV4dHJhcyIsInByb2R1Y3RzIjpbInN0aWNrZXJzIl19XX0.LLRyXyu0V3OMjSAoEJMwhYA7U1C3AjXwa3ESjXg3pSlbU3iASxCQudRi4t39lQnLUVdlqp25e_dsSrXvfSuggA"

    private func date(_ text: String) throws -> Date { try Date(text, strategy: .iso8601) }

    @Test func readsWhatTaoolSigned() throws {
        let statement = try #require(GrantsStatement.verified(Self.grants, keys: Self.keys))
        #expect(statement.key == "taool_public_abcdefghijklmnopqrstuvwx" && statement.bundleId == "com.example.app")
        #expect(statement.appTransactionId == "7301" && statement.nonce == "bm9uY2UtZm9yLXRoaXMtY2hlY2staW4")
        let (issued, weekOn, monthOn) = (try date("2026-11-10T18:00:00Z"), try date("2026-11-17T18:00:00Z"), try date("2026-12-10T18:00:00Z"))
        #expect(statement.grants == [Grant(productId: "pro.lifetime", expirationDate: nil), Grant(productId: "pro.yearly", expirationDate: weekOn)])
        #expect(statement.issuedAt == issued && statement.validUntil == monthOn)

        let file = try #require(AccessFile.verified(Self.access, keys: Self.keys))
        #expect(file.isFor(key: "taool_public_abcdefghijklmnopqrstuvwx", bundleID: "com.example.app"))
        #expect(file.issuedAt == issued && file.groups?.map(\.key) == ["pro", "extras"])
        #expect(file.byKey["plus"]?.subscriptionGroups == ["21482736"] && file.byKey["extras"]?.products == ["stickers"])
    }

    @Test func taoolsOwnKeysAreKeys() throws {
        #expect(KitSignature.keys.count == 2, "two, so taool can move to the other with no app update")
        for (id, key) in KitSignature.keys {
            let der = try #require(Data(base64Encoded: key), "\(id)")
            #expect((try? P256.Signing.PublicKey(derRepresentation: der)) != nil, "\(id)")
        }
    }

    @Test func nothingElseChecksOut() throws {
        #expect(GrantsStatement.verified(Self.grants, keys: [:]) == nil, "a key ID taool's keys don't have")
        #expect(GrantsStatement.verified(Self.grants, keys: ["test-1": TestSigner().keys["test"]!]) == nil, "another key under its ID")
        #expect(GrantsStatement.verified(Self.access, keys: Self.keys) == nil && AccessFile.verified(Self.grants, keys: Self.keys) == nil,
                "a statement of one kind is never the other")
        // What it says changed, under the same signature.
        let parts = Self.grants.split(separator: ".").map(String.init)
        let said = try #require(KitSignature.payload(of: Self.grants, type: GrantsStatement.type, keys: Self.keys))
        let changed = String(decoding: said, as: UTF8.self).replacingOccurrences(of: #""7301""#, with: #""9999""#)
        #expect(GrantsStatement.verified("\(parts[0]).\(KitSignature.encode(Data(changed.utf8))).\(parts[2])", keys: Self.keys) == nil)
        // Its signature cut, or none at all.
        #expect(GrantsStatement.verified("\(parts[0]).\(parts[1]).\(parts[2].dropLast(4))", keys: Self.keys) == nil)
        #expect(GrantsStatement.verified("\(parts[0]).\(parts[1]).", keys: Self.keys) == nil && GrantsStatement.verified("", keys: Self.keys) == nil)
        // Only ES256: a statement naming another algorithm isn't read, whatever follows it.
        let signer = TestSigner()
        #expect(GrantsStatement.verified(try signer.grants(), keys: signer.keys) != nil)
        let unsigned = try signer.sign(String(decoding: said, as: UTF8.self), type: GrantsStatement.type, algorithm: "none")
        #expect(GrantsStatement.verified(unsigned, keys: signer.keys) == nil)
    }

    @Test func aStatementIsItsAppsAndAppleAccounts_untilItsDay() throws {
        let signer = TestSigner()
        let issued = Date(timeIntervalSince1970: 1_800_000_000)
        let statement = try #require(GrantsStatement.verified(try signer.grants(issuedAt: issued), keys: signer.keys))
        #expect(statement.isFor(app: nil, account: nil), "before either is known this launch")
        #expect(statement.isFor(app: (key: "taool_public_test", bundleID: "com.example.app"), account: "7001"))
        #expect(!statement.isFor(app: (key: "taool_public_other", bundleID: "com.example.app"), account: "7001"), "another account's key")
        #expect(!statement.isFor(app: (key: "taool_public_test", bundleID: "com.example.other"), account: nil), "another app")
        #expect(!statement.isFor(app: nil, account: "7002"), "another Apple Account")

        let day: TimeInterval = 86_400
        #expect(statement.running(at: issued.addingTimeInterval(29 * day)).map(\.productId) == ["com.example.pro.lifetime"])
        #expect(statement.running(at: issued.addingTimeInterval(30 * day)).isEmpty, "30 days on, with nothing newer heard")
        #expect(statement.running(at: issued.addingTimeInterval(-400 * day)).count == 1, "a clock set back is taken as when taool signed it")
        let short = try #require(GrantsStatement.verified(try signer.grants(issuedAt: issued, validFor: -day), keys: signer.keys))
        #expect(short.running(at: issued.addingTimeInterval(-400 * day)).isEmpty, "so one past its day stays past it")
    }
}

@Suite struct EntitlementsTests {
    let now = Date(timeIntervalSince1970: 1_800_000_000)

    @Test func storeKitsLessAnotherUsersPlusGrants() {
        let mine = subscription(1, ends: now.addingTimeInterval(86_400))
        let moved = subscription(2, product: "pro.monthly", ends: now.addingTimeInterval(3_600))
        let grants = [Grant(productId: "pro.lifetime", expirationDate: nil), Grant(productId: "pro.old", expirationDate: now.addingTimeInterval(-1)),
                      Grant(productId: "pro.yearly", expirationDate: now.addingTimeInterval(999_999))]
        let merged = Entitlements.merge(storeKit: [moved, mine], otherUser: ["2"], grants: grants, signedIn: true, now: now)
        // Another user's is gone, an ended grant and one for a product StoreKit has add nothing, a grant without an end lasts longest.
        #expect(merged.map(\.productID) == ["pro.lifetime", "pro.yearly"])
        #expect(merged.first?.isGrant == true)
        #expect(Entitlements.isOnAnotherAccount(storeKit: [moved, mine], otherUser: ["2"], signedIn: true))
    }

    @Test func aProductGivenTwiceIsOneGrant_TheLongest() {
        let grants = [Grant(productId: "pro.yearly", expirationDate: now.addingTimeInterval(86_400)),
                      Grant(productId: "pro.yearly", expirationDate: now.addingTimeInterval(999_999))]
        let merged = Entitlements.merge(storeKit: [], otherUser: [], grants: grants, signedIn: false, now: now)
        #expect(merged.map(\.expirationDate) == [now.addingTimeInterval(999_999)])
    }

    @Test func signedOutNothingIsAnotherUsers() {
        let moved = subscription(2, ends: now.addingTimeInterval(3_600))
        #expect(Entitlements.merge(storeKit: [moved], otherUser: ["2"], grants: [], signedIn: false, now: now) == [moved])
        #expect(!Entitlements.isOnAnotherAccount(storeKit: [moved], otherUser: ["2"], signedIn: false))
    }

    @Test func aCachedCopyPastItsEndIsDroppedUnlessInGrace() {
        let ended = subscription(1, ends: now.addingTimeInterval(-60))
        let inGrace = subscription(2, ends: now.addingTimeInterval(-60), grace: true)
        #expect(Entitlements.merge(storeKit: [ended, inGrace], otherUser: [], grants: [], signedIn: false, now: now) == [inGrace])
    }
}

@Suite struct StateTests {
    @Test func queuesOnceAndRemembersWhatWasSent() {
        var state = PurchasesState()
        let item = PurchasesState.Pending(key: "t1.100", jws: "a.b.c")
        let first = state.queue(item, reason: .launch)
        let twice = state.queue(item, reason: .launch)
        #expect(first && !twice, "queued once")
        state.markSent(["t1.100"])
        #expect(state.pending.isEmpty && state.pendingReason == nil)
        let afterSent = state.queue(item, reason: .launch)
        #expect(!afterSent, "taool has it")
        let restored = state.queue(item, reason: .restore, again: true)
        #expect(restored && state.pendingReason == .restore, "a restore sends it again")
        let weaker = state.queue(.init(key: "t2.1", jws: "x"), reason: .update)
        #expect(weaker && state.pendingReason == .restore, "the strongest reason stays")
    }

    @Test func aPurchaseOrRestoreMarksWhatMoves_EvenOnceQueued() {
        var state = PurchasesState()
        state.queue(.init(key: "t1.1", jws: "a"), reason: .user)
        state.queue(.init(key: "t2.1", jws: "b"), reason: .update)
        // A purchase of what's queued already: it moves now, and the check-in's reason is the purchase's.
        let again = state.queue(.init(key: "t2.1", jws: "b"), reason: .purchase, again: true)
        #expect(!again && state.pendingReason == .purchase)
        #expect(state.pending.map(\.moves) == [nil, true], "the other user's subscription queued with it doesn't move")
        #expect(state.pending.map(\.transactionID) == ["1", "2"])
    }

    @Test func queuesAndRemembersAreBounded() {
        var state = PurchasesState()
        for index in 0..<(PurchasesState.maxPending + 10) { state.queue(.init(key: "t\(index)", jws: "x"), reason: .launch) }
        #expect(state.pending.count == PurchasesState.maxPending)
        #expect(state.pending.first?.key == "t10", "the oldest go first")
        for index in 0..<(PurchasesState.maxSent + 5) { state.markSent(["s\(index)"]) }
        #expect(state.sent.count == PurchasesState.maxSent)
        #expect(!state.sent.contains("s0") && state.sent.contains("s\(PurchasesState.maxSent + 4)"))
    }

    @Test func keyedByWhatTheyStayNotWhenAppleSignedThem() throws {
        func renewal(_ payload: [String: Any]) throws -> PurchasesState.Pending {
            TaoolPurchases.pending("r", 7, payload: try JSONSerialization.data(withJSONObject: payload), jws: "h.p.s")
        }
        let first = try renewal(["originalTransactionId": "7", "autoRenewStatus": 1, "signedDate": 1, "deviceVerificationNonce": "a"])
        let resigned = try renewal(["originalTransactionId": "7", "autoRenewStatus": 1, "signedDate": 2, "deviceVerificationNonce": "b",
                                    "deviceVerification": "c"])
        let turnedOff = try renewal(["originalTransactionId": "7", "autoRenewStatus": 0, "signedDate": 3])
        #expect(first.key == resigned.key, "signed again, nothing new")
        #expect(first.key != turnedOff.key && first.isRenewal)
    }

    @Test func keptInAFileAcrossLaunches() throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "taoolkit-\(UUID())/purchases.json")
        let file = StateFile<PurchasesState>(url: url)
        #expect(file.read() == nil)
        var state = PurchasesState()
        state.queue(.init(key: "t1.1", jws: "a.b.c"), reason: .purchase)
        (state.signedGrants, state.signedAccess) = ("grants.as.signed", "access.as.signed")
        state.cachedEntitlements = [subscription(7, ends: Date(timeIntervalSince1970: 1_800_000_000))]
        file.write(state)
        #expect(StateFile(url: url).read() == state)
        try FileManager.default.removeItem(at: url.deletingLastPathComponent())
    }
}

@Suite struct CheckInPartTests {
    /// A TaoolPurchases with `state` kept already, and a check-in of its own, in a folder of their own.
    @MainActor private func purchases(_ state: PurchasesState = PurchasesState()) -> (TaoolPurchases, URL) {
        let folder = FileManager.default.temporaryDirectory.appending(path: "taoolkit-\(UUID())")
        let file = StateFile<PurchasesState>(url: folder.appending(path: "purchases.json"))
        file.write(state)
        return (TaoolPurchases(file: file, checkIns: CheckIns(file: StateFile(url: folder.appending(path: "check-in.json")))), folder)
    }

    @Test @MainActor func itsPartCarriesTheUserAndWhatsQueued() throws {
        let (empty, emptyFolder) = purchases()
        // Nothing queued: the part still goes, with who's signed in.
        let nothing = empty.nextPart()
        #expect(nothing.part == .init(transactions: nil, renewals: nil) && nothing.sent.isEmpty)

        var state = PurchasesState()
        state.queue(.init(key: "t1.1", jws: "t.jws.sig"), reason: .purchase)
        state.queue(.init(key: "r1.1", jws: "r.jws.sig"), reason: .update)
        let (queued, queuedFolder) = purchases(state)
        let next = queued.nextPart()
        #expect(next.part == .init(transactions: ["t.jws.sig"], renewals: ["r.jws.sig"], moving: ["1"]))
        #expect(next.sent == ["t1.1", "r1.1"] && queued.pendingReason == .purchase)
        try FileManager.default.removeItem(at: emptyFolder)
        try FileManager.default.removeItem(at: queuedFolder)
    }

    @Test @MainActor func whatWentIsNotSentAgain() throws {
        var state = PurchasesState()
        state.queue(.init(key: "t1.1", jws: "t.jws.sig"), reason: .purchase)
        let (purchases, folder) = purchases(state)
        let next = purchases.nextPart()
        // As for an app not connected to Subscriptions yet: no lists, and what went counts as handled.
        purchases.checkedIn(.answered(otherUser: nil, grants: nil), sent: next.sent)
        #expect(purchases.pendingReason == nil, "not sent again and again")
        #expect(purchases.nextPart().sent.isEmpty)
        try FileManager.default.removeItem(at: folder)
    }

    @Test @MainActor func whatsAnotherUsersIsForTheUserItWasAnsweredFor() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "taoolkit-\(UUID())")
        var signedIn = CheckInState()
        signedIn.userID = "player-a"
        StateFile<CheckInState>(url: folder.appending(path: "check-in.json")).write(signedIn)
        var state = PurchasesState()
        state.cachedEntitlements = [subscription(2, ends: Date.now.addingTimeInterval(86_400))]
        (state.otherUser, state.otherUserOf) = (["2"], "player-a")
        let file = StateFile<PurchasesState>(url: folder.appending(path: "purchases.json"))
        file.write(state)
        let checkIns = CheckIns(file: StateFile(url: folder.appending(path: "check-in.json")))
        let purchases = TaoolPurchases(file: file, checkIns: checkIns)
        #expect(purchases.currentEntitlements.isEmpty && purchases.isOnAnotherAccount, "player B's, restored on another device")
        // Player B signs in here: StoreKit's answer stands until taool answers for them.
        checkIns.start(.purchases, key: "taool_key", level: .automatic, userID: "player-b", bundleID: nil)
        await Task.yield()
        #expect(!purchases.currentEntitlements.isEmpty && !purchases.isOnAnotherAccount)
        // A again, with taool out of reach: what it said about A holds.
        checkIns.start(.purchases, key: "taool_key", level: .automatic, userID: "player-a", bundleID: nil)
        await Task.yield()
        #expect(purchases.currentEntitlements.isEmpty)
        try FileManager.default.removeItem(at: folder)
    }

    @Test @MainActor func aUUIDInAnyFormIsTheAppAccountToken() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "taoolkit-\(UUID())")
        let checkIns = CheckIns(file: StateFile(url: folder.appending(path: "check-in.json")))
        let purchases = TaoolPurchases(file: StateFile(url: folder.appending(path: "purchases.json")), checkIns: checkIns)
        let token = try #require(UUID(uuidString: "E621E1F8-C36C-495A-93FC-0C247A3E6E5F"))
        for form in ["E621E1F8-C36C-495A-93FC-0C247A3E6E5F", "e621e1f8c36c495a93fc0c247a3e6e5f"] {
            checkIns.start(.purchases, key: "taool_key", level: .automatic, userID: form, bundleID: nil)
            #expect(purchases.purchaseOptions == [.appAccountToken(token)], "\(form)")
        }
        checkIns.start(.purchases, key: "taool_key", level: .automatic, userID: "player-a", bundleID: nil)
        #expect(purchases.purchaseOptions.isEmpty, "not a UUID")
    }

    /// A launch's TaoolPurchases for the tests' key and app, trusting `signer`'s key, on Apple Account `account`.
    @MainActor private func launch(in folder: URL, _ signer: TestSigner, account: String = "7001") -> TaoolPurchases {
        let checkIns = CheckIns(file: StateFile(url: folder.appending(path: "check-in.json")))
        checkIns.start(.purchases, key: "taool_public_test", level: .automatic, bundleID: "com.example.app")
        return TaoolPurchases(file: StateFile(url: folder.appending(path: "purchases.json")), checkIns: checkIns, keys: signer.keys,
                              appTransaction: { AppTransactionFacts(signed: "app.jws.sig", id: account, environment: .production, downloadedAt: nil) })
    }

    /// taool's answer with `statement` as its signed grants, to the check-in that sent "nonce-1" from Apple Account 7001.
    private func answered(_ statement: String) -> CheckInOutcome {
        .answered(otherUser: nil, grants: nil, signed: SignedGrants(statement: statement, nonce: "nonce-1", account: "7001"))
    }

    @Test @MainActor func aGrantGivesAccessOnlyAsTaoolSignedIt_andAnAnswerKeepsWhatItLeavesOut() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "taoolkit-\(UUID())")
        let (signer, forger) = (TestSigner(), TestSigner())
        let purchases = launch(in: folder, signer)

        // A plain list, as a taool before signatures answered, or as anyone can add on its way: nothing.
        purchases.checkedIn(.answered(otherUser: nil, grants: [Grant(productId: "com.example.pro.lifetime", expirationDate: nil)]), sent: [])
        #expect(!purchases.has(.pro), "unsigned")
        for (statement, why) in [(try forger.grants(), "signed with a key that isn't taool's"),
                                 (try signer.grants(nonce: "nonce-0"), "an answer to an earlier check-in"),
                                 (try signer.grants(account: "7002"), "another Apple Account's"),
                                 (try signer.grants(bundleID: "com.example.other"), "another app's"),
                                 (try signer.grants(key: "taool_public_other"), "another account's")] {
            purchases.checkedIn(answered(statement), sent: [])
            #expect(!purchases.has(.pro), "\(why)")
        }

        purchases.checkedIn(answered(try signer.grants()), sent: [])
        #expect(purchases.has(.pro) && purchases.currentEntitlement(for: .pro)?.isGrant == true, "taool's own, for this check-in")
        purchases.checkedIn(.answered(otherUser: nil, grants: nil), sent: [])
        #expect(purchases.has(.pro), "a list left out stays as it was")
        purchases.checkedIn(answered(try forger.grants(["com.example.other"])), sent: [])
        #expect(purchases.has(.pro), "one that doesn't check out leaves it as it was")
        #expect(launch(in: folder, signer).has(.pro), "kept as taool signed it: the next launch has it at once")
        #expect(!launch(in: folder, forger).has(.pro), "and only so: nothing a launch can't check counts")

        // None now, said plainly, since it only takes access away.
        purchases.checkedIn(.answered(otherUser: nil, grants: []), sent: [])
        #expect(!purchases.has(.pro) && !launch(in: folder, signer).has(.pro))
        try FileManager.default.removeItem(at: folder)
    }

    @Test @MainActor func whatsKeptCountsOnlyForItsAppleAccount_untilItsDay_andNeverAsAPlainList() async throws {
        let signer = TestSigner()
        /// A launch on Apple Account `account` with `kept` as its grants.
        func launch(keeping kept: String?, account: String = "7001") -> (TaoolPurchases, URL) {
            let folder = FileManager.default.temporaryDirectory.appending(path: "taoolkit-\(UUID())")
            var state = PurchasesState()
            state.signedGrants = kept
            StateFile<PurchasesState>(url: folder.appending(path: "purchases.json")).write(state)
            return (self.launch(in: folder, signer, account: account), folder)
        }

        // Kept from when this device was on Apple Account 7001.
        let (same, sameFolder) = launch(keeping: try signer.grants())
        await same.readAccount()
        #expect(same.has(.pro))
        let (other, otherFolder) = launch(keeping: try signer.grants(), account: "7002")
        #expect(other.has(.pro), "for the moment StoreKit takes to say whose device this is")
        await other.readAccount()
        #expect(!other.has(.pro), "another Apple Account's grants give nothing here")

        let (lapsed, lapsedFolder) = launch(keeping: try signer.grants(issuedAt: .now.addingTimeInterval(-31 * 86_400)))
        #expect(!lapsed.has(.pro), "31 days with nothing newer from taool")
        let (edited, editedFolder) = launch(keeping: "not.a.statement")
        #expect(!edited.has(.pro))

        // A file from a TaoolKit before signatures: its plain grants and access groups are left behind, the rest read.
        let folder = FileManager.default.temporaryDirectory.appending(path: "taoolkit-\(UUID())")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var before = try #require(try JSONSerialization.jsonObject(with: Kit.encoder.encode(PurchasesState())) as? [String: Any])
        before["grants"] = [["productId": "com.example.pro.lifetime"]]
        before["access"] = ["groups": [["key": "pro", "products": ["com.example.sticker.pack"]]]]
        before["otherUser"] = ["2"]
        try JSONSerialization.data(withJSONObject: before).write(to: folder.appending(path: "purchases.json"))
        let kept = try #require(StateFile<PurchasesState>(url: folder.appending(path: "purchases.json")).read())
        #expect(kept.otherUser == ["2"] && kept.signedGrants == nil && kept.signedAccess == nil)
        #expect(!self.launch(in: folder, signer).has(.pro))
        for folder in [sameFolder, otherFolder, lapsedFolder, editedFolder, folder] { try FileManager.default.removeItem(at: folder) }
    }
}
