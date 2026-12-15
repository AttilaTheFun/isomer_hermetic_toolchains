// A Unicode date pattern (UTS #35's date field symbols), as DateFormatter's
// `dateFormat` gives it: read into literals and fields, a date formatted by
// it and text parsed by it, with the calendar's arithmetic and the
// formatter's symbols. No ICU: it works in the SDKs without
// FoundationInternationalization as in those with it.

import FoundationEssentials
#if canImport(IsomerFoundationInternationalization)
import FoundationInternationalization
#endif

struct DateFormatPattern {
    enum Token: Equatable {
        case literal(String)
        case field(Character, Int)
    }

    /// What a pattern formats and parses with (DateFormatter's state).
    struct Environment {
        var calendar: Calendar
        var timeZone: TimeZone
        var locale: Locale
        var eras: [String], longEras: [String]
        var months: [String], shortMonths: [String], veryShortMonths: [String]
        var standaloneMonths: [String], shortStandaloneMonths: [String], veryShortStandaloneMonths: [String]
        var weekdays: [String], shortWeekdays: [String], veryShortWeekdays: [String]
        var standaloneWeekdays: [String], shortStandaloneWeekdays: [String], veryShortStandaloneWeekdays: [String]
        var quarters: [String], shortQuarters: [String]
        var standaloneQuarters: [String], shortStandaloneQuarters: [String]
        var am: String, pm: String
        var twoDigitStartYear: Int
        var defaultDate: Date?
        var isLenient: Bool
    }

    let tokens: [Token]

    /// Letters are fields, a run of one letter a field of that width; text
    /// in single quotes is literal ('' a quote, in quotes or out), as is
    /// everything else.
    init(_ pattern: String) {
        var tokens: [Token] = []
        var literal = ""
        func flush() {
            if !literal.isEmpty { tokens.append(.literal(literal)); literal = "" }
        }
        let chars = Array(pattern)
        var i = 0
        while i < chars.count {
            let c = chars[i]
            if c == "'" {
                if i + 1 < chars.count, chars[i + 1] == "'" { literal.append("'"); i += 2; continue }
                i += 1
                while i < chars.count {
                    if chars[i] == "'" {
                        if i + 1 < chars.count, chars[i + 1] == "'" { literal.append("'"); i += 2; continue }
                        i += 1
                        break
                    }
                    literal.append(chars[i]); i += 1
                }
            } else if Self.fieldLetters.contains(c) {
                var n = 1
                while i + n < chars.count, chars[i + n] == c { n += 1 }
                flush()
                tokens.append(.field(c, n))
                i += n
            } else {
                literal.append(c); i += 1
            }
        }
        flush()
        self.tokens = tokens
    }

    static let fieldLetters: Set<Character> = Set("GyYuUQqMLwWdDFEecabBhHKkmsSAzZOvVXx")

    // MARK: Formatting

    func format(_ date: Date, _ env: Environment) -> String {
        var calendar = env.calendar
        calendar.timeZone = env.timeZone
        // Milliseconds, as ICU keeps them (a pattern's S beyond three is
        // zeros), and the fields of the whole second.
        let milliseconds = Self.milliseconds(date)
        let second = Date(timeIntervalSinceReferenceDate: (milliseconds / 1000).rounded(.down))
        let millisecond = Int(milliseconds - (milliseconds / 1000).rounded(.down) * 1000)
        let c = calendar.dateComponents(
            [.era, .year, .month, .day, .hour, .minute, .second, .weekday, .weekdayOrdinal,
             .weekOfYear, .weekOfMonth, .yearForWeekOfYear], from: second)
        let offset = env.timeZone.secondsFromGMT(for: date)
        var out = ""
        for token in tokens {
            switch token {
            case .literal(let text): out += text
            case .field(let letter, let n):
                out += field(letter, n, c, date, millisecond, offset, calendar, env)
            }
        }
        return out
    }

