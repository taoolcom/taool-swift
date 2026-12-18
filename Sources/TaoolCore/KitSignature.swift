// Copyright (c) 2026 Primetic
// SPDX-License-Identifier: MIT
// TaoolKit: https://taool.com/docs

import CryptoKit
import Foundation

/// taool's signature on what adds access in an app: the grants taool answers for an Apple Account, and the app's access
/// groups. Each comes as a compact JWS (header.payload.signature, ES256), checked here against taool's public keys, which
/// are compiled in, so nothing added to an answer on its way, or to what the device keeps, gives access. What a purchase
/// gives needs none of this: Apple signs it, and StoreKit checks that.
package enum KitSignature {
    /// taool's public keys by their ID (a statement's `kid`), each a P-256 key's DER in base64. More than one, so taool can
    /// move to another with no app update.
    package static let keys: [String: String] = [
        "k1": "MFkwEwYHKoZIzj0CAQYIKoZIzj0DAQcDQgAEsGmd+quTzBVsVRe3mCUhwbrXhZbRIRHA+YgzQHf2RHtWaMZwjekIgmVYC0Oaig+iiyZv3owYomawh1retDIKOg==",
        "k2": "MFkwEwYHKoZIzj0CAQYIKoZIzj0DAQcDQgAEO746Fareiu8AT5rGheYKmXMW5sIT71M8PpEDOrrthBxbI6yHdKI/qA8KTX7sIR49lJ+sYrUXb5XtqrJEUWttpA==",
    ]

    /// What `statement` says, when it's of `type` and one of `keys` signed it; nil for anything else, a statement signed
    /// with another algorithm included.
    package static func payload(of statement: String, type: String, keys: [String: String] = keys) -> Data? {
        let parts = statement.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 3,
              let header = decode(parts[0]).flatMap({ try? JSONDecoder().decode(Header.self, from: $0) }),
              header.alg == "ES256", header.typ == type,
              let key = keys[header.kid].flatMap({ Data(base64Encoded: $0) }).flatMap({ try? P256.Signing.PublicKey(derRepresentation: $0) }),
              let payload = decode(parts[1]),
              let signature = decode(parts[2]).flatMap({ try? P256.Signing.ECDSASignature(rawRepresentation: $0) }),
              key.isValidSignature(signature, for: Data("\(parts[0]).\(parts[1])".utf8))
        else { return nil }
        return payload
    }

    /// A random value sent with a request, which a signed answer carries back: an answer kept from an earlier request is
    /// never taken for this one's.
    package static func nonce() -> String {
        encode(Data((0..<16).map { _ in UInt8.random(in: .min ... .max) }))
    }

    private struct Header: Decodable {
        let alg: String
        let kid: String
        let typ: String
    }

    /// Base64url, as a JWS writes its parts: "-" and "_" for "+" and "/", and no padding.
    package static func encode(_ data: Data) -> String {
        data.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    private static func decode(_ part: Substring) -> Data? {
        var base64 = part.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        base64 += String(repeating: "=", count: (4 - base64.count % 4) % 4)
        return Data(base64Encoded: base64)
    }
}
