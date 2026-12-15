// NumberFormatter: numbers as text and back, by a style (decimal, percent,
// currency and the rest) and the digits, grouping, rounding and symbols set
// on it, as Apple's Foundation and corelibs have it, for the code (most
// third-party Swift among it) written against it rather than FormatStyle. A
// Swift class, a Formatter as Apple's is.
//
// With FoundationInternationalization (the -i18n SDKs) a formatter whose
// symbols and affixes are its locale's formats and parses with its
// Decimal.FormatStyle, so as Apple's do in every locale. Without it, or once
// a symbol, an affix, the multiplier or half-down rounding is set, the
// number is written here: the digits rounded in decimal (a Double by its
// shortest text, so 0.1 is 0.1), grouped and given the style's affixes, in
// en_US's conventions with the locale's separators (the plain SDKs' locales
// all have "." and ","). Spelled-out and ordinal numbers are English in both.
//
// Not here: format strings (`positiveFormat`, `negativeFormat`), padding
// (`formatWidth`), `minimum`/`maximum`, rounding increments, and
// NSDecimalNumber (`generatesDecimalNumbers`).

import FoundationEssentials
#if canImport(IsomerFoundationInternationalization)
import FoundationInternationalization
#endif

open class NumberFormatter: Formatter, @unchecked Sendable {
    public enum Style: UInt, Sendable {
        case none = 0
        case decimal = 1
        case currency = 2
        case percent = 3
        case scientific = 4
        case spellOut = 5
        case ordinal = 6
        case currencyISOCode = 8
        case currencyPlural = 9
        case currencyAccounting = 10
    }

    public enum RoundingMode: UInt, Sendable {
        case ceiling = 0
        case floor = 1
        case down = 2
        case up = 3
        case halfEven = 4
        case halfDown = 5
        case halfUp = 6
    }

    public override init() { super.init() }

    /// Setting it puts the style's digits and grouping back.
    open var numberStyle: Style = .none {
        didSet { digits = Digits() }
    }

    private var storedLocale: Locale?

    /// The current locale unless set (nil sets it back).
    open var locale: Locale! {
        get { storedLocale ?? .current }
        set { storedLocale = newValue }
    }

    // MARK: Digits (the style's unless set)

    private struct Digits {
        var minimumInteger: Int?
        var maximumInteger: Int?
        var minimumFraction: Int?
        var maximumFraction: Int?
        var grouping: Bool?
        var isEmpty: Bool {
            minimumInteger == nil && maximumInteger == nil && minimumFraction == nil && maximumFraction == nil
        }
    }
    private var digits = Digits()

    private var isCurrency: Bool {
        [.currency, .currencyISOCode, .currencyPlural, .currencyAccounting].contains(numberStyle)
    }

    open var minimumIntegerDigits: Int {
        get { digits.minimumInteger ?? (numberStyle == .none ? 0 : 1) }
        set {
            digits.minimumInteger = max(0, newValue)
            if maximumIntegerDigits < newValue { digits.maximumInteger = newValue }
        }
    }

    open var maximumIntegerDigits: Int {
        get { digits.maximumInteger ?? (numberStyle == .none ? 42 : numberStyle == .scientific ? 1 : 2_000_000_000) }
        set {
            digits.maximumInteger = max(0, newValue)
            if minimumIntegerDigits > newValue { digits.minimumInteger = max(0, newValue) }
        }
    }

    open var minimumFractionDigits: Int {
        get { digits.minimumFraction ?? (isCurrency ? currencyFractionDigits : 0) }
        set {
            digits.minimumFraction = max(0, newValue)
            if maximumFractionDigits < newValue { digits.maximumFraction = newValue }
        }
    }

    open var maximumFractionDigits: Int {
        get {
            if let maximum = digits.maximumFraction { return maximum }
            switch numberStyle {
            case .decimal: return 3
            case .scientific: return 16
            default: return isCurrency ? currencyFractionDigits : 0
            }
        }
        set {
            digits.maximumFraction = max(0, newValue)
            if minimumFractionDigits > newValue { digits.minimumFraction = max(0, newValue) }
        }
    }

    open var usesGroupingSeparator: Bool {
        get { digits.grouping ?? ![.none, .scientific].contains(numberStyle) }
        set { digits.grouping = newValue }
    }