    /// The date in milliseconds since 2001, down to the millisecond (a
    /// value a hair under one, from binary floating point, counts as it).
    static func milliseconds(_ date: Date) -> Double {
        let ms = date.timeIntervalSinceReferenceDate * 1000
        let down = ms.rounded(.down)
        return ms - down > 0.9999 ? down + 1 : down
    }

    private func field(_ letter: Character, _ n: Int, _ c: DateComponents, _ date: Date, _ millisecond: Int,
                       _ offset: Int, _ calendar: Calendar, _ env: Environment) -> String {
        let month = (c.month ?? 1) - 1
        let weekday = (c.weekday ?? 1) - 1
        let hour = c.hour ?? 0
        switch letter {
        case "G":
            let era = c.era ?? 1
            return n == 4 ? pick(env.longEras, era) : n == 5 ? String(pick(env.eras, era).prefix(1)) : pick(env.eras, era)
        case "y", "u", "U":
            let year = letter == "u" && (c.era ?? 1) == 0 ? 1 - (c.year ?? 0) : c.year ?? 0
            return n == 2 ? pad(year % 100, 2) : pad(year, n)
        case "Y":
            let year = c.yearForWeekOfYear ?? c.year ?? 0
            return n == 2 ? pad(year % 100, 2) : pad(year, n)
        case "Q", "q":
            let quarter = month / 3
            switch n {
            case 1, 2: return pad(quarter + 1, n)
            case 3: return pick(letter == "Q" ? env.shortQuarters : env.shortStandaloneQuarters, quarter)
            case 4: return pick(letter == "Q" ? env.quarters : env.standaloneQuarters, quarter)
            default: return String(quarter + 1)
            }
        case "M", "L":
            let standalone = letter == "L"
            switch n {
            case 1, 2: return pad(month + 1, n)
            case 3: return pick(standalone ? env.shortStandaloneMonths : env.shortMonths, month)
            case 4: return pick(standalone ? env.standaloneMonths : env.months, month)
            default: return pick(standalone ? env.veryShortStandaloneMonths : env.veryShortMonths, month)
            }
        case "w": return pad(c.weekOfYear ?? 0, n)
        case "W": return pad(c.weekOfMonth ?? 0, n)
        case "d": return pad(c.day ?? 0, n)
        case "D": return pad(calendar.ordinality(of: .day, in: .year, for: date) ?? 0, n)
        case "F": return pad(c.weekdayOrdinal ?? 0, n)
        case "E", "e", "c":
            if letter != "E", n <= 2 {
                // The weekday's number in the locale's week.
                return pad((weekday - (calendar.firstWeekday - 1) + 7) % 7 + 1, n)
            }
            let standalone = letter == "c"
            switch n {
            case 1, 2, 3: return pick(standalone ? env.shortStandaloneWeekdays : env.shortWeekdays, weekday)
            case 4: return pick(standalone ? env.standaloneWeekdays : env.weekdays, weekday)
            case 5: return pick(standalone ? env.veryShortStandaloneWeekdays : env.veryShortWeekdays, weekday)
            default: return String(pick(standalone ? env.shortStandaloneWeekdays : env.shortWeekdays, weekday).prefix(2))
            }
        case "a", "b", "B":
            let symbol = hour < 12 ? env.am : env.pm
            return n == 5 ? String(symbol.prefix(1)).lowercased() : symbol
        case "h": return pad(hour % 12 == 0 ? 12 : hour % 12, n)
        case "H": return pad(hour, n)
        case "K": return pad(hour % 12, n)
        case "k": return pad(hour == 0 ? 24 : hour, n)
        case "m": return pad(c.minute ?? 0, n)
        case "s": return pad(c.second ?? 0, n)
        case "S":
            let digits = pad(millisecond, 3)
            return n <= 3 ? String(digits.prefix(n)) : digits + String(repeating: "0", count: n - 3)
        case "A":
            return pad(((hour * 60 + (c.minute ?? 0)) * 60 + (c.second ?? 0)) * 1000 + millisecond, n)
        case "z":
            return n < 4 ? Self.shortName(env.timeZone, date, offset, env.locale)
                : Self.longName(env.timeZone, date, offset, env.locale)
        case "Z":
            switch n {
            case 1, 2, 3: return Self.iso(offset, minutes: .always, colon: false, z: false)
            case 4: return Self.gmt(offset, long: true)
            default: return Self.iso(offset, minutes: .always, colon: true, z: true)
            }
        case "O": return Self.gmt(offset, long: n >= 4)
        case "v":
            return n < 4 ? Self.genericName(env.timeZone, offset, short: true, env.locale)
                : Self.genericName(env.timeZone, offset, short: false, env.locale)
        case "V":
            return n <= 2 ? env.timeZone.identifier : Self.genericName(env.timeZone, offset, short: false, env.locale)
        case "X", "x":
            let z = letter == "X"
            switch n {
            case 1: return Self.iso(offset, minutes: .ifAny, colon: false, z: z)
            case 2: return Self.iso(offset, minutes: .always, colon: false, z: z)
            case 3: return Self.iso(offset, minutes: .always, colon: true, z: z)
            case 4: return Self.iso(offset, minutes: .always, colon: false, z: z, seconds: true)
            default: return Self.iso(offset, minutes: .always, colon: true, z: z, seconds: true)
            }
        default:
            return String(repeating: letter, count: n)
        }
    }

