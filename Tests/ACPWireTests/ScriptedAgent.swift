import ACPWire
import Foundation

/// A deterministic stand-in for FMAgent. Each prompt's first text block picks a script:
///
/// - `hello`: streams two message chunks, ends the turn.
/// - `edit`: reads a file through the client, asks permission, writes it if allowed.
/// - `wait`: streams one chunk, then waits for `session/cancel`.
/// - anything else: describes the prompt's content blocks in one chunk.
actor ScriptedAgent: ACPAgent {
    private let client: any ACPClient
    private var nextToolCall = 1
    private var cancelRequested: Set<SessionID> = []
    private var cancelWaiters: [SessionID: CheckedContinuation<Void, Never>] = [:]

    init(client: any ACPClient) {
        self.client = client
    }

    func initialize(_ request: InitializeRequest) -> InitializeResponse {
        InitializeResponse(
            protocolVersion: 1,
            agentCapabilities: AgentCapabilities(
                loadSession: true,
                promptCapabilities: PromptCapabilities(image: false, audio: false, embeddedContext: true),
                sessionCapabilities: SessionCapabilities(resume: true, close: true)
            ),
            authMethods: [
                AuthMethod(
                    id: "apple-account",
                    name: "Apple Account (Private Cloud Compute)",
                    description: "Requires Apple Intelligence and an iCloud sign-in on this Mac."
                )
            ],
            agentInfo: Implementation(name: "fm-acp", title: "Foundation Models", version: "0.1.0")
        )
    }

    func authenticate(_ request: AuthenticateRequest) throws {
        guard request.methodId == "apple-account" else {
            throw ACPError.invalidParams("unknown auth method \"\(request.methodId)\"")
        }
    }

    func newSession(_ request: NewSessionRequest) throws -> NewSessionResponse {
        if request.cwd == "/needs-auth" {
            throw ACPError.authRequired()
        }
        return NewSessionResponse(
            sessionId: "sess-1",
            modes: SessionModeState(
                currentModeId: "light",
                availableModes: [
                    SessionMode(id: "light", name: "Light", description: "Faster answers"),
                    SessionMode(id: "deep", name: "Deep", description: "More reasoning"),
                ]
            )
        )
    }

    /// Loads `sess-1` only, replaying one exchange before responding.
    func loadSession(_ request: LoadSessionRequest) async throws -> LoadSessionResponse {
        guard request.sessionId == "sess-1" else {
            throw ACPError(code: -32002, message: "Unknown session \(request.sessionId)")
        }
        await client.sessionUpdate(.userMessageChunk(.text("hello")), session: "sess-1")
        await client.sessionUpdate(.recorded(["sessionUpdate": "agent_message_chunk", "content": ["type": "text", "text": "Hello there."]]), session: "sess-1")
        return LoadSessionResponse(
            modes: SessionModeState(
                currentModeId: "light",
                availableModes: [
                    SessionMode(id: "light", name: "Light", description: "Faster answers"),
                    SessionMode(id: "deep", name: "Deep", description: "More reasoning"),
                ]
            ))
    }

    /// Resumes `sess-1` only; anything else is unknown.
    func resumeSession(_ request: ResumeSessionRequest) throws -> ResumeSessionResponse {
        guard request.sessionId == "sess-1" else {
            throw ACPError(code: -32002, message: "Unknown session \(request.sessionId)")
        }
        return ResumeSessionResponse(
            modes: SessionModeState(
                currentModeId: "deep",
                availableModes: [
                    SessionMode(id: "light", name: "Light", description: "Faster answers"),
                    SessionMode(id: "deep", name: "Deep", description: "More reasoning"),
                ]
            ))
    }

    func closeSession(_ request: CloseSessionRequest) {}

    func setMode(_ request: SetSessionModeRequest) throws {
        guard ["light", "deep"].contains(request.modeId) else {
            throw ACPError.invalidParams("unknown mode \"\(request.modeId)\"")
        }
    }

    /// Accepts `model` = `pcc` or `system`; the reasoning option only exists for `pcc`.
    func setConfigOption(_ request: SetSessionConfigOptionRequest) throws -> SetSessionConfigOptionResponse {
        guard request.configId == "model", ["pcc", "system"].contains(request.value) else {
            throw ACPError.invalidParams("unknown value \"\(request.value)\" for \"\(request.configId)\"")
        }
        var options = [
            SessionConfigOption(
                id: "model",
                name: "Model",
                category: "model",
                currentValue: request.value,
                options: [
                    SessionConfigSelectOption(value: "pcc", name: "PCC"),
                    SessionConfigSelectOption(value: "system", name: "System"),
                ]
            )
        ]
        if request.value == "pcc" {
            options.append(
                SessionConfigOption(
                    id: "mode",
                    name: "Reasoning",
                    category: "mode",
                    currentValue: "light",
                    options: [SessionConfigSelectOption(value: "light", name: "Light"), SessionConfigSelectOption(value: "deep", name: "Deep")]
                ))
        }
        return SetSessionConfigOptionResponse(configOptions: options)
    }

    func prompt(_ request: PromptRequest) async throws -> PromptResponse {
        let session = request.sessionId
        cancelRequested.remove(session)

        let firstText = request.prompt.lazy.compactMap { block -> String? in
            if case .text(let text) = block { text } else { nil }
        }.first

        switch firstText {
        case "hello":
            await say("Hello", in: session)
            await say(" there.", in: session)
            return PromptResponse(stopReason: .endTurn)
        case "edit":
            return try await edit(in: session)
        case "wait":
            await say("Working…", in: session)
            await waitForCancel(session)
            return PromptResponse(stopReason: .cancelled)
        default:
            await say(describe(request.prompt), in: session)
            return PromptResponse(stopReason: .endTurn)
        }
    }

    func cancel(_ notification: CancelNotification) {
        cancelRequested.insert(notification.sessionId)
        cancelWaiters.removeValue(forKey: notification.sessionId)?.resume()
    }

    // MARK: - Scripts

    private func edit(in session: SessionID) async throws -> PromptResponse {
        let id = ToolCallID("call-\(nextToolCall)")
        nextToolCall += 1
        let path = "/p/main.swift"

        await client.sessionUpdate(
            .toolCall(
                ToolCall(
                    toolCallId: id,
                    title: "Edit main.swift",
                    kind: .edit,
                    status: .pending,
                    locations: [ToolCallLocation(path: path, line: 1)],
                    rawInput: .object(["path": "main.swift", "old_string": "a", "new_string": "b"])
                )), session: session)

        let oldText = try await client.readTextFile(ReadTextFileRequest(sessionId: session, path: path))
        let newText = oldText.replacingOccurrences(of: "a", with: "b")
        let diff = ToolCallContent.diff(Diff(path: path, oldText: oldText, newText: newText))

        let outcome = try await client.requestPermission(
            RequestPermissionRequest(
                sessionId: session,
                toolCall: ToolCallUpdate(toolCallId: id, content: [diff]),
                options: [
                    PermissionOption(optionId: "allow_once", name: "Allow", kind: .allowOnce),
                    PermissionOption(optionId: "allow_always", name: "Always Allow", kind: .allowAlways),
                    PermissionOption(optionId: "reject_once", name: "Reject", kind: .rejectOnce),
                ]
            ))

        switch outcome {
        case .cancelled:
            return PromptResponse(stopReason: .cancelled)
        case .selected(let optionId) where optionId.hasPrefix("reject"):
            await client.sessionUpdate(.toolCallUpdate(ToolCallUpdate(toolCallId: id, status: .failed)), session: session)
            await say("The user rejected this edit.", in: session)
            return PromptResponse(stopReason: .endTurn)
        case .selected:
            await client.sessionUpdate(.toolCallUpdate(ToolCallUpdate(toolCallId: id, status: .inProgress)), session: session)
            try await client.writeTextFile(WriteTextFileRequest(sessionId: session, path: path, content: newText))
            await client.sessionUpdate(
                .toolCallUpdate(ToolCallUpdate(toolCallId: id, status: .completed, content: [diff])),
                session: session
            )
            return PromptResponse(stopReason: .endTurn)
        }
    }

    private func waitForCancel(_ session: SessionID) async {
        if cancelRequested.contains(session) { return }
        await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                cancelWaiters[session] = continuation
            }
        } onCancel: {
            Task { await self.cancel(CancelNotification(sessionId: session)) }
        }
    }

    private func say(_ text: String, in session: SessionID) async {
        await client.sessionUpdate(.agentMessageChunk(.text(text)), session: session)
    }

    private func describe(_ blocks: [ContentBlock]) -> String {
        blocks.map { block in
            switch block {
            case .text(let text): "text(\(text))"
            case .resource(let resource):
                switch resource.resource {
                case .text(let uri, let text, _): "resource(\(uri), \(text.count) chars)"
                case .blob(let uri, _, _): "blob(\(uri))"
                }
            case .resourceLink(let link): "resource_link(\(link.uri))"
            case .unsupported(let type): "unsupported(\(type))"
            }
        }.joined(separator: ", ")
    }
}