    open var groupingSize: Int = 3
    open var secondaryGroupingSize: Int = 0
    open var usesSignificantDigits: Bool = false
    open var minimumSignificantDigits: Int = 1 {
        didSet { if maximumSignificantDigits < minimumSignificantDigits { maximumSignificantDigits = minimumSignificantDigits } }
    }
    open var maximumSignificantDigits: Int = 6 {
        didSet { if minimumSignificantDigits > maximumSignificantDigits { minimumSignificantDigits = maximumSignificantDigits } }
    }
    open var roundingMode: RoundingMode = .halfEven
    open var alwaysShowsDecimalSeparator: Bool = false
    /// Whether parsing takes a number with a fraction.
    open var allowsFloats: Bool = true
    /// Whether parsing takes text without the style's symbols, or with
    /// spaces around it.
    open var isLenient: Bool = false
    /// What a number is multiplied by before it is written, and divided by
    /// when it is read (100 for percents, unless set).
    open var multiplier: NSNumber? {
        get { storedMultiplier ?? (numberStyle == .percent ? 100 : nil) }
        set { storedMultiplier = newValue; overridden = true }
    }
    private var storedMultiplier: NSNumber?

    // MARK: Symbols (the locale's unless set)

    private var symbols: [SymbolKey: String] = [:]
    private var overridden = false

    private enum SymbolKey: Hashable {
        case decimal, grouping, currencyDecimal, currencyGrouping, currencyCode, currencySymbol,
             internationalCurrency, percent, perMill, minus, plus, exponent, nan, positiveInfinity,
             negativeInfinity, zero, nilSymbol, positivePrefix, positiveSuffix, negativePrefix, negativeSuffix
    }

    private func setSymbol(_ key: SymbolKey, _ value: String?) {
        symbols[key] = value
        // Only the code and the zero and nil symbols leave the locale's
        // style to format with.
        if ![.currencyCode, .zero, .nilSymbol].contains(key) { overridden = true }
    }

    open var decimalSeparator: String! {
        get { symbols[.decimal] ?? locale.decimalSeparator ?? "." }
        set { setSymbol(.decimal, newValue) }
    }
    open var groupingSeparator: String! {
        get { symbols[.grouping] ?? locale.groupingSeparator ?? "," }
        set { setSymbol(.grouping, newValue) }
    }
    open var currencyDecimalSeparator: String! {
        get { symbols[.currencyDecimal] ?? decimalSeparator }
        set { setSymbol(.currencyDecimal, newValue) }
    }
    open var currencyGroupingSeparator: String! {
        get { symbols[.currencyGrouping] ?? groupingSeparator }
        set { setSymbol(.currencyGrouping, newValue) }
    }
    /// The locale's currency ("USD" for the US) unless set.
    open var currencyCode: String! {
        get { symbols[.currencyCode] ?? Self.currency(of: locale) }
        set { setSymbol(.currencyCode, newValue) }
    }
    open var currencySymbol: String! {
        get { symbols[.currencySymbol] ?? Self.symbol(of: currencyCode, in: locale) }
        set { setSymbol(.currencySymbol, newValue) }
    }
    open var internationalCurrencySymbol: String! {
        get { symbols[.internationalCurrency] ?? currencyCode }
        set { setSymbol(.internationalCurrency, newValue) }
    }
    open var percentSymbol: String! {
        get { symbols[.percent] ?? "%" }
        set { setSymbol(.percent, newValue) }
    }
    open var perMillSymbol: String! {
        get { symbols[.perMill] ?? "‰" }
        set { setSymbol(.perMill, newValue) }
    }
    open var minusSign: String! {
        get { symbols[.minus] ?? "-" }
        set { setSymbol(.minus, newValue) }
    }
    open var plusSign: String! {
        get { symbols[.plus] ?? "+" }
        set { setSymbol(.plus, newValue) }
    }
    open var exponentSymbol: String! {
        get { symbols[.exponent] ?? "E" }
        set { setSymbol(.exponent, newValue) }
    }
    open var notANumberSymbol: String! {
        get { symbols[.nan] ?? "NaN" }
        set { setSymbol(.nan, newValue) }
    }
    open var positiveInfinitySymbol: String {
        get { symbols[.positiveInfinity] ?? "+∞" }
        set { setSymbol(.positiveInfinity, newValue) }
    }
    open var negativeInfinitySymbol: String {
        get { symbols[.negativeInfinity] ?? "-∞" }
        set { setSymbol(.negativeInfinity, newValue) }
    }
    /// What zero is written as, when set.
    open var zeroSymbol: String? {
        get { symbols[.zero] }
        set { setSymbol(.zero, newValue) }
    }
    /// What `string(for: nil)` gives ("" unless set).
    open var nilSymbol: String {
        get { symbols[.nilSymbol] ?? "" }
        set { setSymbol(.nilSymbol, newValue) }
    }