    private func pick(_ symbols: [String], _ index: Int) -> String {
        symbols.indices.contains(index) ? symbols[index] : ""
    }

    private func pad(_ value: Int, _ width: Int) -> String {
        let digits = String(abs(value))
        let padded = digits.count < width ? String(repeating: "0", count: width - digits.count) + digits : digits
        return value < 0 ? "-" + padded : padded
    }

    // MARK: Time zones

    enum Minutes { case always, ifAny }

    /// ISO 8601's offset: "-08", "-0800", "-08:00" (with seconds when the
    /// offset has them and they're asked for), or "Z" for GMT.
    static func iso(_ offset: Int, minutes: Minutes, colon: Bool, z: Bool, seconds: Bool = false) -> String {
        if offset == 0, z { return "Z" }
        let sign = offset < 0 ? "-" : "+"
        let total = abs(offset)
        let h = total / 3600, m = total / 60 % 60, s = total % 60
        func two(_ v: Int) -> String { v < 10 ? "0\(v)" : "\(v)" }
        var out = sign + two(h)
        if minutes == .always || m != 0 { out += (colon ? ":" : "") + two(m) }
        if seconds, s != 0 { out += (colon ? ":" : "") + two(s) }
        return out
    }

    /// The localized GMT format: "GMT", "GMT-8" ("GMT+5:30"), or the long
    /// "GMT-08:00".
    static func gmt(_ offset: Int, long: Bool) -> String {
        if offset == 0 { return "GMT" }
        let sign = offset < 0 ? "-" : "+"
        let total = abs(offset)
        let h = total / 3600, m = total / 60 % 60
        func two(_ v: Int) -> String { v < 10 ? "0\(v)" : "\(v)" }
        if long { return "GMT\(sign)\(two(h)):\(two(m))" }
        return m == 0 ? "GMT\(sign)\(h)" : "GMT\(sign)\(h):\(two(m))"
    }

    /// "PST": the zone's abbreviation where the locale has one, else the
    /// short GMT format. (UTC is "UTC" either way.)
    static func shortName(_ zone: TimeZone, _ date: Date, _ offset: Int, _ locale: Locale) -> String {
        if zone.identifier == "UTC" { return "UTC" }
        #if canImport(IsomerFoundationInternationalization)
        let style: TimeZone.NameStyle = zone.isDaylightSavingTime(for: date) ? .shortDaylightSaving : .shortStandard
        if let name = zone.localizedName(for: style, locale: locale), !name.isEmpty { return name }
        #endif
        return gmt(offset, long: false)
    }

