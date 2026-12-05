// An asynchronous sequence of bytes read as UTF-8 text, as Apple's
// Foundation reads one: by line (`lines`), by Unicode scalar
// (`unicodeScalars`) or by character (`characters`). What
// `URLSession.AsyncBytes` is read with, and any other sequence of bytes.

import FoundationEssentials

extension AsyncSequence where Element == UInt8 {
    /// The bytes as lines of UTF-8 text.
    public var lines: AsyncLineSequence<Self> { AsyncLineSequence(self) }

    /// The bytes as UTF-8 text, a Unicode scalar at a time.
    public var unicodeScalars: AsyncUnicodeScalarSequence<Self> { AsyncUnicodeScalarSequence(self) }

    /// The bytes as UTF-8 text, a character at a time.
    public var characters: AsyncCharacterSequence<Self> { AsyncCharacterSequence(self) }
}

/// Lines of UTF-8 text, as they arrive. A line ends at a line feed, a
/// carriage return, both together (CR LF), NEL (U+0085), or a line or
/// paragraph separator (U+2028, U+2029); the line comes without its end.
/// As Apple's does, it skips empty lines: two line ends in a row give one
/// line, not an empty one between them. The last line needs no end.
public struct AsyncLineSequence<Base: AsyncSequence>: AsyncSequence where Base.Element == UInt8 {
    public typealias Element = String

    let base: Base

    public init(_ base: Base) { self.base = base }

    public struct AsyncIterator: AsyncIteratorProtocol {
        var bytes: Base.AsyncIterator
        var line: [UInt8] = []
        /// A byte read past a carriage return that wasn't its line feed.
        var pending: UInt8?
        var ended = false

        public mutating func next() async throws -> String? {
            while !ended {
                let byte: UInt8
                if let pending {
                    byte = pending
                    self.pending = nil
                } else if let next = try await bytes.next() {
                    byte = next
                } else {
                    ended = true
                    break
                }
                switch byte {
                case 0x0A:
                    if let line = take() { return line }
                case 0x0D:
                    // CR LF is one end: the LF that follows is part of it.
                    if let next = try await bytes.next() {
                        if next != 0x0A { pending = next }
                    } else {
                        ended = true
                    }
                    if let line = take() { return line }
                case 0x85 where line.last == 0xC2:
                    line.removeLast()
                    if let line = take() { return line }
                case 0xA8 where line.suffix(2).elementsEqual([0xE2, 0x80]), 0xA9 where line.suffix(2).elementsEqual([0xE2, 0x80]):
                    line.removeLast(2)
                    if let line = take() { return line }
                default:
                    line.append(byte)
                }
            }
            return take()
        }

        /// The line read so far, if it isn't empty; the next begins.
        private mutating func take() -> String? {
            guard !line.isEmpty else { return nil }
            defer { line.removeAll(keepingCapacity: true) }
            return String(decoding: line, as: UTF8.self)
        }
    }

    public func makeAsyncIterator() -> AsyncIterator {
        AsyncIterator(bytes: base.makeAsyncIterator())
    }
}

/// UTF-8 text a Unicode scalar at a time, as it arrives; a byte that isn't
/// valid UTF-8 there reads as U+FFFD.
public struct AsyncUnicodeScalarSequence<Base: AsyncSequence>: AsyncSequence where Base.Element == UInt8 {
    public typealias Element = Unicode.Scalar

    let base: Base

    public init(_ base: Base) { self.base = base }

    public struct AsyncIterator: AsyncIteratorProtocol {
        var bytes: Base.AsyncIterator
        /// A byte read that begins the next scalar (after an incomplete one).
        var pending: UInt8?
        private static var replacement: Unicode.Scalar { "\u{FFFD}" }

        public mutating func next() async throws -> Unicode.Scalar? {
            let lead: UInt8
            if let pending {
                lead = pending
                self.pending = nil
            } else if let next = try await bytes.next() {
                lead = next
            } else {
                return nil
            }
            let count: Int
            var value: UInt32
            switch lead {
            case 0x00...0x7F: return Unicode.Scalar(lead)
            case 0xC2...0xDF: (count, value) = (1, UInt32(lead & 0x1F))
            case 0xE0...0xEF: (count, value) = (2, UInt32(lead & 0x0F))
            case 0xF0...0xF4: (count, value) = (3, UInt32(lead & 0x07))
            default: return Self.replacement
            }
            for _ in 0..<count {
                guard let byte = try await bytes.next() else { return Self.replacement }
                guard byte & 0xC0 == 0x80 else {
                    pending = byte
                    return Self.replacement
                }
                value = value << 6 | UInt32(byte & 0x3F)
            }
            // Overlong forms, surrogates and values past U+10FFFF aren't scalars.
            let smallest: UInt32 = count == 1 ? 0x80 : count == 2 ? 0x800 : 0x10000
            guard value >= smallest, let scalar = Unicode.Scalar(value) else { return Self.replacement }
            return scalar
        }
    }

    public func makeAsyncIterator() -> AsyncIterator {
        AsyncIterator(bytes: base.makeAsyncIterator())
    }
}

/// UTF-8 text a character (an extended grapheme cluster) at a time, as it
/// arrives: a character is given once the scalar after it, or the end,
/// shows it is whole.
public struct AsyncCharacterSequence<Base: AsyncSequence>: AsyncSequence where Base.Element == UInt8 {
    public typealias Element = Character

    let base: Base

    public init(_ base: Base) { self.base = base }

    public struct AsyncIterator: AsyncIteratorProtocol {
        var scalars: AsyncUnicodeScalarSequence<Base>.AsyncIterator
        /// The character being read: its scalars so far.
        var current = String.UnicodeScalarView()

        public mutating func next() async throws -> Character? {
            while let scalar = try await scalars.next() {
                current.append(scalar)
                let text = String(current)
                if text.count > 1 {
                    let first = text[text.startIndex]
                    current = String(text[text.index(after: text.startIndex)...]).unicodeScalars
                    return first
                }
            }
            guard !current.isEmpty else { return nil }
            defer { current = String.UnicodeScalarView() }
            return Character(String(current))
        }
    }

    public func makeAsyncIterator() -> AsyncIterator {
        AsyncIterator(scalars: AsyncUnicodeScalarSequence(base).makeAsyncIterator())
    }
}
