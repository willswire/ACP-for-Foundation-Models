import ACPWire
import Foundation
import os

/// A failure the model should read and react to (bad path, missing file…).
/// Tools return these as text rather than throwing: a thrown tool error ends the
/// whole response, so the model would never see the message.
struct ToolFailure: Error {
    var message: String

    init(_ message: String) {
        self.message = message
    }
}

/// What a tool hands back: text for the model, and what Zed shows in the tool call.
struct ToolResult {
    var text: String
    var display: [ToolCallContent]?
    /// Replaces the tool call's locations when set (e.g. search matches).
    var locations: [ToolCallLocation]? = nil
    /// `failed` for outcomes that aren't errors but didn't happen (e.g. a rejected edit).
    var status: ToolCallStatus = .completed
}

/// Everything a tool needs, shared by all tools in one session.
struct ToolContext: Sendable {
    let client: any ACPClient
    let session: SessionID
    let root: ProjectRoot
    let permissions: PermissionGate
    let budget: TurnBudget
    /// Follows the session's model, which can change between turns.
    let outputCap: OutputCapSetting

    private static let log = Log(category: "tools")

    /// Runs one tool call with the ACP lifecycle: `tool_call` (pending) →
    /// `tool_call_update` (in_progress) → completed or failed.
    /// Returns the text the model sees; throws only on cancellation.
    func run(
        tool: String,
        title: String,
        kind: ToolKind,
        locations: [ToolCallLocation] = [],
        rawInput: JSONValue,
        body: () async throws -> ToolResult
    ) async throws -> String {
        try await run(tool: tool, title: title, kind: kind, locations: locations, rawInput: rawInput, startsImmediately: true) { _ in
            try await body()
        }
    }

    /// Like `run(tool:title:kind:locations:rawInput:body:)`, but when `startsImmediately` is
    /// false the call stays `pending` until the body calls `ToolCallHandle.start()` —
    /// so an edit can wait for permission first.
    func run(
        tool: String,
        title: String,
        kind: ToolKind,
        locations: [ToolCallLocation] = [],
        rawInput: JSONValue,
        startsImmediately: Bool,
        body: (ToolCallHandle) async throws -> ToolResult
    ) async throws -> String {
        try Task.checkCancellation()
        // Past the turn's tool-call limit, end the turn rather than run the tool.
        try await budget.consume(tool)
        let handle = ToolCallHandle(
            id: ToolCallID("\(tool)-\(UUID().uuidString.prefix(8).lowercased())"),
            tool: tool,
            context: self
        )
        let id = handle.id
        await client.sessionUpdate(
            .toolCall(
                ToolCall(
                    toolCallId: id,
                    title: title,
                    kind: kind,
                    status: .pending,
                    locations: locations.isEmpty ? nil : locations,
                    rawInput: rawInput
                )), session: session)
        if startsImmediately {
            await handle.start()
        }

        let failureMessage: String
        do {
            let result = try await body(handle)
            try Task.checkCancellation()
            await client.sessionUpdate(
                .toolCallUpdate(
                    ToolCallUpdate(
                        toolCallId: id,
                        status: result.status,
                        content: result.display,
                        locations: result.locations
                    )), session: session)
            Self.log.debug("\(id) completed (\(result.text.count) characters to model)")
            return result.text
        } catch is CancellationError {
            throw CancellationError()
        } catch let failure as ToolFailure {
            failureMessage = failure.message
        } catch let error as ACPError {
            failureMessage = error.message
        } catch {
            failureMessage = error.localizedDescription
        }
        Self.log.info("\(id) failed: \(failureMessage)")
        await client.sessionUpdate(
            .toolCallUpdate(
                ToolCallUpdate(
                    toolCallId: id,
                    status: .failed,
                    content: [.content(.text(failureMessage))]
                )), session: session)
        return "Error: \(failureMessage)"
    }
}

