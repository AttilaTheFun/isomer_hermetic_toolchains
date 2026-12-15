// Formatter: what Apple's formatters share (DateFormatter, NumberFormatter,
// ISO8601DateFormatter, RelativeDateTimeFormatter), so that code which holds
// one as a `Formatter`, or subclasses it, builds. A Swift class, as Isomer's
// other Foundation classes are (Apple's is an NSObject): no NSCopying or
// NSCoding, and no getObjectValue(_:for:errorDescription:), whose
// autoreleasing pointers have no meaning without the Objective-C runtime.

import FoundationEssentials

open class Formatter: @unchecked Sendable {
    /// Where the formatted text stands, which some languages capitalize by.
    public enum Context: Int, Sendable {
        case unknown = 0
        case dynamic = 1
        case standalone = 2
        case listItem = 3
        case beginningOfSentence = 4
        case middleOfSentence = 5
    }

    /// How long a unit's name is (the measurement formatters').
    public enum UnitStyle: Int, Sendable {
        case short = 1
        case medium = 2
        case long = 3
    }

    public init() {}

    /// The object as text; nil for anything the formatter doesn't format
    /// (all of them, here: each subclass says what it takes).
    open func string(for obj: Any?) -> String? { nil }

    /// The text to edit the object as: by default, what `string(for:)` gives.
    open func editingString(for obj: Any) -> String? { string(for: obj) }
}
