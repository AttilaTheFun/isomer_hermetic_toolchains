// DateFormatter, in every SDK: patterns formatted and parsed without ICU
// (en_US_POSIX, as code that exchanges dates uses), the styles (en_US's
// patterns in the plain SDKs, the locale's with FoundationInternationalization).

import Foundation
import Testing

/// Whether this Foundation has FoundationInternationalization (the -i18n
/// SDKs): without it every locale is en_001.
let internationalized = Locale(identifier: "fr_FR").identifier == "fr_FR"

/// 2001-02-03 04:05:06.789 UTC, a Saturday.
let reference = Date(timeIntervalSince1970: 981_173_106.789)

func posix(_ format: String, _ zone: TimeZone = TimeZone(secondsFromGMT: 0)!) -> DateFormatter {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.timeZone = zone
    formatter.dateFormat = format
    return formatter
}

@Suite struct DateFormatterTests {
    @Test(arguments: [
        ("yyyy-MM-dd'T'HH:mm:ss.SSSZ", "2001-02-03T04:05:06.789+0000"),
        ("yyyy-MM-dd'T'HH:mm:ssXXXXX", "2001-02-03T04:05:06Z"),
        ("EEE, dd MMM yyyy HH:mm:ss zzz", "Sat, 03 Feb 2001 04:05:06 GMT"),
        ("EEEE MMMM d, h:mm a", "Saturday February 3, 4:05 AM"),
        ("yy/M/d", "01/2/3"),
        ("y yyy yyyy", "2001 2001 2001"),
        ("M MM MMM MMMM MMMMM", "2 02 Feb February F"),
        ("LLL LLLL", "Feb February"),
        ("d dd D", "3 03 34"),
        ("E EEE EEEE EEEEE EEEEEE", "Sat Sat Saturday S Sa"),
        ("hh 'o''clock' a", "04 o'clock AM"),
        ("H HH h K k", "4 04 4 4 4"),
        ("m mm s ss", "5 05 6 06"),
        ("S SS SSS SSSSSS", "7 78 789 789000"),
        ("Q QQ QQQ QQQQ", "1 01 Q1 1st quarter"),
        ("G GGGG", "AD Anno Domini"),
        ("Z ZZZZ ZZZZZ", "+0000 GMT Z"),
        ("X XX XXX x xx xxx", "Z Z Z +00 +0000 +00:00"),
        ("'quoted ''text''' yyyy", "quoted 'text' 2001"),
    ])
    func formats(_ format: String, _ expected: String) {
        #expect(posix(format).string(from: reference) == expected)
    }

    @Test(arguments: [
        ("Z", "-0800"), ("ZZZZ", "GMT-08:00"), ("ZZZZZ", "-08:00"), ("O", "GMT-8"), ("OOOO", "GMT-08:00"),
        ("X", "-08"), ("XX", "-0800"), ("XXX", "-08:00"), ("x", "-08"),
        ("HH:mm", "20:05"),
    ])
    func formatsInAnOffset(_ format: String, _ expected: String) {
        #expect(posix(format, TimeZone(secondsFromGMT: -8 * 3600)!).string(from: reference) == expected)
    }

    @Test func formatsHalfHourOffsets() {
        let india = TimeZone(secondsFromGMT: 5 * 3600 + 1800)!
        #expect(posix("XXX X O", india).string(from: reference) == "+05:30 +0530 GMT+5:30")
        #expect(posix("HH:mm", india).string(from: reference) == "09:35")
    }

    @Test func formatsTheAfternoonAndMidnight() {
        let afternoon = Date(timeIntervalSince1970: 981_216_300) // 16:05
        #expect(posix("h:mm a K k H").string(from: afternoon) == "4:05 PM 4 16 16")
        let midnight = Date(timeIntervalSince1970: 981_158_400)
        #expect(posix("h a K k H").string(from: midnight) == "12 AM 0 24 0")
    }