    /// The style's text before a number that isn't negative ("$" for
    /// currency), unless set.
    open var positivePrefix: String! {
        get { symbols[.positivePrefix] ?? affixes.positivePrefix }
        set { setSymbol(.positivePrefix, newValue) }
    }
    open var positiveSuffix: String! {
        get { symbols[.positiveSuffix] ?? affixes.positiveSuffix }
        set { setSymbol(.positiveSuffix, newValue) }
    }
    open var negativePrefix: String! {
        get { symbols[.negativePrefix] ?? affixes.negativePrefix }
        set { setSymbol(.negativePrefix, newValue) }
    }
    open var negativeSuffix: String! {
        get { symbols[.negativeSuffix] ?? affixes.negativeSuffix }
        set { setSymbol(.negativeSuffix, newValue) }
    }

    /// The style's affixes, en_US's.
    private var affixes: (positivePrefix: String, positiveSuffix: String, negativePrefix: String, negativeSuffix: String) {
        switch numberStyle {
        case .percent: return ("", percentSymbol, minusSign, percentSymbol)
        case .currency: return (currencySymbol, "", minusSign + currencySymbol, "")
        case .currencyAccounting: return (currencySymbol, "", "(" + currencySymbol, ")")
        case .currencyISOCode:
            return (internationalCurrencySymbol + "\u{00A0}", "", minusSign + internationalCurrencySymbol + "\u{00A0}", "")
        case .currencyPlural:
            let name = Self.pluralNames[currencyCode] ?? internationalCurrencySymbol ?? ""
            return ("", " " + name, minusSign, " " + name)
        default: return ("", "", minusSign, "")
        }
    }

    // MARK: Formatting

    open func string(from number: NSNumber) -> String? {
        let double = number.doubleValue
        if number.isFloatingStorage {
            if double.isNaN { return notANumberSymbol }
            if double.isInfinite { return double < 0 ? negativeInfinitySymbol : positiveInfinitySymbol }
        }
        if let zeroSymbol, double == 0 { return zeroSymbol }
        #if canImport(IsomerFoundationInternationalization)
        if let text = formatStyleString(number) { return text }
        #endif
        let value = DecimalDigits(number)
        switch numberStyle {
        case .spellOut: return Self.spellOut(value)
        case .ordinal:
            let rounded = value.rounded(fractionDigits: 0, .halfEven)
            return (rounded.negative ? minusSign : "") + body(rounded, grouping: true) + Self.ordinalSuffix(rounded)
        case .scientific: return scientific(value)
        default:
            var scaled = value
            if let multiplier {
                if let power = Self.powerOfTen(multiplier) { scaled.exponent += power }
                else { scaled = DecimalDigits(NSNumber(value: double * multiplier.doubleValue)) }
            }
            let rounded = usesSignificantDigits
                ? scaled.rounded(significantDigits: maximumSignificantDigits, roundingMode)
                : scaled.rounded(fractionDigits: maximumFractionDigits, roundingMode)
            let text = body(rounded, grouping: usesGroupingSeparator)
            return rounded.negative
                ? negativePrefix + text + negativeSuffix
                : positivePrefix + text + positiveSuffix
        }
    }

    /// A number's text (an NSNumber, any of Swift's integers or floating
    /// point numbers, or a Decimal); nil for anything else.
    open override func string(for obj: Any?) -> String? {
        guard let obj else { return nilSymbol }
        if let number = obj as? NSNumber { return string(from: number) }
        if let decimal = obj as? Decimal {
            if let number = Self.number(decimal.description) { return string(from: number) }
            return nil
        }
        switch obj {
        case let v as Int: return string(from: NSNumber(value: v))
        case let v as Int8: return string(from: NSNumber(value: v))
        case let v as Int16: return string(from: NSNumber(value: v))
        case let v as Int32: return string(from: NSNumber(value: v))
        case let v as Int64: return string(from: NSNumber(value: v))
        case let v as UInt: return string(from: NSNumber(value: v))
        case let v as UInt8: return string(from: NSNumber(value: v))
        case let v as UInt16: return string(from: NSNumber(value: v))
        case let v as UInt32: return string(from: NSNumber(value: v))
        case let v as UInt64: return string(from: NSNumber(value: v))
        case let v as Double: return string(from: NSNumber(value: v))
        case let v as Float: return string(from: NSNumber(value: v))
        case let v as Bool: return string(from: NSNumber(value: v))
        default: return nil
        }
    }