    /// "Pacific Standard Time" where the locale names it, else the long GMT
    /// format.
    static func longName(_ zone: TimeZone, _ date: Date, _ offset: Int, _ locale: Locale) -> String {
        #if canImport(IsomerFoundationInternationalization)
        let style: TimeZone.NameStyle = zone.isDaylightSavingTime(for: date) ? .daylightSaving : .standard
        if let name = zone.localizedName(for: style, locale: locale), !name.isEmpty { return name }
        #endif
        return gmt(offset, long: true)
    }

    /// "PT", "Pacific Time" where the locale names it, else the GMT format.
    static func genericName(_ zone: TimeZone, _ offset: Int, short: Bool, _ locale: Locale) -> String {
        #if canImport(IsomerFoundationInternationalization)
        if let name = zone.localizedName(for: short ? .shortGeneric : .generic, locale: locale), !name.isEmpty {
            return name
        }
        #endif
        return gmt(offset, long: !short)
    }

    // MARK: Parsing

    /// What the text gave, field by field.
    private struct Parsed {
        var era: Int?
        var year: Int?
        var weekYear: Int?
        var month: Int?
        var day: Int?
        var dayOfYear: Int?
        var weekOfYear: Int?
        var weekday: Int?
        var hour: Int?
        var hour12: Int?
        var pm: Bool?
        var minute: Int?
        var second: Int?
        var fraction: Double?
        var millisecondsInDay: Int?
        var offset: Int?
        var zone: TimeZone?
    }

    func parse(_ text: String, _ env: Environment) -> Date? {
        let input = Array(text)
        var i = 0
        var p = Parsed()
        for (index, token) in tokens.enumerated() {
            switch token {
            case .literal(let literal):
                guard matchLiteral(literal, input, &i, env.isLenient) else { return nil }
            case .field(let letter, let n):
                let abutting: Bool = {
                    guard index + 1 < tokens.count, case .field(let next, let m) = tokens[index + 1] else { return false }
                    return Self.isNumeric(next, m)
                }()
                guard parseField(letter, n, abutting, input, &i, &p, env) else { return nil }
            }
        }
        guard i == input.count else { return nil }
        return resolve(p, env)
    }

    static func isNumeric(_ letter: Character, _ n: Int) -> Bool {
        switch letter {
        case "y", "Y", "u", "U", "w", "W", "d", "D", "F", "h", "H", "K", "k", "m", "s", "S", "A": return true
        case "M", "L", "Q", "q", "e", "c": return n < 3
        default: return false
        }
    }

    private static func isSpace(_ c: Character) -> Bool { c.isWhitespace }

    private func matchLiteral(_ literal: String, _ input: [Character], _ i: inout Int, _ lenient: Bool) -> Bool {
        for c in literal {
            if Self.isSpace(c) {
                // Whitespace matches any run of it (a space the narrow
                // no-break one before AM), or none.
                while i < input.count, Self.isSpace(input[i]) { i += 1 }
                continue
            }
            guard i < input.count else { return false }
            if input[i] == c || (lenient && String(input[i]).lowercased() == String(c).lowercased()) {
                i += 1
            } else {
                return false
            }
        }
        return true
    }

    private func number(_ input: [Character], _ i: inout Int, max: Int) -> (value: Int, digits: Int)? {
        var value = 0, digits = 0
        while i < input.count, digits < max, let d = input[i].wholeNumberValue, input[i].isASCII {
            value = value * 10 + d; digits += 1; i += 1
        }
        return digits == 0 ? nil : (value, digits)
    }

