// URLSession's `bytes(for:)` and `bytes(from:)`, as Apple's Foundation has
// them: the response once its head has come, and its body as it arrives,
// byte by byte (or by line: AsyncLineSequence.swift). Beneath them a data
// task streams its body through the host's transport
// (`HTTPTransport.stream`) into a channel the bytes are read from.

import FoundationEssentials
import Synchronization

extension URLSession {
    /// A response's body, byte by byte, as it arrives.
    ///
    /// Reading it waits for more of the body; it ends where the body does,
    /// and throws a `URLError` if the task fails first. Cancelling the
    /// reading task cancels the data task (`URLError.cancelled`).
    public struct AsyncBytes: AsyncSequence {
        public typealias Element = UInt8

        /// The data task the bytes come from.
        public var task: URLSessionDataTask

        let channel: _BodyChannel

        public struct AsyncIterator: AsyncIteratorProtocol {
            let task: URLSessionDataTask
            let channel: _BodyChannel
            var part = Data()
            var index = 0

            public mutating func next() async throws -> UInt8? {
                while index == part.count {
                    guard let more = try await channel.next(task: task) else { return nil }
                    part = more
                    index = 0
                }
                defer { index += 1 }
                return part[part.startIndex + index]
            }
        }

        public func makeAsyncIterator() -> AsyncIterator {
            AsyncIterator(task: task, channel: channel)
        }
    }

    /// Starts loading `request` and returns once the response's head has
    /// come: the response, and its body to read as it arrives. `delegate`
    /// is told when the task ends.
    public func bytes(
        for request: URLRequest, delegate: (any URLSessionTaskDelegate)? = nil
    ) async throws -> (AsyncBytes, URLResponse) {
        let channel = _BodyChannel()
        let task = makeDataTask(request, upload: nil, completionHandler: nil, channel: channel)
        task.delegate = delegate
        let response = try await withTaskCancellationHandler {
            task.resume()
            return try await channel.response()
        } onCancel: {
            task.cancel()
        }
        return (AsyncBytes(task: task, channel: channel), response)
    }

    /// `bytes(for:delegate:)` for a GET of `url`.
    public func bytes(
        from url: URL, delegate: (any URLSessionTaskDelegate)? = nil
    ) async throws -> (AsyncBytes, URLResponse) {
        try await bytes(for: URLRequest(url: url), delegate: delegate)
    }
}

/// What a streaming data task hands its reader: the response, then the
/// body's parts as they come, then how it ended. The task puts; one reader
/// takes, waiting when there is nothing yet.
final class _BodyChannel: Sendable {
    private struct State {
        var response: URLResponse?
        var parts: [Data] = []
        var first = 0
        /// How the body ended: nil while it goes on.
        var end: Result<Void, any Error>?
        var responseWaiter: CheckedContinuation<URLResponse, any Error>?
        var partWaiter: CheckedContinuation<Data?, any Error>?
    }

    private let state = Mutex(State())

    // MARK: The task's side

    func respond(_ response: URLResponse) {
        let waiter = state.withLock { state -> CheckedContinuation<URLResponse, any Error>? in
            state.response = response
            defer { state.responseWaiter = nil }
            return state.responseWaiter
        }
        waiter?.resume(returning: response)
    }

    func put(_ part: Data) {
        let waiter = state.withLock { state -> CheckedContinuation<Data?, any Error>? in
            guard state.end == nil else { return nil }
            if let waiter = state.partWaiter {
                state.partWaiter = nil
                return waiter
            }
            state.parts.append(part)
            return nil
        }
        waiter?.resume(returning: part)
    }

    /// The body ended: completely (`error` nil), or failed with `error`.
    func finish(_ error: (any Error)?) {
        let (responseWaiter, partWaiter) = state.withLock { state in
            guard state.end == nil else {
                return (CheckedContinuation<URLResponse, any Error>?.none, CheckedContinuation<Data?, any Error>?.none)
            }
            state.end = error.map { .failure($0) } ?? .success(())
            defer {
                state.responseWaiter = nil
                state.partWaiter = nil
            }
            return (state.responseWaiter, state.partWaiter)
        }
        let failure = error ?? URLError(.badServerResponse)
        responseWaiter?.resume(throwing: failure)
        if let error {
            partWaiter?.resume(throwing: error)
        } else {
            partWaiter?.resume(returning: nil)
        }
    }

    // MARK: The reader's side

    func response() async throws -> URLResponse {
        try await withCheckedThrowingContinuation { continuation in
            let ready = state.withLock { state -> Result<URLResponse, any Error>? in
                if let response = state.response { return .success(response) }
                if case .failure(let error) = state.end { return .failure(error) }
                if state.end != nil { return .failure(URLError(.badServerResponse)) }
                state.responseWaiter = continuation
                return nil
            }
            if let ready { continuation.resume(with: ready) }
        }
    }

    /// The next part, nil at the end; throws how the task failed. Cancelling
    /// the calling task cancels `task`.
    func next(task: URLSessionDataTask) async throws -> Data? {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                let ready = state.withLock { state -> Result<Data?, any Error>? in
                    if state.first < state.parts.count {
                        let part = state.parts[state.first]
                        state.first += 1
                        if state.first == state.parts.count {
                            state.parts.removeAll(keepingCapacity: true)
                            state.first = 0
                        }
                        return .success(part)
                    }
                    switch state.end {
                    case .failure(let error): return .failure(error)
                    case .success: return .success(nil)
                    case nil:
                        state.partWaiter = continuation
                        return nil
                    }
                }
                if let ready { continuation.resume(with: ready) }
            }
        } onCancel: {
            task.cancel()
        }
    }
}