    open class func localizedString(from num: NSNumber, number nstyle: Style) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = nstyle
        return formatter.string(from: num) ?? ""
    }

    /// The digits grouped, with the decimal separator and the fraction.
    private func body(_ value: DecimalDigits, grouping: Bool) -> String {
        var (integer, fraction) = value.parts
        if usesSignificantDigits {
            // Zeros after the significant digits, up to the minimum.
            let integerDigits = integer.drop { $0 == "0" }.count
            let shown = integerDigits > 0 ? integerDigits + fraction.count : fraction.drop { $0 == "0" }.count
            if !value.digits.isEmpty, shown < minimumSignificantDigits {
                fraction += String(repeating: "0", count: minimumSignificantDigits - shown)
            }
        } else if fraction.count < minimumFractionDigits {
            fraction += String(repeating: "0", count: minimumFractionDigits - fraction.count)
        }
        if integer.count > maximumIntegerDigits { integer = String(integer.suffix(maximumIntegerDigits)) }
        if integer.count < minimumIntegerDigits {
            integer = String(repeating: "0", count: minimumIntegerDigits - integer.count) + integer
        }
        if integer.isEmpty && fraction.isEmpty { integer = "0" }
        let currency = isCurrency
        if grouping, groupingSize > 0, integer.count > groupingSize {
            let separator: String = currency ? currencyGroupingSeparator : groupingSeparator
            var groups: [Substring] = []
            var rest = Substring(integer)
            groups.append(rest.suffix(groupingSize)); rest = rest.dropLast(groupingSize)
            let size = secondaryGroupingSize > 0 ? secondaryGroupingSize : groupingSize
            while !rest.isEmpty { groups.append(rest.suffix(size)); rest = rest.dropLast(size) }
            integer = groups.reversed().joined(separator: separator)
        }
        if !fraction.isEmpty || alwaysShowsDecimalSeparator {
            return integer + (currency ? currencyDecimalSeparator : decimalSeparator) + fraction
        }
        return integer
    }

    private func scientific(_ value: DecimalDigits) -> String {
        guard !value.digits.isEmpty else { return "0" + exponentSymbol + "0" }
        let power = value.exponent - 1
        var mantissa = value
        mantissa.exponent = 1
        mantissa = usesSignificantDigits
            ? mantissa.rounded(significantDigits: maximumSignificantDigits, roundingMode)
            : mantissa.rounded(fractionDigits: maximumFractionDigits, roundingMode)
        // Rounding up to 10: one more power.
        let shift = mantissa.exponent - 1
        mantissa.exponent = 1
        let e = power + shift
        let (integer, fraction) = mantissa.parts
        let text = (integer.isEmpty ? "0" : integer) + (fraction.isEmpty ? "" : decimalSeparator + fraction)
        return (value.negative ? minusSign : "") + text + exponentSymbol + (e < 0 ? minusSign : "") + String(abs(e))
    }

    private static func powerOfTen(_ number: NSNumber) -> Int? {
        var v = number.doubleValue
        guard v > 0 else { return nil }
        var power = 0
        while v >= 10, v.truncatingRemainder(dividingBy: 10) == 0 { v /= 10; power += 1 }
        while v < 1 { v *= 10; power -= 1; if power < -20 { return nil } }
        return v == 1 ? power : nil
    }

    // MARK: Parsing

    /// The number the text says, in the style; nil when it says none (or,
    /// unless lenient, lacks the style's symbols or has more around it).
    open func number(from string: String) -> NSNumber? {
        #if canImport(IsomerFoundationInternationalization)
        if let style = parseStyle() {
            guard let decimal = try? style(string) else { return nil }
            return Self.number(decimal.description).flatMap { allowsFloats || $0.doubleValue == $0.doubleValue.rounded() ? $0 : nil }
        }
        #endif
        var text = Substring(string)
        if isLenient { text = text.drop(while: { $0.isWhitespace }); while text.last?.isWhitespace == true { text = text.dropLast() } }
        if let zeroSymbol, text == zeroSymbol { return 0 }
        if text == notANumberSymbol { return NSNumber(value: Double.nan) }
        if text == positiveInfinitySymbol || text == "∞" { return NSNumber(value: Double.infinity) }
        if text == negativeInfinitySymbol { return NSNumber(value: -Double.infinity) }
        if numberStyle == .spellOut { return nil }
        var negative = false
        var body: Substring?
        let (pp, ps, np, ns) = (positivePrefix ?? "", positiveSuffix ?? "", negativePrefix ?? "", negativeSuffix ?? "")
        if (!np.isEmpty || !ns.isEmpty), (np, ns) != (pp, ps), text.hasPrefix(np), text.hasSuffix(ns),
           text.count >= np.count + ns.count {
            body = text.dropFirst(np.count).dropLast(ns.count)
            negative = true
        } else if text.hasPrefix(pp), text.hasSuffix(ps), text.count >= pp.count + ps.count {
            body = text.dropFirst(pp.count).dropLast(ps.count)
            if body?.hasPrefix(minusSign) == true, !minusSign.isEmpty {
                body = body?.dropFirst(minusSign.count); negative = true
            }
        }
        if body == nil, isLenient {
            // Any of the symbols, anywhere around the digits.
            var rest = String(text)
            if rest.hasPrefix("("), rest.hasSuffix(")") { negative = true; rest = String(rest.dropFirst().dropLast()) }
            for symbol in [currencySymbol ?? "", internationalCurrencySymbol ?? "", percentSymbol ?? ""] where !symbol.isEmpty {
                rest = rest.replacingOccurrences(of: symbol, with: "")
            }
            rest = String(rest.filter { !$0.isWhitespace })
            if rest.hasPrefix(minusSign) { negative = true; rest = String(rest.dropFirst(minusSign.count)) }
            else if rest.hasPrefix(plusSign) { rest = String(rest.dropFirst(plusSign.count)) }
            body = Substring(rest)
        }
        guard var digits = body, !digits.isEmpty else { return nil }
        if numberStyle == .ordinal {
            for suffix in ["st", "nd", "rd", "th"] where digits.lowercased().hasSuffix(suffix) {
                digits = digits.dropLast(2); break
            }
        }
        // The digits, the decimal separator and an exponent, as Swift reads
        // them; grouping separators dropped.
        let currency = isCurrency
        let decimal = currency ? currencyDecimalSeparator ?? "." : decimalSeparator ?? "."
        let grouping = currency ? currencyGroupingSeparator ?? "," : groupingSeparator ?? ","
        var plain = ""
        var rest = digits
        var sawDecimal = false, sawExponent = false
        while let c = rest.first {
            if !decimal.isEmpty, rest.hasPrefix(decimal), !sawDecimal, !sawExponent {
                plain += "."; sawDecimal = true; rest = rest.dropFirst(decimal.count)
            } else if !grouping.isEmpty, rest.hasPrefix(grouping), !sawDecimal, !sawExponent, usesGroupingSeparator || isLenient {
                rest = rest.dropFirst(grouping.count)
            } else if grouping.allSatisfy(\.isWhitespace), c.isWhitespace, !sawDecimal {
                rest = rest.dropFirst()
            } else if c.isASCII, c.isNumber {
                plain.append(c); rest = rest.dropFirst()
            } else if !sawExponent, rest.hasPrefix(exponentSymbol ?? "E") || (isLenient && (c == "e" || c == "E")) {
                sawExponent = true
                rest = rest.dropFirst(rest.hasPrefix(exponentSymbol ?? "E") ? (exponentSymbol ?? "E").count : 1)
                plain += "e"
                if rest.hasPrefix(minusSign) { plain += "-"; rest = rest.dropFirst(minusSign.count) }
                else if rest.hasPrefix(plusSign) { rest = rest.dropFirst(plusSign.count) }
            } else {
                return nil
            }
        }
        guard plain.contains(where: \.isNumber) else { return nil }
        if !allowsFloats, sawDecimal || sawExponent {
            guard let d = Double(plain), d == d.rounded() else { return nil }
        }
        guard var number = Self.number((negative ? "-" : "") + plain) else { return nil }
        if let multiplier, multiplier.doubleValue != 1, multiplier.doubleValue != 0 {
            if let power = Self.powerOfTen(multiplier) {
                var shifted = DecimalDigits(number)
                shifted.exponent -= power
                number = Self.number(shifted.text) ?? number
            } else {
                number = NSNumber(value: number.doubleValue / multiplier.doubleValue)
            }
        }
        return number
    }

    /// An NSNumber for decimal text: an integer when the text is one that
    /// fits, a Double otherwise.
    static func number(_ text: String) -> NSNumber? {
        if !text.contains(where: { $0 == "." || $0 == "e" || $0 == "E" }), let integer = Int64(text) {
            return NSNumber(value: integer)
        }
        guard let double = Double(text), double.isFinite else { return nil }
        if double == double.rounded(), abs(double) < 9.0e15 { return NSNumber(value: Int64(double)) }
        return NSNumber(value: double)
    }

    // MARK: FoundationInternationalization

    #if canImport(IsomerFoundationInternationalization)
    private var usesFormatStyle: Bool {
        !overridden && roundingMode != .halfDown && groupingSize == 3 && secondaryGroupingSize == 0
            && [.decimal, .percent, .scientific, .currency, .currencyISOCode, .currencyPlural, .currencyAccounting]
                .contains(numberStyle)
    }

    private var rule: FloatingPointRoundingRule {
        switch roundingMode {
        case .ceiling: .up
        case .floor: .down
        case .down: .towardZero
        case .up: .awayFromZero
        case .halfEven, .halfDown: .toNearestOrEven
        case .halfUp: .toNearestOrAwayFromZero
        }
    }

    private var precision: NumberFormatStyleConfiguration.Precision? {
        if usesSignificantDigits { return .significantDigits(minimumSignificantDigits...maximumSignificantDigits) }
        if numberStyle == .scientific && digits.isEmpty { return nil }
        if isCurrency && digits.isEmpty { return nil }
        let fraction = minimumFractionDigits...max(minimumFractionDigits, maximumFractionDigits)
        if maximumIntegerDigits >= 1000 {
            return .integerAndFractionLength(integerLimits: minimumIntegerDigits..., fractionLimits: fraction)
        }
        return .integerAndFractionLength(integerLimits: minimumIntegerDigits...maximumIntegerDigits, fractionLimits: fraction)
    }

    private var separator: NumberFormatStyleConfiguration.DecimalSeparatorDisplayStrategy {
        alwaysShowsDecimalSeparator ? .always : .automatic
    }

    private var grouping: NumberFormatStyleConfiguration.Grouping { usesGroupingSeparator ? .automatic : .never }

    private func formatStyleString(_ number: NSNumber) -> String? {
        guard usesFormatStyle, let value = Decimal(string: DecimalDigits(number).text) else { return nil }
        let locale: Locale = self.locale
        switch numberStyle {
        case .percent:
            var style = Decimal.FormatStyle.Percent(locale: locale).grouping(grouping).rounded(rule: rule)
                .decimalSeparator(strategy: separator)
            if let precision { style = style.precision(precision) }
            return style.format(value)
        case .currency, .currencyISOCode, .currencyPlural, .currencyAccounting:
            var style = Decimal.FormatStyle.Currency(code: currencyCode, locale: locale).grouping(grouping)
                .rounded(rule: rule).decimalSeparator(strategy: separator)
            switch numberStyle {
            case .currencyISOCode: style = style.presentation(.isoCode)
            case .currencyPlural: style = style.presentation(.fullName)
            case .currencyAccounting: style = style.sign(strategy: .accounting)
            default: break
            }
            if let precision { style = style.precision(precision) }
            return style.format(value)
        default:
            var style = Decimal.FormatStyle(locale: locale).grouping(grouping).rounded(rule: rule)
                .decimalSeparator(strategy: separator)
            if numberStyle == .scientific { style = style.notation(.scientific) }
            if let precision { style = style.precision(precision) }
            return style.format(value)
        }
    }

    /// The format style's parser, for a formatter that formats with one: all
    /// of the text, strictly, unless the formatter is lenient.
    private func parseStyle() -> ((String) throws -> Decimal?)? {
        guard usesFormatStyle else { return nil }
        let locale: Locale = self.locale
        switch numberStyle {
        case .percent:
            return parser(Decimal.FormatStyle.Percent(locale: locale))
        case .currency, .currencyISOCode, .currencyPlural, .currencyAccounting:
            var style = Decimal.FormatStyle.Currency(code: currencyCode, locale: locale)
            switch numberStyle {
            case .currencyISOCode: style = style.presentation(.isoCode)
            case .currencyPlural: style = style.presentation(.fullName)
            case .currencyAccounting: style = style.sign(strategy: .accounting)
            default: break
            }
            return parser(style)
        default:
            var style = Decimal.FormatStyle(locale: locale)
            if numberStyle == .scientific { style = style.notation(.scientific) }
            return parser(style)
        }
    }

    private func parser<Style: ParseableFormatStyle & CustomConsumingRegexComponent>(_ style: Style)
        -> (String) throws -> Decimal? where Style.Strategy == Decimal.ParseStrategy<Style>, Style.RegexOutput == Decimal {
        if isLenient {
            return { text in
                let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                return try style.parseStrategy.parse(trimmed)
            }
        }
        return { text in
            guard let (end, value) = try style.consuming(text, startingAt: text.startIndex,
                                                         in: text.startIndex..<text.endIndex),
                  end == text.endIndex else { return nil }
            return value
        }
    }
    #endif

    // MARK: Currencies

    /// The fraction digits of the formatter's currency (two but for those
    /// without minor units).
    private var currencyFractionDigits: Int {
        ["JPY", "KRW", "VND", "CLP", "ISK", "UGX", "PYG", "XAF", "XOF", "XPF", "RWF", "KMF", "GNF", "DJF", "BIF",
         "VUV"].contains(currencyCode ?? "") ? 0
            : ["BHD", "KWD", "OMR", "JOD", "IQD", "LYD", "TND"].contains(currencyCode ?? "") ? 3 : 2
    }

    /// The locale's currency: its own where FoundationInternationalization
    /// knows it, else its region's (or US dollars).
    static func currency(of locale: Locale) -> String {
        #if canImport(IsomerFoundationInternationalization)
        if let code = locale.currency?.identifier { return code }
        #endif
        let parts = locale.identifier.split(whereSeparator: { $0 == "_" || $0 == "-" || $0 == "@" })
        let region = parts.dropFirst().first(where: { $0.count == 2 && $0.allSatisfy(\.isUppercase) }).map(String.init)
        guard let region else { return "USD" }
        let euro: Set<String> = ["AT", "BE", "CY", "DE", "EE", "ES", "FI", "FR", "GR", "HR", "IE", "IT", "LT", "LU",
                                 "LV", "MT", "NL", "PT", "SI", "SK"]
        if euro.contains(region) { return "EUR" }
        let currencies = ["US": "USD", "GB": "GBP", "JP": "JPY", "CA": "CAD", "AU": "AUD", "NZ": "NZD", "CH": "CHF",
                          "CN": "CNY", "IN": "INR", "KR": "KRW", "BR": "BRL", "MX": "MXN", "SE": "SEK", "NO": "NOK",
                          "DK": "DKK", "PL": "PLN", "RU": "RUB", "TR": "TRY", "ZA": "ZAR", "SG": "SGD", "HK": "HKD",
                          "IL": "ILS", "AE": "AED", "SA": "SAR", "TW": "TWD", "TH": "THB", "ID": "IDR", "CZ": "CZK"]
        return currencies[region] ?? "USD"
    }

    /// A currency's symbol in the locale: FoundationInternationalization's
    /// for the locale's own currency, else as en_US writes it ("$", "€",
    /// "£", "¥", "CA$"), else its code.
    static func symbol(of code: String, in locale: Locale) -> String {
        #if canImport(IsomerFoundationInternationalization)
        if locale.currency?.identifier == code, let symbol = locale.currencySymbol { return symbol }
        #endif
        let symbols = ["USD": "$", "EUR": "€", "GBP": "£", "JPY": "¥", "INR": "₹", "KRW": "₩", "CNY": "CN¥",
                       "CAD": "CA$", "AUD": "A$", "NZD": "NZ$", "HKD": "HK$", "MXN": "MX$", "BRL": "R$", "ILS": "₪",
                       "TWD": "NT$", "VND": "₫", "XAF": "FCFA", "XOF": "F\u{202F}CFA", "PHP": "₱"]
        return symbols[code] ?? code
    }

    /// Some currencies' plural names in English (others go by their code).
    static let pluralNames = ["USD": "US dollars", "EUR": "euros", "GBP": "British pounds", "JPY": "Japanese yen",
                              "CAD": "Canadian dollars", "AUD": "Australian dollars", "CHF": "Swiss francs",
                              "CNY": "Chinese yuan", "INR": "Indian rupees", "MXN": "Mexican pesos"]

    // MARK: English words

    static func ordinalSuffix(_ value: DecimalDigits) -> String {
        let integer = value.parts.integer
        let lastTwo = Int(integer.suffix(2)) ?? 0
        if (11...13).contains(lastTwo) { return "th" }
        switch lastTwo % 10 {
        case 1: return "st"
        case 2: return "nd"
        case 3: return "rd"
        default: return "th"
        }
    }

    static func spellOut(_ value: DecimalDigits) -> String {
        let (integer, fraction) = value.parts
        var words = (value.negative ? "minus " : "") + spell(integer.isEmpty ? "0" : integer)
        if !fraction.isEmpty {
            let digitNames = ["zero", "one", "two", "three", "four", "five", "six", "seven", "eight", "nine"]
            words += " point " + fraction.compactMap { $0.wholeNumberValue.map { digitNames[$0] } }.joined(separator: " ")
        }
        return words
    }

    /// An integer's English words, from its digits ("one thousand two
    /// hundred thirty-four").
    private static func spell(_ digits: String) -> String {
        let ones = ["zero", "one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten", "eleven",
                    "twelve", "thirteen", "fourteen", "fifteen", "sixteen", "seventeen", "eighteen", "nineteen"]
        let tens = ["", "", "twenty", "thirty", "forty", "fifty", "sixty", "seventy", "eighty", "ninety"]
        let scales = ["", "thousand", "million", "billion", "trillion", "quadrillion", "quintillion", "sextillion"]
        func below1000(_ n: Int) -> String {
            var parts: [String] = []
            if n >= 100 { parts.append(ones[n / 100] + " hundred") }
            let rest = n % 100
            if rest >= 20 { parts.append(tens[rest / 10] + (rest % 10 == 0 ? "" : "-" + ones[rest % 10])) }
            else if rest > 0 { parts.append(ones[rest]) }
            return parts.joined(separator: " ")
        }
        var groups: [Int] = []
        var rest = Substring(digits.drop { $0 == "0" })
        if rest.isEmpty { return "zero" }
        while !rest.isEmpty { groups.append(Int(rest.suffix(3)) ?? 0); rest = rest.dropLast(3) }
        guard groups.count <= scales.count else { return digits }
        var parts: [String] = []
        for (index, group) in groups.enumerated().reversed() where group != 0 {
            parts.append(below1000(group) + (scales[index].isEmpty ? "" : " " + scales[index]))
        }
        return parts.joined(separator: " ")
    }
}

