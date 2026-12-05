// Dispatch on WASI, where there is no libdispatch: Apple's API, a strict
// subset of it, over the one event loop the host drives Swift Concurrency
// with (in a browser, Isomer's host executor on the page's event loop).
//
// - A queue is a FIFO of work items. Its items run one at a time, each as a
//   main-actor job, in the order they were added; `main`, a serial queue and
//   a `global()` one differ only in name, as every job runs on the one loop
//   (on the threads SDK, the main thread's).
// - `asyncAfter` waits with `Task.sleep`, so a delay is the host's timer.
// - `sync` runs the work at once on the calling thread, and stops the
//   program on a queue already running an item (Apple's deadlock trap).
// - Nothing here blocks: there is no other thread to wake the one waiting.
//   A `DispatchGroup` or `DispatchSemaphore` wait with a timeout returns
//   `.timedOut` when it would have to wait; one without a timeout that would
//   have to wait stops the program with a message saying so.
//
// Not here: DispatchSource, DispatchIO, DispatchData, dispatchMain() (the
// host runs the loop; nothing can park the one thread), target queues,
// barriers (a barrier item runs as any other: items already run one at a
// time) and work-item QoS (recorded, not acted on).

import Synchronization

// MARK: - Time

/// A point in time, by the system's uptime clock, in nanoseconds.
public struct DispatchTime: Comparable, Hashable, Sendable {
    public let uptimeNanoseconds: UInt64

    public init(uptimeNanoseconds: UInt64) { self.uptimeNanoseconds = uptimeNanoseconds }

    public static func now() -> DispatchTime {
        let instant = ContinuousClock.now - _start
        let (seconds, attoseconds) = instant.components
        return DispatchTime(uptimeNanoseconds: UInt64(max(seconds, 0)) * 1_000_000_000 + UInt64(max(attoseconds, 0) / 1_000_000_000))
    }

    public static let distantFuture = DispatchTime(uptimeNanoseconds: .max)

    public static func < (a: DispatchTime, b: DispatchTime) -> Bool { a.uptimeNanoseconds < b.uptimeNanoseconds }

    public static func + (time: DispatchTime, interval: DispatchTimeInterval) -> DispatchTime {
        guard let nanoseconds = interval.nanoseconds else { return .distantFuture }
        return DispatchTime(uptimeNanoseconds: time.uptimeNanoseconds.addingClamped(nanoseconds))
    }

    public static func + (time: DispatchTime, seconds: Double) -> DispatchTime {
        time + .nanoseconds(Int((seconds * 1_000_000_000).rounded()))
    }

    public static func - (time: DispatchTime, interval: DispatchTimeInterval) -> DispatchTime {
        guard let nanoseconds = interval.nanoseconds else { return DispatchTime(uptimeNanoseconds: 0) }
        return DispatchTime(uptimeNanoseconds: time.uptimeNanoseconds.subtractingClamped(nanoseconds))
    }

    public static func - (time: DispatchTime, seconds: Double) -> DispatchTime {
        time - .nanoseconds(Int((seconds * 1_000_000_000).rounded()))
    }

    /// Where uptime starts: the first time anything asked.
    private static let _start = ContinuousClock.now
}

/// A point in wall-clock time. Its raw value is opaque, as Apple's is: here
/// the uptime clock's nanoseconds, so a wall deadline is reached when an
/// uptime one would be (Apple's keeps counting while the system sleeps; a
/// page has nothing but its timers either way).
public struct DispatchWallTime: Comparable, Hashable, Sendable {
    public let rawValue: UInt64

    public init(rawValue: UInt64) { self.rawValue = rawValue }

    public static func now() -> DispatchWallTime {
        DispatchWallTime(rawValue: DispatchTime.now().uptimeNanoseconds)
    }

    public static let distantFuture = DispatchWallTime(rawValue: .max)

    public static func < (a: DispatchWallTime, b: DispatchWallTime) -> Bool { a.rawValue < b.rawValue }

    public static func + (time: DispatchWallTime, interval: DispatchTimeInterval) -> DispatchWallTime {
        guard let nanoseconds = interval.nanoseconds else { return .distantFuture }
        return DispatchWallTime(rawValue: time.rawValue.addingClamped(nanoseconds))
    }

    public static func + (time: DispatchWallTime, seconds: Double) -> DispatchWallTime {
        time + .nanoseconds(Int((seconds * 1_000_000_000).rounded()))
    }
}

