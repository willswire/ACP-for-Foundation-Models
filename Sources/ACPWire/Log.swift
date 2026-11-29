import Foundation

#if canImport(os)
import os
#endif

/// Diagnostics for fm-acp. Never writes to stdout — stdout is the protocol.
///
/// Messages go to `os.Logger` (subsystem `com.willswire.fm-acp`) and, when
/// `FM_ACP_LOG_STDERR=1` is set, are mirrored to stderr.
public struct Log: Sendable {
    public static let subsystem = "com.willswire.fm-acp"

    private static let mirrorsToStderr = ProcessInfo.processInfo.environment["FM_ACP_LOG_STDERR"] == "1"

    private let category: String
    #if canImport(os)
    private let logger: Logger
    #endif

    public init(category: String) {
        self.category = category
        #if canImport(os)
        logger = Logger(subsystem: Self.subsystem, category: category)
        #endif
    }

    public func debug(_ message: @autoclosure () -> String) {
        let message = message()
        #if canImport(os)
        logger.debug("\(message, privacy: .public)")
        #endif
        mirror("debug", message)
    }

    public func info(_ message: @autoclosure () -> String) {
        let message = message()
        #if canImport(os)
        logger.info("\(message, privacy: .public)")
        #endif
        mirror("info", message)
    }

    /// Key events worth keeping (sessions, turn outcomes, compaction): unlike `info`,
    /// macOS persists these, so `log show` can find them later.
    public func notice(_ message: @autoclosure () -> String) {
        let message = message()
        #if canImport(os)
        logger.notice("\(message, privacy: .public)")
        #endif
        mirror("notice", message)
    }

    public func error(_ message: @autoclosure () -> String) {
        let message = message()
        #if canImport(os)
        logger.error("\(message, privacy: .public)")
        #endif
        mirror("error", message)
    }

    private func mirror(_ level: String, _ message: String) {
        guard Self.mirrorsToStderr else { return }
        FileHandle.standardError.write(Data("[\(level)] \(category): \(message)\n".utf8))
    }
}