/// A number as decimal digits: 0.d₁d₂…dₙ × 10^exponent, with its sign, so
/// that it rounds as written (a Double by its shortest text).
struct DecimalDigits {
    var negative: Bool
    var digits: [UInt8]
    var exponent: Int

    init(negative: Bool, digits: [UInt8], exponent: Int) {
        self.negative = negative
        self.digits = digits
        self.exponent = exponent
        normalize()
    }

    init(_ number: NSNumber) {
        switch number.storage {
        case .signed(let v): self.init(negative: v < 0, magnitude: v.magnitude)
        case .unsigned(let v): self.init(negative: false, magnitude: v)
        case .boolean(let v): self.init(negative: false, magnitude: v ? 1 : 0)
        case .floating(let v): self.init(v)
        }
    }

    init(negative: Bool, magnitude: UInt64) {
        let text = String(magnitude)
        self.init(negative: negative, digits: text.compactMap { $0.wholeNumberValue.map(UInt8.init) }, exponent: text.count)
    }

    init(_ value: Double) {
        // Swift's shortest text that reads back as the value: "0.1",
        // "1e-05", "1.2345e+20".
        let text = "\(value.magnitude)"
        let parts = text.split(separator: "e", maxSplits: 1)
        var digits: [UInt8] = []
        var point: Int?
        for c in parts[0] {
            if c == "." { point = digits.count } else if let d = c.wholeNumberValue { digits.append(UInt8(d)) }
        }
        let shift = parts.count > 1 ? Int(parts[1]) ?? 0 : 0
        self.init(negative: value.sign == .minus && value != 0, digits: digits, exponent: (point ?? digits.count) + shift)
    }