/// A length of time.
public enum DispatchTimeInterval: Equatable, Sendable {
    case seconds(Int)
    case milliseconds(Int)
    case microseconds(Int)
    case nanoseconds(Int)
    case never

    var nanoseconds: UInt64? {
        switch self {
        case .seconds(let n): return UInt64(max(n, 0)).multipliedClamped(1_000_000_000)
        case .milliseconds(let n): return UInt64(max(n, 0)).multipliedClamped(1_000_000)
        case .microseconds(let n): return UInt64(max(n, 0)).multipliedClamped(1_000)
        case .nanoseconds(let n): return UInt64(max(n, 0))
        case .never: return nil
        }
    }
}

/// Whether a wait ended because what it waited for happened.
public enum DispatchTimeoutResult: Sendable {
    case success
    case timedOut
}

extension UInt64 {
    func addingClamped(_ other: UInt64) -> UInt64 {
        let (sum, overflow) = addingReportingOverflow(other)
        return overflow ? .max : sum
    }

    func subtractingClamped(_ other: UInt64) -> UInt64 { self > other ? self - other : 0 }

    func multipliedClamped(_ other: UInt64) -> UInt64 {
        let (product, overflow) = multipliedReportingOverflow(by: other)
        return overflow ? .max : product
    }
}

// MARK: - Quality of service

/// A piece of work's importance: recorded, not acted on (there is one loop).
public struct DispatchQoS: Equatable, Sendable {
    public enum QoSClass: Sendable {
        case background, utility, `default`, userInitiated, userInteractive, unspecified
    }

    public let qosClass: QoSClass
    public let relativePriority: Int

    public init(qosClass: QoSClass, relativePriority: Int) {
        self.qosClass = qosClass
        self.relativePriority = relativePriority
    }

    public static let background = DispatchQoS(qosClass: .background, relativePriority: 0)
    public static let utility = DispatchQoS(qosClass: .utility, relativePriority: 0)
    public static let `default` = DispatchQoS(qosClass: .default, relativePriority: 0)
    public static let userInitiated = DispatchQoS(qosClass: .userInitiated, relativePriority: 0)
    public static let userInteractive = DispatchQoS(qosClass: .userInteractive, relativePriority: 0)
    public static let unspecified = DispatchQoS(qosClass: .unspecified, relativePriority: 0)
}

/// A work item's flags: accepted, not acted on.
public struct DispatchWorkItemFlags: OptionSet, Sendable {
    public let rawValue: UInt
    public init(rawValue: UInt) { self.rawValue = rawValue }

    public static let barrier = DispatchWorkItemFlags(rawValue: 1 << 0)
    public static let detached = DispatchWorkItemFlags(rawValue: 1 << 1)
    public static let assignCurrentContext = DispatchWorkItemFlags(rawValue: 1 << 2)
    public static let noQoS = DispatchWorkItemFlags(rawValue: 1 << 3)
    public static let inheritQoS = DispatchWorkItemFlags(rawValue: 1 << 4)
    public static let enforceQoS = DispatchWorkItemFlags(rawValue: 1 << 5)
}

// MARK: - Work items

/// A block of work, which a queue runs, and which can be cancelled before it
/// does or notify another when it has.
public final class DispatchWorkItem: @unchecked Sendable {
    private struct State {
        var cancelled = false
        var finished = false
        var notifications: [(DispatchQueue, DispatchWorkItem)] = []
    }

    private let block: () -> Void
    private let state = Mutex(State())

    public init(qos: DispatchQoS = .unspecified, flags: DispatchWorkItemFlags = [], block: @escaping () -> Void) {
        self.block = block
    }

    /// Runs the work now, on the calling thread, unless it was cancelled.
    public func perform() {
        guard !state.withLock({ $0.cancelled }) else { return }
        block()
        let notifications = state.withLock { state -> [(DispatchQueue, DispatchWorkItem)] in
            state.finished = true
            defer { state.notifications = [] }
            return state.notifications
        }
        for (queue, item) in notifications { queue.async(execute: item) }
    }

    public func cancel() { state.withLock { $0.cancelled = true } }

    public var isCancelled: Bool { state.withLock { $0.cancelled } }

    /// Runs `item` on `queue` once this item has run (at once if it has).
    public func notify(queue: DispatchQueue, execute item: DispatchWorkItem) {
        let finished = state.withLock { state -> Bool in
            if !state.finished { state.notifications.append((queue, item)) }
            return state.finished
        }
        if finished { queue.async(execute: item) }
    }

