// DateFormatter: dates as text and back, by a Unicode date pattern
// (`dateFormat`) or by the locale's styles (`dateStyle`, `timeStyle`), as
// Apple's Foundation and corelibs have it, for the code (most third-party
// Swift among it) written against it rather than FormatStyle. A Swift class,
// a Formatter as Apple's is.
//
// A pattern is read here (DateFormatPattern.swift), not by ICU, so it works
// in every SDK, with FoundationInternationalization or without: y, Y, u, G,
// Q, q, M, L, w, W, d, D, F, E, e, c, a, b, h, H, K, k, m, s, S, A, z, Z, O,
// v, V, X and x, and quoted literals, formatted and parsed. Names (months,
// weekdays, AM/PM, eras) are the calendar's symbols: localized with
// FoundationInternationalization (the -i18n SDKs), English without it
// (CalendarSymbols.swift), as `en_US_POSIX` names them; a time zone's names
// are its GMT offset without it ("GMT-8", "GMT-08:00"), and only GMT and
// fixed offsets are time zones there.
//
// The styles are FoundationInternationalization's Date.FormatStyle when the
// SDK has it, so localized as Apple's are; without it they are en_US's
// patterns (`dateFormat` says which), for every locale.
//
// Not here: the template methods (`dateFormat(fromTemplate:options:locale:)`,
// `setLocalizedDateFormatFromTemplate(_:)`), relative formatting
// (`doesRelativeDateFormatting`), the macOS formatter behaviors and
// getObjectValue(_:for:range:).

import FoundationEssentials
#if canImport(IsomerFoundationInternationalization)
import FoundationInternationalization
#endif

open class DateFormatter: Formatter, @unchecked Sendable {
    /// The locale's predefined formats, from the shortest to the longest.
    public enum Style: UInt, Sendable {
        case none = 0
        case short = 1
        case medium = 2
        case long = 3
        case full = 4
    }

    public override init() { super.init() }

    // MARK: Format

    /// The pattern set, or nil while the styles decide.
    private var customFormat: String?

    /// The Unicode date pattern ("yyyy-MM-dd'T'HH:mm:ssZ"). Setting it
    /// overrides the styles; setting a style replaces it with the style's
    /// (en_US's patterns: with FoundationInternationalization the styles
    /// format as the locale's, which this doesn't say).
    open var dateFormat: String! {
        get { customFormat ?? Self.stylePattern(date: dateStyle, time: timeStyle) }
        set { customFormat = newValue ?? "" }
    }

    open var dateStyle: Style = .none {
        didSet { customFormat = nil }
    }

    open var timeStyle: Style = .none {
        didSet { customFormat = nil }
    }

    /// The pattern read and what it is formatted with, kept until a
    /// property changes (each of them reads the calendar, which is ICU's
    /// work with FoundationInternationalization), behind a lock: a formatter
    /// formats on any thread, as Apple's does.
    private let lock = NSLock()
    private var prepared: (format: String, pattern: DateFormatPattern, environment: DateFormatPattern.Environment)?

    private func invalidate() {
        lock.lock()
        prepared = nil
        lock.unlock()
    }

    private func prepare() -> (DateFormatPattern, DateFormatPattern.Environment) {
        lock.lock()
        defer { lock.unlock() }
        let format: String = dateFormat ?? ""
        if let prepared, prepared.format == format { return (prepared.pattern, prepared.environment) }
        let result = (DateFormatPattern(format), environment())
        prepared = (format, result.0, result.1)
        return result
    }

    private var storedLocale: Locale?
    private var storedTimeZone: TimeZone?
    private var storedCalendar: Calendar?

    /// The current locale unless set (nil sets it back).
    open var locale: Locale! {
        get { storedLocale ?? .current }
        set { storedLocale = newValue; invalidate() }
    }

    /// The current time zone unless set (nil sets it back).
    open var timeZone: TimeZone! {
        get { storedTimeZone ?? .current }
        set { storedTimeZone = newValue; invalidate() }
    }

    /// The locale's calendar unless set (nil sets it back), in the
    /// formatter's time zone.
    open var calendar: Calendar! {
        get {
            var calendar = storedCalendar ?? locale.calendar
            calendar.timeZone = timeZone
            calendar.locale = locale
            return calendar
        }
        set { storedCalendar = newValue; invalidate() }
    }

    /// Whether parsing accepts what is out of range (February 30th, the
    /// 25th hour) and names in any case, as the calendar resolves them.
    open var isLenient: Bool = false {
        didSet { invalidate() }
    }

    /// Where a parsed date's missing fields come from (with none: January
    /// 1st, 2000, midnight, as Apple's).
    open var defaultDate: Date? {
        didSet { invalidate() }
    }

    /// The start of the hundred years a two-digit year ("yy") is parsed into
    /// (1950 unless set).
    open var twoDigitStartDate: Date? {
        didSet { invalidate() }
    }

