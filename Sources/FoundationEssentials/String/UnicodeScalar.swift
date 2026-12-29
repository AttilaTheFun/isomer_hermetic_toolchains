//===----------------------------------------------------------------------===//
//
// This source file is part of the Swift.org open source project
//
// Copyright (c) 2022 Apple Inc. and the Swift project authors
// Licensed under Apache License v2.0 with Runtime Library Exception
//
// See https://swift.org/LICENSE.txt for license information
// See https://swift.org/CONTRIBUTORS.txt for the list of Swift project authors
//
//===----------------------------------------------------------------------===//

// The standard library's own Unicode data, which a package build for Apple's
// platforms cannot see: their SDKs leave this interface out.
#if FOUNDATION_FRAMEWORK || !canImport(Darwin)
@_spi(_Unicode) import Swift
#endif
#if FOUNDATION_FRAMEWORK
internal import CoreFoundation_Private.CFString
#else
/// What each of U+FF5F through U+FFEE is a half or full width form of (its
/// compatibility decomposition in UnicodeData.txt); itself where it is none.
private let _widthForms: [UInt16] = [
    0x2985, 0x2986, 0x3002, 0x300C, 0x300D, 0x3001, 0x30FB, 0x30F2, 0x30A1, 0x30A3,
    0x30A5, 0x30A7, 0x30A9, 0x30E3, 0x30E5, 0x30E7, 0x30C3, 0x30FC, 0x30A2, 0x30A4,
    0x30A6, 0x30A8, 0x30AA, 0x30AB, 0x30AD, 0x30AF, 0x30B1, 0x30B3, 0x30B5, 0x30B7,
    0x30B9, 0x30BB, 0x30BD, 0x30BF, 0x30C1, 0x30C4, 0x30C6, 0x30C8, 0x30CA, 0x30CB,
    0x30CC, 0x30CD, 0x30CE, 0x30CF, 0x30D2, 0x30D5, 0x30D8, 0x30DB, 0x30DE, 0x30DF,
    0x30E0, 0x30E1, 0x30E2, 0x30E4, 0x30E6, 0x30E8, 0x30E9, 0x30EA, 0x30EB, 0x30EC,
    0x30ED, 0x30EF, 0x30F3, 0x3099, 0x309A, 0x3164, 0x3131, 0x3132, 0x3133, 0x3134,
    0x3135, 0x3136, 0x3137, 0x3138, 0x3139, 0x313A, 0x313B, 0x313C, 0x313D, 0x313E,
    0x313F, 0x3140, 0x3141, 0x3142, 0x3143, 0x3144, 0x3145, 0x3146, 0x3147, 0x3148,
    0x3149, 0x314A, 0x314B, 0x314C, 0x314D, 0x314E, 0xFFBF, 0xFFC0, 0xFFC1, 0x314F,
    0x3150, 0x3151, 0x3152, 0x3153, 0x3154, 0xFFC8, 0xFFC9, 0x3155, 0x3156, 0x3157,
    0x3158, 0x3159, 0x315A, 0xFFD0, 0xFFD1, 0x315B, 0x315C, 0x315D, 0x315E, 0x315F,
    0x3160, 0xFFD8, 0xFFD9, 0x3161, 0x3162, 0x3163, 0xFFDD, 0xFFDE, 0xFFDF, 0x00A2,
    0x00A3, 0x00AC, 0x00AF, 0x00A6, 0x00A5, 0x20A9, 0xFFE7, 0x2502, 0x2190, 0x2191,
    0x2192, 0x2193, 0x25A0, 0x25CB
]
#endif // FOUNDATION_FRAMEWORK

extension UnicodeScalar {
    func _toHalfWidth() -> Self {
#if FOUNDATION_FRAMEWORK // TODO: Implement `CFUniCharCompatibilityDecompose` in Swift
        if value >= 0xFF00 && value < 0xFFEF {
            var halfWidth = value
            CFUniCharCompatibilityDecompose(&halfWidth, 1, 1)
            return UnicodeScalar(halfWidth)!
        } else {
            return self
        }
#else
        switch value {
        case 0xFF01...0xFF5E: return UnicodeScalar(value - 0xFEE0)!
        case 0xFF5F...0xFFEE: return UnicodeScalar(_widthForms[Int(value - 0xFF5F)])!
        default: return self
        }
#endif
    }

    var _isGraphemeExtend: Bool {
        return BuiltInUnicodeScalarSet.graphemeExtends.contains(self)
    }

    var _isCanonicalDecomposable: Bool {
        return BuiltInUnicodeScalarSet.canonicalDecomposables.contains(self)
    }

    func _stripDiacritics() -> Self {
        guard _isCanonicalDecomposable else {
            return self
        }

#if FOUNDATION_FRAMEWORK // TODO: Implement `CFUniCharDecomposeCharacter` in Swift
        var stripped: UInt32? = nil
        withUnsafeTemporaryAllocation(of: UTF32Char.self, capacity: 64) { ptr in
            guard let base = ptr.baseAddress else {
                return
            }
            let len = CFUniCharDecomposeCharacter(value, base, ptr.count)
            if len > 0 {
                if ptr[0] < 0x0510 {
                    stripped = ptr[0]
                }
            }
        }

        return stripped != nil ? UnicodeScalar(stripped!)! : self
#elseif canImport(Darwin)
        fatalError("_stripDiacritics is not implemented yet")
#else
        // As CFString does: the first scalar of the decomposition, where it
        // is Latin, Greek or Cyrillic.
        var decomposed = String(self)._nfd.makeIterator()
        guard let first = decomposed.next(), first.value < 0x0510 else {
            return self
        }
        return first
#endif // FOUNDATION_FRAMEWORK
    }

    var _caseFoldMapping : String {
#if FOUNDATION_FRAMEWORK || !canImport(Darwin) // TODO: Expose Case Mapping Data without @_spi(_Unicode)
        return self.properties._caseFolded
#else
        fatalError("_caseFoldMapping is not implemented yet")
#endif
    }
}