    public func notify(qos: DispatchQoS = .unspecified, flags: DispatchWorkItemFlags = [], queue: DispatchQueue,
                       execute block: @escaping () -> Void) {
        notify(queue: queue, execute: DispatchWorkItem(block: block))
    }

    /// Returns at once if the item has run; it can't wait for it otherwise.
    public func wait() {
        guard state.withLock({ $0.finished || $0.cancelled }) else {
            _wouldBlock("DispatchWorkItem.wait()")
        }
    }

    public func wait(timeout: DispatchTime) -> DispatchTimeoutResult {
        state.withLock { $0.finished } ? .success : .timedOut
    }

    public func wait(wallTimeout: DispatchWallTime) -> DispatchTimeoutResult {
        state.withLock { $0.finished } ? .success : .timedOut
    }
}

// MARK: - Queues

/// Work items run one at a time, in order, on the host's event loop.
public final class DispatchQueue: @unchecked Sendable {
    public struct Attributes: OptionSet, Sendable {
        public let rawValue: UInt64
        public init(rawValue: UInt64) { self.rawValue = rawValue }

        public static let concurrent = Attributes(rawValue: 1 << 1)
        public static let initiallyInactive = Attributes(rawValue: 1 << 2)
    }

    public enum AutoreleaseFrequency: Sendable {
        case inherit, workItem, never
    }

    public enum GlobalQueuePriority: Sendable {
        case high, `default`, low, background
    }

    private struct State {
        var items: [DispatchWorkItem] = []
        /// A job is waiting to run the next item.
        var scheduled = false
        /// An item is running (`sync` on this queue would deadlock).
        var running = false
        var suspended = 0
        var specifics: [ObjectIdentifier: Any] = [:]
    }

    public let label: String
    public let qos: DispatchQoS
    private let state: Mutex<State>

    public init(label: String, qos: DispatchQoS = .unspecified, attributes: Attributes = [],
                autoreleaseFrequency: AutoreleaseFrequency = .inherit, target: DispatchQueue? = nil) {
        self.label = label
        self.qos = qos
        state = Mutex(State(suspended: attributes.contains(.initiallyInactive) ? 1 : 0))
    }

    /// The main queue: the host's event loop.
    public static let main = DispatchQueue(label: "com.apple.main-thread")

    private static let globals: [DispatchQoS.QoSClass: DispatchQueue] = [
        .background: DispatchQueue(label: "com.apple.root.background-qos", qos: .background, attributes: .concurrent),
        .utility: DispatchQueue(label: "com.apple.root.utility-qos", qos: .utility, attributes: .concurrent),
        .default: DispatchQueue(label: "com.apple.root.default-qos", qos: .default, attributes: .concurrent),
        .userInitiated: DispatchQueue(label: "com.apple.root.user-initiated-qos", qos: .userInitiated, attributes: .concurrent),
        .userInteractive: DispatchQueue(label: "com.apple.root.user-interactive-qos", qos: .userInteractive, attributes: .concurrent),
        .unspecified: DispatchQueue(label: "com.apple.root.default-qos", qos: .unspecified, attributes: .concurrent),
    ]

    /// A global queue: on the one loop too, so its items run one at a time.
    public class func global(qos: DispatchQoS.QoSClass = .default) -> DispatchQueue {
        globals[qos] ?? globals[.default]!
    }

    public class func global(priority: GlobalQueuePriority) -> DispatchQueue {
        switch priority {
        case .high: return global(qos: .userInitiated)
        case .default: return global(qos: .default)
        case .low: return global(qos: .utility)
        case .background: return global(qos: .background)
        }
    }

    // MARK: async

    public func async(execute item: DispatchWorkItem) {
        let schedule = state.withLock { state -> Bool in
            state.items.append(item)
            guard !state.scheduled, state.suspended == 0 else { return false }
            state.scheduled = true
            return true
        }
        if schedule { scheduleNext() }
    }

    public func async(group: DispatchGroup? = nil, qos: DispatchQoS = .unspecified, flags: DispatchWorkItemFlags = [],
                      execute work: @escaping @Sendable () -> Void) {
        if let group {
            group.enter()
            async(execute: DispatchWorkItem { work(); group.leave() })
        } else {
            async(execute: DispatchWorkItem(block: work))
        }
    }

