import Foundation
import os

/// The agent's log: macOS's unified log, subsystem `seward`, and standard error, which a launchd
/// service's plist may name. Each line is marked public, as the unified log hides a string's value
/// by default. Standard error never keeps a request waiting: it loses a line that it cannot take.
struct SystemLog: AgentLog {
    static let subsystem = "seward"

    private let logger = Logger(subsystem: SystemLog.subsystem, category: "agent")
    /// One line at a time, so that no thread's line takes the room that another's check found.
    private static let standardError = NSLock()

    func record(_ event: AgentEvent) {
        let line = event.description
        switch event {
        case .signed: logger.log("\(line, privacy: .public)")
        case .skipped, .failed: logger.error("\(line, privacy: .public)")
        }
        // The unified log holds the line whatever standard error does with it.
        Self.writeIfReady(Data("seward: \(line)\n".utf8), to: STDERR_FILENO)
    }

    /// Writes `line` to `descriptor` where that takes it at once, and drops it where the write
    /// would wait, as on a pipe that nobody reads. A pipe takes up to PIPE_BUF bytes whole, so a
    /// longer line is cut to that. Returns whether it wrote the line.
    @discardableResult
    static func writeIfReady(_ line: Data, to descriptor: Int32) -> Bool {
        let whole = Int(PIPE_BUF)
        let bytes = line.count > whole ? line.prefix(whole - 1) + Data("\n".utf8) : line
        return standardError.withLock {
            var ready = pollfd(fd: descriptor, events: Int16(POLLOUT), revents: 0)
            guard poll(&ready, 1, 0) == 1, ready.revents & Int16(POLLOUT) != 0 else { return false }
            return bytes.withUnsafeBytes { write(descriptor, $0.baseAddress, $0.count) } == bytes.count
        }
    }
}
