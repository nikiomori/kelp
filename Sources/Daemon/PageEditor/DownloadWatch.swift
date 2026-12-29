import Foundation
import os

/// Says how far a download has come, five times a second. URLSession tells an `async` download's delegate only that its
/// task was made, so the count is read from the task.
final class DownloadWatch: NSObject, URLSessionTaskDelegate {
    private let heard: @Sendable (Int) -> Void
    private let looking = OSAllocatedUnfairLock<Task<Void, any Error>?>(initialState: nil)
    init(_ heard: @escaping @Sendable (Int) -> Void) { self.heard = heard }

    func urlSession(_ session: URLSession, didCreateTask task: URLSessionTask) {
        let heard = heard
        let look = Task {
            while true {   // until `stop` cancels it
                heard(Int(task.countOfBytesReceived))
                try await Task.sleep(for: .milliseconds(200))
            }
        }
        looking.withLock { $0 = look }
    }
    func stop() { looking.withLock { $0?.cancel() } }
}