    /// The longest of the names the text starts with (in any case), and its
    /// index.
    private func name(_ lists: [[String]], _ input: [Character], _ i: inout Int) -> Int? {
        var best: (index: Int, length: Int)?
        for list in lists {
            for (index, symbol) in list.enumerated() where !symbol.isEmpty {
                let candidate = Array(symbol)
                guard candidate.count <= input.count - i, candidate.count > (best?.length ?? 0) else { continue }
                let slice = String(input[i..<(i + candidate.count)])
                if slice.lowercased() == symbol.lowercased() { best = (index, candidate.count) }
            }
        }
        guard let best else { return nil }
        i += best.length
        return best.index
    }

    private func parseField(_ letter: Character, _ n: Int, _ abutting: Bool, _ input: [Character], _ i: inout Int,
                            _ p: inout Parsed, _ env: Environment) -> Bool {
        let width = abutting ? n : 10
        switch letter {
        case "G":
            guard let era = name([env.longEras, env.eras], input, &i) else { return false }
            p.era = era
        case "y", "u", "U", "Y":
            guard let (value, digits) = number(input, &i, max: abutting ? n : 10) else { return false }
            var year = value
            if n == 2, digits == 2 {
                // Into the hundred years from the two-digit start date.
                let century = env.twoDigitStartYear / 100 * 100
                year = century + value
                if year < env.twoDigitStartYear { year += 100 }
            }
            if letter == "Y" { p.weekYear = year } else { p.year = year }
        case "Q", "q":
            if n < 3 {
                guard number(input, &i, max: width) != nil else { return false }
            } else {
                guard name([env.quarters, env.shortQuarters, env.standaloneQuarters, env.shortStandaloneQuarters],
                           input, &i) != nil else { return false }
            }
        case "M", "L":
            if n < 3 {
                guard let (value, _) = number(input, &i, max: abutting ? n : 2) else { return false }
                p.month = value
            } else {
                let lists = letter == "M" ? [env.months, env.shortMonths, env.standaloneMonths, env.shortStandaloneMonths]
                    : [env.standaloneMonths, env.shortStandaloneMonths, env.months, env.shortMonths]
                guard let month = name(n == 5 ? lists + [env.veryShortMonths] : lists, input, &i) else { return false }
                p.month = month + 1
            }
        case "w":
            guard let (value, _) = number(input, &i, max: abutting ? n : 2) else { return false }
            p.weekOfYear = value
        case "W", "F":
            guard number(input, &i, max: abutting ? n : 2) != nil else { return false }
        case "d":
            guard let (value, _) = number(input, &i, max: abutting ? n : 2) else { return false }
            p.day = value
        case "D":
            guard let (value, _) = number(input, &i, max: abutting ? n : 3) else { return false }
            p.dayOfYear = value
        case "E", "e", "c":
            if letter != "E", n <= 2 {
                guard let (value, _) = number(input, &i, max: 1) else { return false }
                p.weekday = (value - 1 + env.calendar.firstWeekday - 1) % 7 + 1
            } else {
                guard let weekday = name([env.weekdays, env.shortWeekdays, env.standaloneWeekdays,
                                          env.shortStandaloneWeekdays], input, &i) else { return false }
                p.weekday = weekday + 1
            }
        case "a", "b", "B":
            guard let index = name([[env.am, env.pm]], input, &i) else { return false }
            p.pm = index == 1
        case "h", "K":
            guard let (value, _) = number(input, &i, max: abutting ? n : 2) else { return false }
            guard env.isLenient || (letter == "h" ? (1...12).contains(value) : (0...11).contains(value)) else { return false }
            p.hour12 = value % 12
        case "H", "k":
            guard let (value, _) = number(input, &i, max: abutting ? n : 2) else { return false }
            guard env.isLenient || (letter == "H" ? (0...23).contains(value) : (1...24).contains(value)) else { return false }
            p.hour = letter == "k" && value == 24 ? 0 : value
        case "m":
            guard let (value, _) = number(input, &i, max: abutting ? n : 2) else { return false }
            p.minute = value
        case "s":
            guard let (value, _) = number(input, &i, max: abutting ? n : 2) else { return false }
            p.second = value
        case "S":
            guard let (value, digits) = number(input, &i, max: abutting ? n : 9) else { return false }
            p.fraction = Double(value) / pow10(digits)
        case "A":
            guard let (value, _) = number(input, &i, max: abutting ? n : 9) else { return false }
            p.millisecondsInDay = value
        case "z", "Z", "O", "v", "V", "X", "x":
            guard let zone = parseZone(letter, input, &i, env) else { return false }
            switch zone {
            case .offset(let offset): p.offset = offset
            case .zone(let zone): p.zone = zone
            }
        default:
            // A letter no field takes stands for itself.
            for c in String(repeating: letter, count: n) {
                guard i < input.count, input[i] == c else { return false }
                i += 1
            }
        }
        return true
    }