    @Test(arguments: [
        ("yyyy-MM-dd'T'HH:mm:ssZ", "2001-02-03T05:05:06+0100", 981_173_106.0),
        ("yyyy-MM-dd'T'HH:mm:ssZZZZZ", "2001-02-03T04:05:06Z", 981_173_106.0),
        ("yyyy-MM-dd'T'HH:mm:ss.SSSXXXXX", "2001-02-02T23:05:06.789-05:00", 981_173_106.789),
        ("EEE, dd MMM yyyy HH:mm:ss zzz", "Sat, 03 Feb 2001 04:05:06 GMT", 981_173_106.0),
        ("EEE, dd MMM yyyy HH:mm:ss zzz", "Fri, 02 Feb 2001 20:05:06 PST", 981_173_106.0),
        ("EEE, dd MMM yyyy HH:mm:ss Z", "Sat, 03 Feb 2001 04:05:06 +0000", 981_173_106.0),
        ("yyyyMMddHHmmss", "20010203040506", 981_173_106.0),
        ("MMMM d, yyyy h:mm a", "February 3, 2001 4:05 AM", 981_173_100.0),
        ("MMMM d, yyyy h:mm a", "february 3, 2001 4:05 pm", 981_216_300.0),
        ("MMM d, yyyy", "Feb 3, 2001", 981_158_400.0),
        ("dd/MM/yy", "03/02/01", 981_158_400.0),
        ("yyyy-MM-dd HH:mm:ss.SSSSSS", "2001-02-03 04:05:06.789000", 981_173_106.789),
        ("yyyy-MM-dd'T'HH:mm:ssO", "2001-02-03T12:05:06GMT+8", 981_173_106.0),
    ])
    func parses(_ format: String, _ text: String, _ seconds: Double) throws {
        let date = try #require(posix(format).date(from: text))
        #expect(abs(date.timeIntervalSince1970 - seconds) < 0.0005)
    }

    @Test func parsesMissingFieldsAsApplesDo() throws {
        // Only a time: January 1st, 2000.
        let time = try #require(posix("HH:mm").date(from: "10:30"))
        #expect(time.timeIntervalSince1970 == 946_722_600)
        // From the default date, when there is one.
        let formatter = posix("HH:mm")
        formatter.defaultDate = reference
        let later = try #require(formatter.date(from: "10:30"))
        #expect(posix("yyyy-MM-dd HH:mm:ss").string(from: later) == "2001-02-03 10:30:06")
    }

    @Test func parsesTwoDigitYearsFromTheStartDate() throws {
        #expect(posix("yyyy").string(from: try #require(posix("yy").date(from: "49"))) == "2049")
        #expect(posix("yyyy").string(from: try #require(posix("yy").date(from: "50"))) == "1950")
        let formatter = posix("yy")
        formatter.twoDigitStartDate = posix("yyyy").date(from: "2000")
        #expect(posix("yyyy").string(from: try #require(formatter.date(from: "50"))) == "2050")
    }

    @Test(arguments: [
        ("yyyy-MM-dd", "2001-02-30"),
        ("yyyy-MM-dd", "2001-13-01"),
        ("HH:mm", "25:00"),
        ("yyyy-MM-dd", "2001-02-03x"),
        ("yyyy-MM-dd", "2001/02/03"),
        ("MMM d", "Foo 3"),
        ("yyyy-MM-dd'T'HH:mm:ssZ", "2001-02-03T04:05:06"),
        ("yyyy", ""),
    ])
    func rejects(_ format: String, _ text: String) {
        #expect(posix(format).date(from: text) == nil)
    }

    @Test func lenientParsingResolvesOverflow() throws {
        let formatter = posix("yyyy-MM-dd")
        formatter.isLenient = true
        let date = try #require(formatter.date(from: "2001-02-30"))
        #expect(posix("yyyy-MM-dd").string(from: date) == "2001-03-02")
    }

    @Test func roundTripsEveryPattern() throws {
        for format in ["yyyy-MM-dd'T'HH:mm:ss.SSSZZZZZ", "EEE, d MMM yyyy HH:mm:ss Z", "MM/dd/yyyy hh:mm:ss a",
                       "yyyyMMdd'T'HHmmssSSSxx", "EEEE, MMMM d, y 'at' h:mm:ss a XXX"] {
            let formatter = posix(format, TimeZone(secondsFromGMT: 3 * 3600)!)
            let text = formatter.string(from: reference)
            let date = try #require(formatter.date(from: text), "\(format): \(text)")
            #expect(formatter.string(from: date) == text)
        }
    }

    @Test func noFormatIsEmpty() {
        let formatter = DateFormatter()
        #expect(formatter.dateFormat == "")
        #expect(formatter.string(from: reference) == "")
        #expect(formatter.date(from: "2001") == nil)
    }

