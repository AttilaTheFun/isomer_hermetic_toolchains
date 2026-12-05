// URLSession's delegates, as Apple's Foundation has them, the methods a
// session without Apple's authentication, caching, metrics or background
// transfers calls: a data task's response and its body as it arrives, a
// download's file, a task's completion and a session's invalidation.
//
// Apple's delegate methods are optional (Objective-C's); here each has a
// default in an extension, so a delegate implements the ones it wants, as
// there. Where Apple lets a delegate implement a method in either of two
// forms (with a completion handler, or `async`), Foundation calls the
// completion-handler form and, when the delegate has only the default of
// that one, the `async` form.
//
// The session calls them in the order things happen, one at a time: on the
// main actor when its delegate queue is `OperationQueue.main`, otherwise on
// the task's own work. A task made with a completion handler, or by an
// `async` method, reports to its handler or caller instead: of its
// delegates, only `didCompleteWithError` is not called for it, as on
// Apple's platforms.

import FoundationEssentials
import Synchronization

/// What a session tells its delegate about the session itself.
public protocol URLSessionDelegate: NSObjectProtocol, Sendable {
    /// The session was invalidated (`finishTasksAndInvalidate()` once its
    /// tasks ended, or `invalidateAndCancel()`); it then lets go of its
    /// delegate. `error` is nil when the app invalidated it.
    func urlSession(_ session: URLSession, didBecomeInvalidWithError error: (any Error)?)
}

extension URLSessionDelegate {
    public func urlSession(_ session: URLSession, didBecomeInvalidWithError error: (any Error)?) {}
}

/// What a session tells its delegate about any of its tasks.
public protocol URLSessionTaskDelegate: URLSessionDelegate {
    /// The session made `task` (before it is resumed).
    func urlSession(_ session: URLSession, didCreateTask task: URLSessionTask)

    /// `task` ended: `error` is nil when it loaded everything, else why not
    /// (`URLError.cancelled` when cancelled). The last call about the task.
    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?)
}

extension URLSessionTaskDelegate {
    public func urlSession(_ session: URLSession, didCreateTask task: URLSessionTask) {}

    public func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {}
}

/// What a session tells its delegate about a data or upload task made
/// without a completion handler: its response, then its body as it arrives.
public protocol URLSessionDataDelegate: URLSessionTaskDelegate {
    /// The response's head came: `completionHandler` takes whether to go on
    /// (`.allow`) or to cancel the task (`.cancel`; `.becomeDownload` and
    /// `.becomeStream`, which Isomer's tasks can't become, cancel it too).
    /// Its body comes after, if the task goes on.
    func urlSession(
        _ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
        completionHandler: @escaping @Sendable (URLSession.ResponseDisposition) -> Void)

    /// As the completion-handler form: whether to go on.
    func urlSession(
        _ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse
    ) async -> URLSession.ResponseDisposition

    /// The next part of the body, as it arrived.
    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data)
}

extension URLSessionDataDelegate {
    public func urlSession(
        _ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
        completionHandler: @escaping @Sendable (URLSession.ResponseDisposition) -> Void
    ) {
        _DelegateDefault.reached?.mark()
        completionHandler(.allow)
    }

    public func urlSession(
        _ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse
    ) async -> URLSession.ResponseDisposition {
        .allow
    }

    public func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {}
}

/// What a session tells its delegate about a download task made without a
/// completion handler.
public protocol URLSessionDownloadDelegate: URLSessionTaskDelegate {
    /// The body is in the file at `location`, which is removed when this
    /// returns: move it, or open it, first.
    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL)

    /// Written so far: `bytesWritten` just now, `totalBytesWritten` in all,
    /// of `totalBytesExpectedToWrite` (-1 when the response didn't say).
    /// Isomer's transports write a download whole, so this comes once.
    func urlSession(
        _ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64)
}

extension URLSessionDownloadDelegate {
    public func urlSession(
        _ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64
    ) {}
}

extension URLSession {
    /// What a data delegate says to do with a task whose response came.
    public enum ResponseDisposition: Int, Sendable {
        case cancel = 0
        case allow = 1
        case becomeDownload = 2
        case becomeStream = 3
    }
}

/// The transfer size a response that doesn't say has, as Apple's
/// `NSURLSessionTransferSizeUnknown`.
public let NSURLSessionTransferSizeUnknown: Int64 = -1

/// Whether a delegate method Foundation called was the extension's default:
/// the delegate didn't implement that form (the default marks it, and only
/// while Foundation is asking).
enum _DelegateDefault {
    final class Mark: Sendable {
        private let reachedDefault = Mutex(false)
        func mark() { reachedDefault.withLock { $0 = true } }
        var marked: Bool { reachedDefault.withLock { $0 } }

        /// Marks it, saying whether it was the first to.
        func markFirst() -> Bool {
            reachedDefault.withLock { marked in
                defer { marked = true }
                return !marked
            }
        }
    }

    @TaskLocal static var reached: Mark?
}
