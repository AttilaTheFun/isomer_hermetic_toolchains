// NumberFormatter, in every SDK: en_US's conventions without
// FoundationInternationalization, the locale's (its Decimal.FormatStyle)
// with it; the same digits, rounding and grouping in both.

import Foundation
import Testing

func numbers(_ style: NumberFormatter.Style, _ locale: String = "en_US") -> NumberFormatter {
    let formatter = NumberFormatter()
    formatter.locale = Locale(identifier: locale)
    formatter.numberStyle = style
    return formatter
}

@Suite struct NumberFormatterTests {
    @Test(arguments: [
        (NumberFormatter.Style.none, 1234.5, "1234"),
        (.none, 2.5, "2"),
        (.none, 3.5, "4"),
        (.none, -7, "-7"),
        (.decimal, 1_234_567.891, "1,234,567.891"),
        (.decimal, 1234.5678, "1,234.568"),
        (.decimal, -1234.5, "-1,234.5"),
        (.decimal, 0.5, "0.5"),
        (.decimal, 0.1 + 0.2, "0.3"),
        (.decimal, 0, "0"),
        (.percent, 0.256, "26%"),
        (.percent, 0, "0%"),
        (.percent, -0.5, "-50%"),
        (.currency, 1234.5, "$1,234.50"),
        (.currency, -5, "-$5.00"),
        (.currency, 0.005, "$0.00"),
        (.currencyAccounting, -1234.5, "($1,234.50)"),
        (.scientific, 12345, "1.2345E4"),
        (.ordinal, 1, "1st"),
        (.ordinal, 22, "22nd"),
        (.ordinal, 103, "103rd"),
        (.ordinal, 13, "13th"),
        (.ordinal, 1001, "1,001st"),
        (.spellOut, 1234, "one thousand two hundred thirty-four"),
        (.spellOut, -2.5, "minus two point five"),
        (.spellOut, 0, "zero"),
    ])
    func formats(_ style: NumberFormatter.Style, _ value: Double, _ expected: String) {
        #expect(numbers(style).string(from: NSNumber(value: value)) == expected)
    }

    @Test func formatsIntegersExactly() {
        #expect(numbers(.decimal).string(from: NSNumber(value: Int64.max)) == "9,223,372,036,854,775,807")
        #expect(numbers(.decimal).string(from: NSNumber(value: Int64.min)) == "-9,223,372,036,854,775,808")
        #expect(numbers(.none).string(from: NSNumber(value: UInt64.max)) == "18446744073709551615")
    }

    @Test func digits() {
        let formatter = numbers(.decimal)
        formatter.minimumFractionDigits = 2
        #expect(formatter.string(from: 1) == "1.00")
        #expect(formatter.maximumFractionDigits == 3)
        formatter.maximumFractionDigits = 1
        #expect(formatter.minimumFractionDigits == 1)
        #expect(formatter.string(from: 1.25) == "1.2")
        formatter.minimumIntegerDigits = 3
        #expect(formatter.string(from: 5) == "005.0")
        formatter.usesGroupingSeparator = false
        formatter.minimumIntegerDigits = 1
        #expect(formatter.string(from: 1_234_567) == "1234567.0")
        // A style puts its own back.
        formatter.numberStyle = .decimal
        #expect(formatter.minimumFractionDigits == 0)
        #expect(formatter.maximumFractionDigits == 3)
        #expect(formatter.usesGroupingSeparator)
    }

    @Test func percentDigits() {
        let formatter = numbers(.percent)
        formatter.maximumFractionDigits = 1
        #expect(formatter.string(from: 0.256) == "25.6%")
    }

    @Test func significantDigits() {
        let formatter = numbers(.decimal)
        formatter.usesSignificantDigits = true
        formatter.maximumSignificantDigits = 3
        #expect(formatter.string(from: 1234.5) == "1,230")
        #expect(formatter.string(from: 0.0012345) == "0.00123")
        formatter.minimumSignificantDigits = 3
        #expect(formatter.string(from: 1.5) == "1.50")
    }

    @Test(arguments: [
        (NumberFormatter.RoundingMode.halfEven, 1.225, "1.22"),
        (.halfEven, 1.235, "1.24"),
        (.halfUp, 1.225, "1.23"),
        (.halfDown, 1.225, "1.22"),
        (.halfDown, 1.2251, "1.23"),
        (.down, 1.239, "1.23"),
        (.down, -1.239, "-1.23"),
        (.up, 1.231, "1.24"),
        (.ceiling, -1.239, "-1.23"),
        (.floor, -1.231, "-1.24"),
        (.floor, 1.239, "1.23"),
    ])
    func rounding(_ mode: NumberFormatter.RoundingMode, _ value: Double, _ expected: String) {
        let formatter = numbers(.decimal)
        formatter.maximumFractionDigits = 2
        formatter.roundingMode = mode
        #expect(formatter.string(from: NSNumber(value: value)) == expected)
    }

    @Test func currencies() {
        let formatter = numbers(.currency)
        formatter.currencyCode = "EUR"
        #expect(formatter.string(from: 1234.5) == "€1,234.50")
        formatter.currencyCode = "JPY"
        #expect(formatter.minimumFractionDigits == 0)
        #expect(formatter.string(from: 1234.5) == "¥1,234")
        let iso = numbers(.currencyISOCode)
        iso.currencyCode = "USD"
        #expect(iso.string(from: 1234.5) == "USD\u{00A0}1,234.50")
        let plural = numbers(.currencyPlural)
        plural.currencyCode = "USD"
        #expect(plural.string(from: 1234.5) == "1,234.50 US dollars")
    }