    private mutating func normalize() {
        while let first = digits.first, first == 0 { digits.removeFirst(); exponent -= 1 }
        while let last = digits.last, last == 0 { digits.removeLast() }
        if digits.isEmpty { exponent = 0 }
    }

    /// The integer's digits (none for zero) and the fraction's.
    var parts: (integer: String, fraction: String) {
        func text(_ ds: ArraySlice<UInt8>) -> String { String(ds.map { Character(String($0)) }) }
        if digits.isEmpty { return ("", "") }
        if exponent <= 0 {
            return ("", String(repeating: "0", count: -exponent) + text(digits[...]))
        }
        if exponent >= digits.count {
            return (text(digits[...]) + String(repeating: "0", count: exponent - digits.count), "")
        }
        return (text(digits[..<exponent]), text(digits[exponent...]))
    }

    /// The number as text Swift and Decimal read ("-1234.5").
    var text: String {
        let (integer, fraction) = parts
        return (negative ? "-" : "") + (integer.isEmpty ? "0" : integer) + (fraction.isEmpty ? "" : "." + fraction)
    }

    func rounded(fractionDigits: Int, _ mode: NumberFormatter.RoundingMode) -> DecimalDigits {
        rounded(keeping: exponent + fractionDigits, mode)
    }

    func rounded(significantDigits: Int, _ mode: NumberFormatter.RoundingMode) -> DecimalDigits {
        rounded(keeping: max(1, significantDigits), mode)
    }

