import ACPWire
import Foundation
import os

/// What the client showed for each session, kept so `session/load` can replay it.
///
/// Wraps the real client: every `sessionUpdate` is recorded and then sent. Streamed
/// text is joined into one chunk per message, and live-only updates (compaction
/// progress, mode changes, context usage) are left out, since replaying them would be noise.
final class SessionHistory: ACPClient, Sendable {
    private let client: any ACPClient
    private let histories = OSAllocatedUnfairLock(initialState: [SessionID: [SessionUpdate]]())
    /// The latest output of each terminal. A replayed thread runs in a new process where
    /// the terminal IDs mean nothing, so the history keeps the output as text instead.
    private let terminalOutputs = OSAllocatedUnfairLock(initialState: [TerminalID: String]())

    init(client: any ACPClient) {
        self.client = client
    }

    /// Records what the user sent; the client already shows it, so nothing is sent.
    func recordPrompt(_ blocks: [ContentBlock], session: SessionID) {
        histories.withLock { histories in
            for block in blocks {
                if case .unsupported = block { continue }
                Self.append(.userMessageChunk(block), to: &histories[session, default: []])
            }
        }
    }

    /// The session's history so far, as the JSON each update was sent as.
    func entries(for session: SessionID) -> [JSONValue] {
        let updates = histories.withLock { $0[session] ?? [] }
        return updates.compactMap { try? JSONValue(encoding: $0) }
    }

    /// Starts a session's history from saved entries, replacing anything recorded.
    func restore(_ entries: [JSONValue], session: SessionID) {
        histories.withLock { $0[session] = entries.map(SessionUpdate.recorded) }
    }

    func forget(_ session: SessionID) {
        histories.withLock { $0[session] = nil }
    }

    /// Sends a session's history to the client, for `session/load`.
    func replay(_ session: SessionID) async {
        for update in histories.withLock({ $0[session] ?? [] }) {
            await client.sessionUpdate(update, session: session)
        }
    }

    /// Adds `update` to `history`, joining it onto the last entry if both are text of
    /// the same kind, and dropping updates that only matter live.
    static func append(_ update: SessionUpdate, to history: inout [SessionUpdate]) {
        switch (history.last, update) {
        case (_, .compactionUpdate), (_, .currentModeUpdate), (_, .configOptionUpdate), (_, .usageUpdate):
            return
        case (.userMessageChunk(.text(let earlier))?, .userMessageChunk(.text(let more))):
            history[history.count - 1] = .userMessageChunk(.text(earlier + more))
        case (.agentMessageChunk(.text(let earlier))?, .agentMessageChunk(.text(let more))):
            history[history.count - 1] = .agentMessageChunk(.text(earlier + more))
        case (.agentThoughtChunk(.text(let earlier))?, .agentThoughtChunk(.text(let more))):
            history[history.count - 1] = .agentThoughtChunk(.text(earlier + more))
        default:
            history.append(update)
        }
    }

    // MARK: - ACPClient

    func sessionUpdate(_ update: SessionUpdate, session: SessionID) async {
        let outputs = terminalOutputs.withLock { $0 }
        let recorded = Self.replacingTerminals(in: update, with: outputs)
        histories.withLock { Self.append(recorded, to: &$0[session, default: []]) }
        await client.sessionUpdate(update, session: session)
    }

    /// Swaps each terminal in a tool call's content for its output as a code block,
    /// or drops it if there's no output yet.
    static func replacingTerminals(in update: SessionUpdate, with outputs: [TerminalID: String]) -> SessionUpdate {
        func replace(_ content: [ToolCallContent]?) -> [ToolCallContent]? {
            content?.compactMap { item in
                guard case .terminal(let id) = item else { return item }
                guard let output = outputs[id] else { return nil }
                return .content(.text("```\n\(output.trimmingCharacters(in: .newlines))\n```"))
            }
        }
        switch update {
        case .toolCall(var call):
            call.content = replace(call.content)
            return .toolCall(call)
        case .toolCallUpdate(var call):
            call.content = replace(call.content)
            return .toolCallUpdate(call)
        default:
            return update
        }
    }

    func requestPermission(_ request: RequestPermissionRequest) async throws -> RequestPermissionOutcome {
        try await client.requestPermission(request)
    }

    func readTextFile(_ request: ReadTextFileRequest) async throws -> String {
        try await client.readTextFile(request)
    }

    func writeTextFile(_ request: WriteTextFileRequest) async throws {
        try await client.writeTextFile(request)
    }

    func createTerminal(_ request: CreateTerminalRequest) async throws -> TerminalID {
        try await client.createTerminal(request)
    }

    func terminalOutput(_ request: TerminalRequest) async throws -> TerminalOutput {
        let output = try await client.terminalOutput(request)
        terminalOutputs.withLock { $0[request.terminalId] = RunCommandTool.stripEscapes(output.output) }
        return output
    }

    func waitForTerminalExit(_ request: TerminalRequest) async throws -> TerminalExitStatus {
        try await client.waitForTerminalExit(request)
    }

    func killTerminal(_ request: TerminalRequest) async throws {
        try await client.killTerminal(request)
    }

    func releaseTerminal(_ request: TerminalRequest) async throws {
        try await client.releaseTerminal(request)
    }
}