    private func pow10(_ n: Int) -> Double {
        var v = 1.0
        for _ in 0..<n { v *= 10 }
        return v
    }

    private enum Zone {
        case offset(Int)
        case zone(TimeZone)
    }

    /// The US zones' abbreviations, which name fixed offsets.
    private static let abbreviations: [String: Int] = [
        "UTC": 0, "UT": 0, "GMT": 0, "Z": 0,
        "EST": -5 * 3600, "EDT": -4 * 3600, "CST": -6 * 3600, "CDT": -5 * 3600,
        "MST": -7 * 3600, "MDT": -6 * 3600, "PST": -8 * 3600, "PDT": -7 * 3600,
        "AKST": -9 * 3600, "AKDT": -8 * 3600, "HST": -10 * 3600,
    ]

    /// Any of the forms the zone fields write: "Z", "+08", "-0800",
    /// "+08:00", "GMT", "GMT-8", "GMT+05:30", "UTC+1", an abbreviation
    /// ("PST") or an identifier ("Europe/Paris").
    private func parseZone(_ letter: Character, _ input: [Character], _ i: inout Int, _ env: Environment) -> Zone? {
        let start = i
        // GMT, UTC or UT, perhaps with an offset after it.
        for prefix in ["GMT", "UTC", "UT"] {
            let p = Array(prefix)
            if input.count - i >= p.count, String(input[i..<(i + p.count)]).uppercased() == prefix {
                i += p.count
                if let offset = signedOffset(input, &i) { return .offset(offset) }
                return .offset(0)
            }
        }
        if i < input.count, input[i] == "Z" || (env.isLenient && input[i] == "z") {
            // "Z" alone, not the start of a word.
            if i + 1 >= input.count || !input[i + 1].isLetter { i += 1; return .offset(0) }
        }
        if let offset = signedOffset(input, &i) { return .offset(offset) }
        // A word: an abbreviation or an identifier.
        var j = i
        while j < input.count, input[j].isLetter || input[j] == "/" || input[j] == "_" || (j > i && input[j] == "-") { j += 1 }
        guard j > i else { i = start; return nil }
        let word = String(input[i..<j])
        if let offset = Self.abbreviations[word.uppercased()] { i = j; return .offset(offset) }
        if let zone = TimeZone(abbreviation: word) ?? (word.contains("/") ? TimeZone(identifier: word) : nil) {
            i = j
            return .zone(zone)
        }
        i = start
        return nil
    }