    @Test func symbolsSet() {
        let formatter = numbers(.decimal)
        formatter.decimalSeparator = ","
        formatter.groupingSeparator = "."
        #expect(formatter.string(from: 1234.5) == "1.234,5")
        #expect(formatter.number(from: "1.234,5")?.doubleValue == 1234.5)
        let currency = numbers(.currency)
        currency.currencySymbol = "US$"
        #expect(currency.string(from: 2) == "US$2.00")
        let affixes = numbers(.decimal)
        affixes.positivePrefix = "+"
        affixes.negativePrefix = "−"
        affixes.positiveSuffix = " pts"
        affixes.negativeSuffix = " pts"
        #expect(affixes.string(from: 3) == "+3 pts")
        #expect(affixes.string(from: -3) == "−3 pts")
        #expect(affixes.number(from: "−3 pts")?.doubleValue == -3)
        let zero = numbers(.decimal)
        zero.zeroSymbol = "nil"
        #expect(zero.string(from: 0) == "nil")
        #expect(zero.string(from: NSNumber(value: Double.nan)) == "NaN")
        #expect(zero.string(from: NSNumber(value: -Double.infinity)) == "-∞")
    }

    @Test func multiplier() {
        let formatter = numbers(.decimal)
        formatter.multiplier = 1000
        #expect(formatter.string(from: 1.5) == "1,500")
        #expect(formatter.number(from: "1,500")?.doubleValue == 1.5)
    }

    @Test(arguments: [
        (NumberFormatter.Style.decimal, "1,234.5", 1234.5 as Double?),
        (.decimal, "1234", 1234),
        (.decimal, "-1,234.5", -1234.5),
        (.decimal, "0.25", 0.25),
        (.decimal, "abc", nil),
        (.decimal, "12abc", nil),
        (.decimal, "", nil),
        (.percent, "50%", 0.5),
        (.percent, "-12.5%", -0.125),
        (.currency, "$1,234.50", 1234.5),
        (.currency, "-$5.00", -5),
        (.none, "42", 42),
        (.scientific, "1.2345E4", 12345),
    ])
    func parses(_ style: NumberFormatter.Style, _ text: String, _ expected: Double?) {
        #expect(numbers(style).number(from: text)?.doubleValue == expected)
    }

    @Test func parsesIntegersAsIntegers() throws {
        let number = try #require(numbers(.decimal).number(from: "1,234"))
        #expect(number as? Int == 1234)
        let fraction = try #require(numbers(.decimal).number(from: "1.5"))
        #expect(fraction as? Double == 1.5)
    }

    @Test func parsingWithoutFloats() {
        let formatter = numbers(.decimal)
        formatter.allowsFloats = false
        #expect(formatter.number(from: "1.5")?.doubleValue == nil)
        #expect(formatter.number(from: "15")?.doubleValue == 15)
    }

    @Test func parsingTheStylesSymbols() {
        // Without its symbols a currency or a percent is no number, unless
        // the formatter is lenient.
        if !internationalized {
            #expect(numbers(.currency).number(from: "1234")?.doubleValue == nil)
            #expect(numbers(.percent).number(from: "50")?.doubleValue == nil)
        }
        let lenient = numbers(.currency)
        lenient.isLenient = true
        #expect(lenient.number(from: "$1,234.50")?.doubleValue == 1234.5)
        #expect(lenient.number(from: " 1,234.50 ")?.doubleValue == 1234.5)
    }

    @Test func formatsAnyNumber() {
        let formatter: Formatter = numbers(.decimal)
        #expect(formatter.string(for: 1234) == "1,234")
        #expect(formatter.string(for: 1234.5 as Float) == "1,234.5")
        #expect(formatter.string(for: UInt8(7)) == "7")
        #expect(formatter.string(for: Decimal(string: "0.125")) == "0.125")
        #expect(formatter.string(for: NSNumber(value: 3)) == "3")
        #expect(formatter.string(for: "3") == nil)
    }

    @Test func locales() {
        let german = numbers(.decimal, "de_DE")
        let euros = numbers(.currency, "de_DE")
        let japanese = numbers(.currency, "ja_JP")
        if internationalized {
            #expect(german.string(from: 1234.5) == "1.234,5")
            #expect(german.number(from: "1.234,5")?.doubleValue == 1234.5)
            #expect(german.decimalSeparator == ",")
            #expect(euros.currencyCode == "EUR")
            #expect(euros.string(from: 1234.5) == "1.234,50\u{00A0}€")
            #expect(euros.number(from: "1.234,50\u{00A0}€")?.doubleValue == 1234.5)
            // (The yen sign, and the space before a French percent sign, are
            // the ICU data's: half or full width, no-break or narrow.)
            #expect(["¥1,234", "￥1,234"].contains(japanese.string(from: 1234)))
            #expect(["50\u{00A0}%", "50\u{202F}%"].contains(numbers(.percent, "fr_FR").string(from: 0.5)))
        } else {
            // Every locale is en_001: en_US's conventions, in US dollars.
            #expect(german.string(from: 1234.5) == "1,234.5")
            #expect(euros.currencyCode == "USD")
            #expect(euros.string(from: 1234.5) == "$1,234.50")
        }
    }

    @Test func localizedString() {
        #expect(NumberFormatter.localizedString(from: 42, number: .none) == "42")
        #expect(NumberFormatter.localizedString(from: 3, number: .ordinal) == "3rd")
    }
}
