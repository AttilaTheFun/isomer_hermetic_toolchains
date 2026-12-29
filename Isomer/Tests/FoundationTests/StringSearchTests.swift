// Searching and comparing strings that hold more than ASCII, in every SDK.

import Foundation
import Testing

@Suite struct StringSearchTests {
    @Test func caseInsensitiveSearch() {
        let names = ["Counter", "Living Typography", "Pok\u{E9}dex", "Date Planner"]
        #expect(names.filter { $0.localizedCaseInsensitiveContains("Pl") } == ["Date Planner"])
        #expect(names.filter { $0.localizedCaseInsensitiveContains("POK\u{C9}") } == ["Pok\u{E9}dex"])
        #expect(names.filter { $0.localizedCaseInsensitiveContains("poke") }.isEmpty)
        #expect("Stra\u{DF}e".replacingOccurrences(of: "\u{C9}", with: "", options: .caseInsensitive) == "Stra\u{DF}e")
    }

    @Test func standardSearch() {
        #expect("Pok\u{E9}dex".localizedStandardContains("poke"))
        #expect("Poke\u{301}dex".localizedStandardContains("POKE"))
        #expect("\u{419}\u{43E}\u{433}\u{430}".localizedStandardContains("\u{438}\u{43E}\u{433}"))
        #expect(!"Pok\u{E9}dex".localizedStandardContains("pl"))
    }

    @Test func widthInsensitiveSearch() {
        #expect("\u{FF33}\u{FF57}\u{FF49}\u{FF46}\u{FF54}".range(of: "Swift", options: .widthInsensitive) != nil)
        #expect("\u{FF76}\u{FF85}".range(of: "\u{30AB}\u{30CA}", options: .widthInsensitive) != nil)
    }

    @Test func comparison() {
        #expect("\u{C9}CLAIR".caseInsensitiveCompare("\u{E9}clair") == .orderedSame)
        #expect("\u{C9}t\u{E9} 2".localizedStandardCompare("\u{E9}t\u{E9} 10") == .orderedAscending)
        #expect(["\u{E9}clair", "Date", "apple"].sorted {
            $0.localizedStandardCompare($1) == .orderedAscending
        }.first == "apple")
    }
}