    /// "+8", "-08", "+0800", "+08:00" (and seconds after them).
    private func signedOffset(_ input: [Character], _ i: inout Int) -> Int? {
        guard i < input.count, input[i] == "+" || input[i] == "-" || input[i] == "\u{2212}" else { return nil }
        let start = i
        let sign = input[i] == "+" ? 1 : -1
        i += 1
        var digits: [Int] = []
        var colons = 0
        while i < input.count {
            if let d = input[i].wholeNumberValue, input[i].isASCII { digits.append(d); i += 1 }
            else if input[i] == ":", !digits.isEmpty, i + 1 < input.count, input[i + 1].isASCII,
                    input[i + 1].wholeNumberValue != nil { colons += 1; i += 1 }
            else { break }
            if digits.count == 6 { break }
        }
        var h = 0, m = 0, s = 0
        switch (digits.count, colons) {
        case (1, 0): h = digits[0]
        case (2, 0): h = digits[0] * 10 + digits[1]
        case (3, 1): h = digits[0]; m = digits[1] * 10 + digits[2]
        case (3, 0): h = digits[0]; m = digits[1] * 10 + digits[2]
        case (4, _): h = digits[0] * 10 + digits[1]; m = digits[2] * 10 + digits[3]
        case (6, _): h = digits[0] * 10 + digits[1]; m = digits[2] * 10 + digits[3]; s = digits[4] * 10 + digits[5]
        default: i = start; return nil
        }
        guard h <= 23, m <= 59, s <= 59 else { i = start; return nil }
        return sign * (h * 3600 + m * 60 + s)
    }

    /// The date the fields say, the missing ones from the default date (or
    /// January 1st, 2000, midnight), in the zone the text named or the
    /// formatter's; unless lenient, nil for one whose fields the calendar
    /// had to move (February 30th).
    private func resolve(_ p: Parsed, _ env: Environment) -> Date? {
        var calendar = env.calendar
        if let offset = p.offset {
            guard let zone = TimeZone(secondsFromGMT: offset) else { return nil }
            calendar.timeZone = zone
        } else if let zone = p.zone {
            calendar.timeZone = zone
        } else {
            calendar.timeZone = env.timeZone
        }
        let defaults = env.defaultDate.map {
            calendar.dateComponents([.era, .year, .month, .day, .hour, .minute, .second], from: $0)
        }
        var c = DateComponents()
        var hour = p.hour
        if let hour12 = p.hour12 { hour = hour12 + (p.pm == true ? 12 : 0) }
        else if let h = hour, let pm = p.pm, h < 12, pm { hour = h + 12 }
        if let ms = p.millisecondsInDay, hour == nil {
            hour = ms / 3_600_000
            c.minute = ms / 60_000 % 60
            c.second = ms / 1000 % 60
        }
        if p.year == nil, p.month == nil, p.day == nil, p.dayOfYear == nil,
           p.weekYear != nil || p.weekOfYear != nil {
            // A week date: the week-based year, its week and the weekday.
            c.yearForWeekOfYear = p.weekYear ?? defaults?.year ?? 2000
            c.weekOfYear = p.weekOfYear ?? 1
            c.weekday = p.weekday ?? calendar.firstWeekday
        } else {
            c.era = p.era ?? (p.year == nil ? defaults?.era : nil) ?? 1
            c.year = p.year ?? p.weekYear ?? defaults?.year ?? 2000
            if let dayOfYear = p.dayOfYear, p.month == nil, p.day == nil {
                c.month = 1
                c.day = dayOfYear
            } else {
                c.month = p.month ?? defaults?.month ?? 1
                c.day = p.day ?? defaults?.day ?? 1
            }
        }
        c.hour = hour ?? defaults?.hour ?? 0
        if c.minute == nil { c.minute = p.minute ?? defaults?.minute ?? 0 }
        if c.second == nil { c.second = p.second ?? defaults?.second ?? 0 }
        guard var date = calendar.date(from: c) else { return nil }
        if !env.isLenient {
            let back = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
            if p.dayOfYear == nil || p.month != nil {
                if let month = p.month, back.month != month { return nil }
                if let day = p.day, back.day != day { return nil }
            }
            if let year = p.year, p.era != 0, back.year != year { return nil }
            if back.hour != c.hour || back.minute != c.minute || back.second != c.second { return nil }
        }
        if let fraction = p.fraction { date += fraction }
        if let ms = p.millisecondsInDay, p.hour == nil, p.hour12 == nil { date += Double(ms % 1000) / 1000 }
        return date
    }
}