    @Test func symbolsAreTheCalendarsUnlessSet() {
        let formatter = posix("MMMM a EEE")
        #expect(formatter.monthSymbols.count == 12)
        #expect(formatter.monthSymbols[1] == "February")
        #expect(formatter.shortWeekdaySymbols[6] == "Sat")
        #expect(formatter.amSymbol == "AM")
        formatter.amSymbol = "am"
        formatter.shortWeekdaySymbols = ["su", "mo", "tu", "we", "th", "fr", "sa"]
        formatter.monthSymbols = (1...12).map { "M\($0)" }
        #expect(formatter.string(from: reference) == "M2 am sa")
        #expect(formatter.date(from: "M2 am sa") != nil)
    }

    @Test func stylesSetThePattern() {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US")
        formatter.dateStyle = .medium
        #expect(formatter.dateFormat == "MMM d, y")
        formatter.timeStyle = .short
        #expect(formatter.dateFormat == "MMM d, y 'at' h:mm\u{202F}a")
        formatter.dateStyle = .short
        #expect(formatter.dateFormat == "M/d/yy, h:mm\u{202F}a")
        formatter.dateStyle = .long
        #expect(formatter.dateFormat == "MMMM d, y 'at' h:mm\u{202F}a")
        // A pattern set overrides the styles, until a style is set again.
        formatter.dateFormat = "yyyy"
        #expect(formatter.dateStyle == .long)
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        #expect(formatter.string(from: reference) == "2001")
        formatter.timeStyle = .none
        #expect(formatter.dateFormat == "MMMM d, y")
    }

    @Test func stylesFormatInEnglishAndInTheLocale() {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateStyle = .medium
        formatter.timeStyle = .none
        #expect(formatter.string(from: reference) == "Feb 3, 2001")
        formatter.dateStyle = .long
        #expect(formatter.string(from: reference) == "February 3, 2001")
        formatter.dateStyle = .full
        #expect(formatter.string(from: reference) == "Saturday, February 3, 2001")
        formatter.dateStyle = .short
        #expect(formatter.string(from: reference) == "2/3/01")
        formatter.dateStyle = .none
        formatter.timeStyle = .short
        #expect(formatter.string(from: reference) == "4:05\u{202F}AM")
        formatter.timeStyle = .medium
        #expect(formatter.string(from: reference) == "4:05:06\u{202F}AM")
        formatter.dateStyle = .short
        formatter.timeStyle = .short
        #expect(formatter.string(from: reference) == "2/3/01, 4:05\u{202F}AM")
        formatter.dateStyle = .medium
        #expect(formatter.string(from: reference) == "Feb 3, 2001 at 4:05\u{202F}AM")
        formatter.dateStyle = .none
        formatter.timeStyle = .long
        #expect(formatter.string(from: reference) == "4:05:06\u{202F}AM GMT")
        formatter.dateStyle = .short
        formatter.timeStyle = .short
        #expect(formatter.date(from: "2/3/01, 4:05\u{202F}AM")?.timeIntervalSince1970 == 981_173_100)
        #expect(DateFormatter.localizedString(from: reference, dateStyle: .none, timeStyle: .none) == "")

        let french = DateFormatter()
        french.locale = Locale(identifier: "fr_FR")
        french.timeZone = TimeZone(secondsFromGMT: 0)
        french.dateStyle = .long
        let pattern = DateFormatter()
        pattern.locale = Locale(identifier: "fr_FR")
        pattern.timeZone = TimeZone(secondsFromGMT: 0)
        pattern.dateFormat = "EEEE d MMMM"
        if internationalized {
            #expect(french.string(from: reference) == "3 février 2001")
            #expect(pattern.string(from: reference) == "samedi 3 février")
            #expect(pattern.date(from: "samedi 3 février") != nil)
        } else {
            #expect(french.string(from: reference) == "February 3, 2001")
            #expect(pattern.string(from: reference) == "Saturday 3 February")
        }
    }

    @Test func namesZonesWhereItCan() {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US")
        formatter.dateFormat = "z zzzz"
        if internationalized, let pacific = TimeZone(identifier: "America/Los_Angeles") {
            formatter.timeZone = pacific
            #expect(formatter.string(from: reference) == "PST Pacific Standard Time")
        } else {
            formatter.timeZone = TimeZone(secondsFromGMT: -8 * 3600)
            #expect(formatter.string(from: reference) == "GMT-8 GMT-08:00")
        }
    }

    @Test func isAFormatter() {
        let formatter: Formatter = posix("yyyy")
        #expect(formatter.string(for: reference) == "2001")
        #expect(formatter.string(for: 2001) == nil)
        #expect(formatter.editingString(for: reference) == "2001")
    }
}