    public func async(group: DispatchGroup, execute item: DispatchWorkItem) {
        group.enter()
        async(execute: DispatchWorkItem { item.perform(); group.leave() })
    }

    // MARK: asyncAfter

    public func asyncAfter(deadline: DispatchTime, execute item: DispatchWorkItem) {
        let now = DispatchTime.now().uptimeNanoseconds
        let delay = deadline.uptimeNanoseconds.subtractingClamped(now)
        guard delay > 0, deadline != .distantFuture else {
            if deadline != .distantFuture { async(execute: item) }
            return
        }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: delay)
            self.async(execute: item)
        }
    }

    public func asyncAfter(deadline: DispatchTime, qos: DispatchQoS = .unspecified, flags: DispatchWorkItemFlags = [],
                           execute work: @escaping @Sendable () -> Void) {
        asyncAfter(deadline: deadline, execute: DispatchWorkItem(block: work))
    }

    public func asyncAfter(wallDeadline: DispatchWallTime, execute item: DispatchWorkItem) {
        asyncAfter(deadline: DispatchTime(uptimeNanoseconds: wallDeadline.rawValue), execute: item)
    }

    public func asyncAfter(wallDeadline: DispatchWallTime, qos: DispatchQoS = .unspecified, flags: DispatchWorkItemFlags = [],
                           execute work: @escaping @Sendable () -> Void) {
        asyncAfter(wallDeadline: wallDeadline, execute: DispatchWorkItem(block: work))
    }

    // MARK: sync

    /// Runs `work` now, on the calling thread, and returns its result. On a
    /// queue already running an item (`sync` from within it) it stops the
    /// program, as Apple's deadlock trap does.
    public func sync<T>(execute work: () throws -> T) rethrows -> T {
        let reentrant = state.withLock { state -> Bool in
            if state.running { return true }
            state.running = true
            return false
        }
        if reentrant { fatalError("DispatchQueue.sync on \(label) from within it: a deadlock") }
        let previous = Self._current
        Self._current = self
        defer {
            Self._current = previous
            state.withLock { $0.running = false }
        }
        return try work()
    }

    public func sync<T>(flags: DispatchWorkItemFlags, execute work: () throws -> T) rethrows -> T {
        try sync(execute: work)
    }

    public func sync(execute item: DispatchWorkItem) {
        sync { item.perform() }
    }

    // MARK: Suspension

    public func suspend() { state.withLock { $0.suspended += 1 } }

    public func resume() {
        let schedule = state.withLock { state -> Bool in
            precondition(state.suspended > 0, "DispatchQueue.resume() on \(label) without a suspend()")
            state.suspended -= 1
            guard state.suspended == 0, !state.items.isEmpty, !state.scheduled else { return false }
            state.scheduled = true
            return true
        }
        if schedule { scheduleNext() }
    }

    /// Activates a queue made `.initiallyInactive`.
    public func activate() { resume() }

    // MARK: Specifics

    public func setSpecific<T>(key: DispatchSpecificKey<T>, value: T?) {
        state.withLock { $0.specifics[ObjectIdentifier(key)] = value }
    }

    public func getSpecific<T>(key: DispatchSpecificKey<T>) -> T? {
        state.withLock { $0.specifics[ObjectIdentifier(key)] as? T }
    }

    /// The specific value of the queue whose item is running, or the main
    /// queue's.
    public class func getSpecific<T>(key: DispatchSpecificKey<T>) -> T? {
        (_current ?? .main).getSpecific(key: key)
    }

    // MARK: Concurrent loops

    /// Runs `work` for each iteration, one after another (there is no other
    /// thread to share them with).
    public class func concurrentPerform(iterations: Int, execute work: (Int) -> Void) {
        for iteration in 0..<iterations { work(iteration) }
    }

    // MARK: Running

    /// Runs the next item as a main-actor job, and schedules the one after.
    private func scheduleNext() {
        Task { @MainActor in self.runNext() }
    }

    private func runNext() {
        let item = state.withLock { state -> DispatchWorkItem? in
            guard state.suspended == 0, !state.items.isEmpty else {
                state.scheduled = false
                return nil
            }
            state.running = true
            return state.items.removeFirst()
        }
        guard let item else { return }
        let previous = Self._current
        Self._current = self
        item.perform()
        Self._current = previous
        let more = state.withLock { state -> Bool in
            state.running = false
            if state.items.isEmpty || state.suspended > 0 {
                state.scheduled = false
                return false
            }
            return true
        }
        if more { scheduleNext() }
    }

    /// The queue whose item is running (dispatchPrecondition, getSpecific).
    nonisolated(unsafe) fileprivate static var _current: DispatchQueue?
}

