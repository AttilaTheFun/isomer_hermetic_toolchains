//===----------------------------------------------------------------------===//
//
// This source file is part of the Swift.org open source project
//
// Copyright (c) 2026 Apple Inc. and the Swift project authors
// Licensed under Apache License v2.0 with Runtime Library Exception
//
// See https://swift.org/LICENSE.txt for license information
// See https://swift.org/CONTRIBUTORS.txt for the list of Swift project authors
//
//===----------------------------------------------------------------------===//

import Testing

#if canImport(FoundationEssentials) && !FOUNDATION_FRAMEWORK
@testable import FoundationEssentials

// Off Apple's platforms the current locale comes from the POSIX environment
// (LC_ALL, else LANG; languages from LANGUAGE): how a POSIX locale name
// reads as a locale identifier.
@Suite("Locale from the environment")
private struct LocaleEnvironmentTests {
    @Test func posixNamesAreIdentifiers() {
        #expect(LocaleCache.State.localeIdentifier(posix: "en_US.UTF-8") == "en_US")
        #expect(LocaleCache.State.localeIdentifier(posix: "en_US") == "en_US")
        #expect(LocaleCache.State.localeIdentifier(posix: "sr_RS@latin") == "sr_RS")
        #expect(LocaleCache.State.localeIdentifier(posix: "de_DE.ISO-8859-1@euro") == "de_DE")
        #expect(LocaleCache.State.localeIdentifier(posix: "zh-Hans-CN") == "zh_Hans_CN")
        #expect(LocaleCache.State.localeIdentifier(posix: "fr") == "fr")
    }

    @Test func cAndPOSIXNameNoLocale() {
        #expect(LocaleCache.State.localeIdentifier(posix: "C") == nil)
        #expect(LocaleCache.State.localeIdentifier(posix: "C.UTF-8") == nil)
        #expect(LocaleCache.State.localeIdentifier(posix: "POSIX") == nil)
        #expect(LocaleCache.State.localeIdentifier(posix: "") == nil)
    }
}
#endif