    open var formattingContext: Formatter.Context = .unknown

    /// Apple's formats Date's own values; there is no NSCalendarDate here.
    open var generatesCalendarDates: Bool = false

    // MARK: Symbols (the calendar's in the locale unless set)

    private var symbols: [SymbolKey: [String]] = [:] {
        didSet { invalidate() }
    }

    private enum SymbolKey: Hashable {
        case era, longEra, month, shortMonth, veryShortMonth, standaloneMonth, shortStandaloneMonth,
             veryShortStandaloneMonth, weekday, shortWeekday, veryShortWeekday, standaloneWeekday,
             shortStandaloneWeekday, veryShortStandaloneWeekday, quarter, shortQuarter, standaloneQuarter,
             shortStandaloneQuarter, am, pm
    }

    private func symbol(_ key: SymbolKey, _ fallback: (Calendar) -> [String]) -> [String] {
        symbols[key] ?? fallback(calendar)
    }

    open var eraSymbols: [String]! {
        get { symbol(.era) { $0.eraSymbols } }
        set { symbols[.era] = newValue }
    }
    open var longEraSymbols: [String]! {
        get { symbol(.longEra) { $0.longEraSymbols } }
        set { symbols[.longEra] = newValue }
    }
    open var monthSymbols: [String]! {
        get { symbol(.month) { $0.monthSymbols } }
        set { symbols[.month] = newValue }
    }
    open var shortMonthSymbols: [String]! {
        get { symbol(.shortMonth) { $0.shortMonthSymbols } }
        set { symbols[.shortMonth] = newValue }
    }
    open var veryShortMonthSymbols: [String]! {
        get { symbol(.veryShortMonth) { $0.veryShortMonthSymbols } }
        set { symbols[.veryShortMonth] = newValue }
    }
    open var standaloneMonthSymbols: [String]! {
        get { symbol(.standaloneMonth) { $0.standaloneMonthSymbols } }
        set { symbols[.standaloneMonth] = newValue }
    }
    open var shortStandaloneMonthSymbols: [String]! {
        get { symbol(.shortStandaloneMonth) { $0.shortStandaloneMonthSymbols } }
        set { symbols[.shortStandaloneMonth] = newValue }
    }
    open var veryShortStandaloneMonthSymbols: [String]! {
        get { symbol(.veryShortStandaloneMonth) { $0.veryShortStandaloneMonthSymbols } }
        set { symbols[.veryShortStandaloneMonth] = newValue }
    }
    open var weekdaySymbols: [String]! {
        get { symbol(.weekday) { $0.weekdaySymbols } }
        set { symbols[.weekday] = newValue }
    }
    open var shortWeekdaySymbols: [String]! {
        get { symbol(.shortWeekday) { $0.shortWeekdaySymbols } }
        set { symbols[.shortWeekday] = newValue }
    }
    open var veryShortWeekdaySymbols: [String]! {
        get { symbol(.veryShortWeekday) { $0.veryShortWeekdaySymbols } }
        set { symbols[.veryShortWeekday] = newValue }
    }
    open var standaloneWeekdaySymbols: [String]! {
        get { symbol(.standaloneWeekday) { $0.standaloneWeekdaySymbols } }
        set { symbols[.standaloneWeekday] = newValue }
    }
    open var shortStandaloneWeekdaySymbols: [String]! {
        get { symbol(.shortStandaloneWeekday) { $0.shortStandaloneWeekdaySymbols } }
        set { symbols[.shortStandaloneWeekday] = newValue }
    }
    open var veryShortStandaloneWeekdaySymbols: [String]! {
        get { symbol(.veryShortStandaloneWeekday) { $0.veryShortStandaloneWeekdaySymbols } }
        set { symbols[.veryShortStandaloneWeekday] = newValue }
    }
    open var quarterSymbols: [String]! {
        get { symbol(.quarter) { $0.quarterSymbols } }
        set { symbols[.quarter] = newValue }
    }
    open var shortQuarterSymbols: [String]! {
        get { symbol(.shortQuarter) { $0.shortQuarterSymbols } }
        set { symbols[.shortQuarter] = newValue }
    }
    open var standaloneQuarterSymbols: [String]! {
        get { symbol(.standaloneQuarter) { $0.standaloneQuarterSymbols } }
        set { symbols[.standaloneQuarter] = newValue }
    }
    open var shortStandaloneQuarterSymbols: [String]! {
        get { symbol(.shortStandaloneQuarter) { $0.shortStandaloneQuarterSymbols } }
        set { symbols[.shortStandaloneQuarter] = newValue }
    }
    open var amSymbol: String! {
        get { symbols[.am]?.first ?? calendar.amSymbol }
        set { symbols[.am] = newValue.map { [$0] } }
    }
    open var pmSymbol: String! {
        get { symbols[.pm]?.first ?? calendar.pmSymbol }
        set { symbols[.pm] = newValue.map { [$0] } }
    }