/// Counts tool calls in the current turn. Tools run in parallel, hence an actor.
actor TurnBudget {
    /// Tool calls allowed per turn before the turn ends with `max_turn_requests`.
    static let limit = 25

    struct Exhausted: Error {}

    private(set) var used = 0

    func reset() {
        used = 0
    }

    /// Counts one call; throws `Exhausted` once the limit is passed. Throwing from a tool
    /// ends the whole response, which is exactly what's wanted here.
    func consume(_ tool: String) throws(Exhausted) {
        guard used < Self.limit else {
            throw Exhausted()
        }
        used += 1
    }
}

/// A tool call in flight, for tools that drive their own lifecycle.
struct ToolCallHandle: Sendable {
    let id: ToolCallID
    let tool: String
    let context: ToolContext

    /// Moves the call to `in_progress`.
    func start() async {
        await context.client.sessionUpdate(.toolCallUpdate(ToolCallUpdate(toolCallId: id, status: .inProgress)), session: context.session)
    }

    /// Replaces what Zed shows for the call while it's still pending (e.g. the proposed diff).
    func show(_ content: [ToolCallContent], locations: [ToolCallLocation]? = nil) async {
        await context.client.sessionUpdate(.toolCallUpdate(ToolCallUpdate(toolCallId: id, content: content, locations: locations)), session: context.session)
    }

    /// Asks the user to approve this call, unless they chose "Always allow" for this tool
    /// earlier in the session. Throws `CancellationError` if the turn was cancelled.
    func requestPermission(showing content: [ToolCallContent]) async throws -> PermissionGate.Decision {
        try await context.permissions.authorize(tool: tool, toolCall: ToolCallUpdate(toolCallId: id, content: content), client: context.client, session: context.session)
    }
}

/// Per-session permission state: which tools the user has allowed for the rest of the session.
/// In memory only; a new session starts with nothing allowed.
actor PermissionGate {
    enum Decision {
        case allowed
        case rejected
    }

    private var alwaysAllowed: Set<String> = []
    private let log = Log(category: "permissions")

    static let options = [
        PermissionOption(optionId: "allow_once", name: "Allow", kind: .allowOnce),
        PermissionOption(optionId: "allow_always", name: "Always Allow", kind: .allowAlways),
        PermissionOption(optionId: "reject_once", name: "Reject", kind: .rejectOnce),
    ]

    func authorize(tool: String, toolCall: ToolCallUpdate, client: any ACPClient, session: SessionID) async throws -> Decision {
        if alwaysAllowed.contains(tool) {
            log.debug("\(tool) always allowed in \(session)")
            return .allowed
        }
        try Task.checkCancellation()
        let outcome = try await client.requestPermission(
            RequestPermissionRequest(
                sessionId: session,
                toolCall: toolCall,
                options: Self.options
            ))
        switch outcome {
        case .cancelled:
            log.info("\(tool) permission cancelled")
            throw CancellationError()
        case .selected("allow_always"):
            log.info("\(tool) allowed for the rest of \(session)")
            alwaysAllowed.insert(tool)
            return .allowed
        case .selected("allow_once"):
            return .allowed
        case .selected(let optionId):
            log.info("\(tool) rejected (\(optionId))")
            return .rejected
        }
    }
}

/// The session's working directory. Every path a tool touches must resolve inside it.
struct ProjectRoot: Sendable {
    /// The directory as the client gave it; used for paths sent back to the client.
    let path: String
    /// The same directory with symlinks resolved; used for containment checks.
    private let resolvedPath: String

    init(cwd: String) {
        let url = URL(filePath: cwd, directoryHint: .isDirectory).standardizedFileURL
        path = url.path(percentEncoded: false).trimmingTrailingSlash
        resolvedPath = Self.resolveExistingPrefix(url).trimmingTrailingSlash
    }

    /// A path inside the project.
    struct Location: Sendable {
        /// Path relative to the project root; `.` for the root itself.
        let relative: String
        /// Absolute path under the root as the client knows it.
        let absolute: String
        let url: URL
    }