/// A key for a queue's specific values.
public final class DispatchSpecificKey<T>: @unchecked Sendable {
    public init() {}
}

// MARK: - Groups

/// Work entered and left, and what to do when all of it has left.
public final class DispatchGroup: @unchecked Sendable {
    private struct State {
        var count = 0
        var notifications: [(DispatchQueue, DispatchWorkItem)] = []
    }

    private let state = Mutex(State())

    public init() {}

    public func enter() { state.withLock { $0.count += 1 } }

    public func leave() {
        let notifications = state.withLock { state -> [(DispatchQueue, DispatchWorkItem)] in
            precondition(state.count > 0, "DispatchGroup.leave() without an enter()")
            state.count -= 1
            guard state.count == 0 else { return [] }
            defer { state.notifications = [] }
            return state.notifications
        }
        for (queue, item) in notifications { queue.async(execute: item) }
    }

    public func notify(queue: DispatchQueue, work: DispatchWorkItem) {
        let now = state.withLock { state -> Bool in
            if state.count > 0 { state.notifications.append((queue, work)) }
            return state.count == 0
        }
        if now { queue.async(execute: work) }
    }

    public func notify(qos: DispatchQoS = .unspecified, flags: DispatchWorkItemFlags = [], queue: DispatchQueue,
                       execute work: @escaping @Sendable () -> Void) {
        notify(queue: queue, work: DispatchWorkItem(block: work))
    }

    /// `.success` when nothing is entered; it can't wait for the rest.
    public func wait(timeout: DispatchTime) -> DispatchTimeoutResult {
        state.withLock { $0.count == 0 } ? .success : .timedOut
    }

    public func wait(wallTimeout: DispatchWallTime) -> DispatchTimeoutResult {
        state.withLock { $0.count == 0 } ? .success : .timedOut
    }

    /// Returns at once when nothing is entered; it can't wait otherwise.
    public func wait() {
        guard state.withLock({ $0.count == 0 }) else { _wouldBlock("DispatchGroup.wait()") }
    }
}

// MARK: - Semaphores

/// A count that a wait takes from and a signal adds to. A wait never blocks:
/// with nothing to take it times out (or, without a timeout, stops the
/// program).
public final class DispatchSemaphore: @unchecked Sendable {
    private let value: Mutex<Int>

    public init(value: Int) {
        precondition(value >= 0, "DispatchSemaphore(value:) below zero")
        self.value = Mutex(value)
    }

    /// Adds one; returns non-zero if it would have woken a waiter (there are
    /// none here).
    @discardableResult
    public func signal() -> Int {
        value.withLock { $0 += 1 }
        return 0
    }

    public func wait(timeout: DispatchTime) -> DispatchTimeoutResult {
        take() ? .success : .timedOut
    }

    public func wait(wallTimeout: DispatchWallTime) -> DispatchTimeoutResult {
        take() ? .success : .timedOut
    }

    public func wait() {
        guard take() else { _wouldBlock("DispatchSemaphore.wait()") }
    }

    private func take() -> Bool {
        value.withLock { value in
            guard value > 0 else { return false }
            value -= 1
            return true
        }
    }
}

// MARK: - Preconditions

/// What `dispatchPrecondition` checks.
public enum DispatchPredicate {
    case onQueue(DispatchQueue)
    case onQueueAsBarrier(DispatchQueue)
    case notOnQueue(DispatchQueue)
}

/// Stops the program unless the predicate holds for the item running (the
/// main queue's when none is).
public func dispatchPrecondition(condition: @autoclosure () -> DispatchPredicate) {
    let current = DispatchQueue._current ?? .main
    switch condition() {
    case .onQueue(let queue), .onQueueAsBarrier(let queue):
        precondition(current === queue, "dispatchPrecondition: not on \(queue.label) (on \(current.label))")
    case .notOnQueue(let queue):
        precondition(current !== queue, "dispatchPrecondition: on \(queue.label)")
    }
}

private func _wouldBlock(_ call: String) -> Never {
    fatalError("\(call) would block the only thread, which nothing else could wake: wait with a timeout, or use notify")
}
