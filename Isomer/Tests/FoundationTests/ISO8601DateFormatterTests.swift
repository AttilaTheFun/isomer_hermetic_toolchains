// ISO8601DateFormatter, in every SDK (FoundationEssentials' ISO 8601 style
// needs no ICU).

import Foundation
import Testing

@Suite struct ISO8601DateFormatterTests {
    @Test func internetDateTime() throws {
        let formatter = ISO8601DateFormatter()
        #expect(formatter.formatOptions == .withInternetDateTime)
        #expect(formatter.timeZone == TimeZone(secondsFromGMT: 0))
        #expect(formatter.string(from: reference) == "2001-02-03T04:05:06Z")
        let date = try #require(formatter.date(from: "2001-02-03T05:05:06+01:00"))
        #expect(date.timeIntervalSince1970 == 981_173_106)
        #expect(formatter.date(from: "not a date") == nil)
    }

    @Test func fractionalSeconds() throws {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        #expect(formatter.string(from: reference) == "2001-02-03T04:05:06.789Z")
        let date = try #require(formatter.date(from: "2001-02-03T04:05:06.789Z"))
        #expect(abs(date.timeIntervalSince1970 - 981_173_106.789) < 0.0005)
    }

    @Test func options() {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = .withFullDate
        #expect(formatter.string(from: reference) == "2001-02-03")
        formatter.formatOptions = [.withYear, .withMonth, .withDay, .withTime, .withTimeZone]
        #expect(formatter.string(from: reference) == "20010203T040506Z")
        formatter.formatOptions = [.withInternetDateTime, .withSpaceBetweenDateAndTime]
        #expect(formatter.string(from: reference) == "2001-02-03 04:05:06Z")
    }

    @Test func timeZones() {
        let formatter = ISO8601DateFormatter()
        formatter.timeZone = TimeZone(secondsFromGMT: 3600)
        #expect(formatter.string(from: reference) == "2001-02-03T05:05:06+01:00")
        formatter.timeZone = nil
        #expect(formatter.timeZone == TimeZone(secondsFromGMT: 0))
        #expect(ISO8601DateFormatter.string(from: reference, timeZone: TimeZone(secondsFromGMT: -3600)!,
                                            formatOptions: .withInternetDateTime) == "2001-02-03T03:05:06-01:00")
    }

    @Test func isAFormatter() {
        let formatter: Formatter = ISO8601DateFormatter()
        #expect(formatter.string(for: reference) == "2001-02-03T04:05:06Z")
        #expect(formatter.string(for: "2001") == nil)
        let relative: Formatter = RelativeDateTimeFormatter()
        #expect(relative.string(for: 1) == nil)
    }
}