    /// Resolves a model-supplied path (relative to the root, or absolute) and refuses
    /// anything that lands outside the root — including via `..` or symlinks.
    func resolve(_ rawPath: String?) throws(ToolFailure) -> Location {
        let trimmed = (rawPath ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let given = trimmed.isEmpty ? "." : trimmed
        if given.hasPrefix("~") {
            throw outside(given)
        }
        let candidate =
            given.hasPrefix("/")
            ? URL(filePath: given)
            : URL(filePath: path, directoryHint: .isDirectory).appending(path: given)
        let resolved = Self.resolveExistingPrefix(candidate.standardizedFileURL).trimmingTrailingSlash

        let relative: String
        if resolved == resolvedPath {
            relative = "."
        } else if resolved.hasPrefix(resolvedPath + "/") {
            relative = String(resolved.dropFirst(resolvedPath.count + 1))
        } else {
            throw outside(given)
        }
        let absolute = relative == "." ? path : path + "/" + relative
        return Location(relative: relative, absolute: absolute, url: URL(filePath: absolute))
    }

    /// Throws unless tools may read this project from disk; inside the App Sandbox that
    /// takes a folder grant from the app's window. Client-backed file I/O doesn't need one.
    func requireDiskAccess() throws(ToolFailure) {
        guard FolderGrants.covers(path) else {
            throw ToolFailure(
                "Foundation Models ACP can't read \(path) from disk yet. Tell the user to open the Foundation Models ACP app and grant access to this folder (or a folder that contains it), then try again."
            )
        }
    }

    private func outside(_ given: String) -> ToolFailure {
        ToolFailure("“\(given)” is outside the project. Only paths inside \(path) are allowed; use a path relative to the project root.")
    }

    /// Resolves symlinks in the longest existing prefix of `url`, then re-appends the rest,
    /// so paths to files that don't exist yet still compare correctly.
    private static func resolveExistingPrefix(_ url: URL) -> String {
        var existing = url
        var missing: [String] = []
        while !FileManager.default.fileExists(atPath: existing.path(percentEncoded: false)), existing.pathComponents.count > 1 {
            missing.insert(existing.lastPathComponent, at: 0)
            existing.deleteLastPathComponent()
        }
        var resolved = existing.resolvingSymlinksInPath()
        for component in missing {
            resolved.append(path: component)
        }
        return resolved.path(percentEncoded: false)
    }
}

/// How much one tool result may hold, in lines and characters, whichever runs out first.
struct OutputCap: Sendable, Equatable {
    var maxLines: Int
    var maxCharacters: Int

    /// ~4K tokens (at ~4 characters per token) or 400 lines, for PCC's ~32K context.
    static let standard = OutputCap(maxLines: 400, maxCharacters: 16_000)
    /// ~1K tokens or 120 lines, for the on-device model's 8K context.
    static let small = OutputCap(maxLines: 120, maxCharacters: 4_000)

    /// Keeps as many leading lines as fit. Returns them and how many were dropped.
    func fit(_ lines: some Collection<String>, maxLines: Int? = nil) -> (kept: [String], dropped: Int) {
        let lineLimit = min(maxLines ?? self.maxLines, self.maxLines)
        var kept: [String] = []
        var characters = 0
        for line in lines {
            guard kept.count < lineLimit, characters + line.count + 1 <= maxCharacters else { break }
            kept.append(line)
            characters += line.count + 1
        }
        return (kept, lines.count - kept.count)
    }
}

/// A session's current `OutputCap`, shared by its tools.
final class OutputCapSetting: Sendable {
    private let value: OSAllocatedUnfairLock<OutputCap>

    init(_ cap: OutputCap) {
        value = OSAllocatedUnfairLock(initialState: cap)
    }

    var current: OutputCap {
        value.withLock { $0 }
    }

    func set(_ cap: OutputCap) {
        value.withLock { $0 = cap }
    }
}

extension String {
    var trimmingTrailingSlash: String {
        count > 1 && hasSuffix("/") ? String(dropLast()) : self
    }

    /// Splits into lines, without a phantom empty line after a trailing newline.
    var lines: [String] {
        var lines = split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        if lines.last == "" {
            lines.removeLast()
        }
        return lines
    }
}