    // MARK: Formatting and parsing

    open func string(from date: Date) -> String {
        #if canImport(IsomerFoundationInternationalization)
        if let style = styleFormat() { return style.format(date) }
        #endif
        let (pattern, environment) = prepare()
        return pattern.format(date, environment)
    }

    /// The date the text says, read by the pattern (or the styles); nil when
    /// it doesn't match, all of it, or (unless lenient) says a date that
    /// isn't one.
    open func date(from string: String) -> Date? {
        #if canImport(IsomerFoundationInternationalization)
        if let style = styleFormat() { return try? style.parse(string) }
        #endif
        let (pattern, environment) = prepare()
        return pattern.parse(string, environment)
    }

    /// A date's text; nil for anything but a date.
    open override func string(for obj: Any?) -> String? {
        guard let date = obj as? Date else { return nil }
        return string(from: date)
    }

    open class func localizedString(from date: Date, dateStyle dstyle: Style, timeStyle tstyle: Style) -> String {
        let formatter = DateFormatter()
        formatter.dateStyle = dstyle
        formatter.timeStyle = tstyle
        return formatter.string(from: date)
    }

    // MARK: Styles

    /// en_US's patterns for the styles (CLDR's: a narrow no-break space
    /// before AM and PM), and how a date and a time are joined (", " after a
    /// short date, " at " after the others, as ICU joins them).
    static func stylePattern(date: Style, time: Style) -> String {
        let datePattern: String? = switch date {
        case .none: nil
        case .short: "M/d/yy"
        case .medium: "MMM d, y"
        case .long: "MMMM d, y"
        case .full: "EEEE, MMMM d, y"
        }
        let timePattern: String? = switch time {
        case .none: nil
        case .short: "h:mm\u{202F}a"
        case .medium: "h:mm:ss\u{202F}a"
        case .long: "h:mm:ss\u{202F}a z"
        case .full: "h:mm:ss\u{202F}a zzzz"
        }
        switch (datePattern, timePattern) {
        case (let d?, let t?): return date == .short ? "\(d), \(t)" : "\(d) 'at' \(t)"
        case (let d?, nil): return d
        case (nil, let t?): return t
        case (nil, nil): return ""
        }
    }

    #if canImport(IsomerFoundationInternationalization)
    /// FoundationInternationalization's style for the formatter's styles,
    /// when they decide (no pattern set, and a style that isn't none).
    private func styleFormat() -> Date.FormatStyle? {
        guard customFormat == nil, dateStyle != .none || timeStyle != .none else { return nil }
        var style = Date.FormatStyle(locale: locale, calendar: calendar, timeZone: timeZone)
        switch dateStyle {
        case .none: break
        case .short: style = style.year(.twoDigits).month(.defaultDigits).day(.defaultDigits)
        case .medium: style = style.year().month(.abbreviated).day()
        case .long: style = style.year().month(.wide).day()
        case .full: style = style.year().month(.wide).day().weekday(.wide)
        }
        switch timeStyle {
        case .none: break
        case .short: style = style.hour().minute(.twoDigits)
        case .medium: style = style.hour().minute(.twoDigits).second(.twoDigits)
        case .long: style = style.hour().minute(.twoDigits).second(.twoDigits).timeZone(.specificName(.short))
        case .full: style = style.hour().minute(.twoDigits).second(.twoDigits).timeZone(.specificName(.long))
        }
        return style
    }
    #endif

    /// What the pattern formats and parses with: the calendar in the time
    /// zone and locale, and the symbols.
    private func environment() -> DateFormatPattern.Environment {
        let calendar: Calendar = self.calendar
        let start = twoDigitStartDate.map { calendar.component(.year, from: $0) } ?? 1950
        return DateFormatPattern.Environment(
            calendar: calendar, timeZone: timeZone, locale: locale,
            eras: eraSymbols, longEras: longEraSymbols,
            months: monthSymbols, shortMonths: shortMonthSymbols, veryShortMonths: veryShortMonthSymbols,
            standaloneMonths: standaloneMonthSymbols, shortStandaloneMonths: shortStandaloneMonthSymbols,
            veryShortStandaloneMonths: veryShortStandaloneMonthSymbols,
            weekdays: weekdaySymbols, shortWeekdays: shortWeekdaySymbols, veryShortWeekdays: veryShortWeekdaySymbols,
            standaloneWeekdays: standaloneWeekdaySymbols, shortStandaloneWeekdays: shortStandaloneWeekdaySymbols,
            veryShortStandaloneWeekdays: veryShortStandaloneWeekdaySymbols,
            quarters: quarterSymbols, shortQuarters: shortQuarterSymbols,
            standaloneQuarters: standaloneQuarterSymbols, shortStandaloneQuarters: shortStandaloneQuarterSymbols,
            am: amSymbol, pm: pmSymbol,
            twoDigitStartYear: start, defaultDate: defaultDate, isLenient: isLenient)
    }
}