    /// The first `keep` digits, rounded by what follows them.
    private func rounded(keeping keep: Int, _ mode: NumberFormatter.RoundingMode) -> DecimalDigits {
        if keep >= digits.count { return self }
        // The first digit dropped, and whether any after it isn't zero.
        let first: UInt8 = keep >= 0 ? digits[keep] : 0
        let restNonZero = keep >= 0 ? digits[(keep + 1)...].contains { $0 != 0 } : true
        let dropped = first != 0 || restNonZero
        let lastKept: UInt8 = keep > 0 ? digits[keep - 1] : 0
        let up: Bool
        switch mode {
        case .ceiling: up = !negative && dropped
        case .floor: up = negative && dropped
        case .down: up = false
        case .up: up = dropped
        case .halfUp: up = first >= 5
        case .halfDown: up = first > 5 || (first == 5 && restNonZero)
        case .halfEven: up = first > 5 || (first == 5 && (restNonZero || lastKept % 2 == 1))
        }
        var kept = keep > 0 ? Array(digits[..<keep]) : []
        var exponent = self.exponent
        if up {
            if keep <= 0 {
                // One unit at the last kept place, above every digit.
                kept = [1]
                exponent = exponent - keep + 1
            } else {
                var i = kept.count - 1
                while i >= 0 {
                    if kept[i] == 9 { kept[i] = 0; i -= 1 } else { kept[i] += 1; break }
                }
                if i < 0 { kept.insert(1, at: 0); exponent += 1 }
            }
        }
        var result = DecimalDigits(negative: negative, digits: kept, exponent: exponent)
        // A negative number that rounds to zero keeps its sign ("-0"), as
        // ICU writes it.
        result.negative = negative
        return result
    }
}
