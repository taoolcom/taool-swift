// Copyright (c) 2026 Primetic
// SPDX-License-Identifier: MIT
// TaoolKit: https://taool.com/docs

/// A name the app gives taool in code: an experiment's key, a goal's, a milestone's, a rating moment's. Letters, digits, ".", "_" and "-",
/// up to 64, as taool's server checks them.
package enum CodeName {
    package static func isValid(_ name: String) -> Bool {
        (1...64).contains(name.count) && name.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || "._-".contains($0)) }
    }
}
