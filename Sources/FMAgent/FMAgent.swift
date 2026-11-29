import ACPWire
import Foundation
import FoundationModels

/// The fm-acp agent: maps ACP sessions onto `LanguageModelSession`s backed by
/// Private Cloud Compute or the on-device model, chosen per session. All session
/// state lives in this actor; callers never see token budgets, compaction, quota,
/// or model availability.
public actor FMAgent: ACPAgent {
    static let authMethod = AuthMethod(
        id: "apple-account",
        name: "Apple Account (Private Cloud Compute)",
        description: "Requires Apple Intelligence and an iCloud sign-in on this Mac."
    )

    /// The real client, wrapped so every update is also kept for `session/load`.
    private let client: SessionHistory
    private let models = Models()
    private var clientCapabilities = ClientCapabilities()
    private var sessions: [SessionID: ChatSession] = [:]
    private var cachedContextSizes: [AgentModel: Int] = [:]
    private let store = SessionStore.default
    private let log = Log(category: "agent")

    public init(client: any ACPClient) {
        self.client = SessionHistory(client: client)
    }

    // MARK: - Setup

    public func initialize(_ request: InitializeRequest) -> InitializeResponse {
        clientCapabilities = request.clientCapabilities
        log.notice(
            "fm-acp \(Self.version) initialized by \(request.clientInfo?.name ?? "unknown client") (protocol \(request.protocolVersion), fs read \(request.clientCapabilities.fs.readTextFile), write \(request.clientCapabilities.fs.writeTextFile), terminal \(request.clientCapabilities.terminal), compaction \(request.clientCapabilities.compaction))"
        )
        return InitializeResponse(
            protocolVersion: 1,
            agentCapabilities: AgentCapabilities(
                loadSession: true,
                promptCapabilities: PromptCapabilities(image: false, audio: false, embeddedContext: true),
                sessionCapabilities: SessionCapabilities(resume: true, close: true)
            ),
            authMethods: [Self.authMethod],
            agentInfo: Implementation(name: "fm-acp", title: "Foundation Models", version: Self.version)
        )
    }

    public func authenticate(_ request: AuthenticateRequest) throws {
        guard request.methodId == Self.authMethod.id else {
            throw ACPError.invalidParams("unknown auth method \"\(request.methodId)\"")
        }
        if let problem = unavailabilityMessage {
            throw ACPError.authRequired(problem)
        }
    }

    /// Why no session can start: `nil` while either model is ready. Names PCC's
    /// problem, since the on-device model needs the same Apple Intelligence setup.
    private var unavailabilityMessage: String? {
        models.preferred == nil ? models.unavailabilityMessage(.pcc) : nil
    }

    public func newSession(_ request: NewSessionRequest) throws -> NewSessionResponse {
        try requireAvailability("session/new")
        store.prune(before: .now - SessionStore.retention)
        let id = SessionID(UUID().uuidString)
        let session = makeSession(id: id, cwd: request.cwd, saved: nil)
        log.notice("session \(id) created in \(request.cwd) on \(session.model.rawValue) with tools \(session.tools.map(\.name).joined(separator: ", "))")
        return NewSessionResponse(sessionId: id, modes: ReasoningMode.modeState(current: session.mode), configOptions: configOptions(session))
    }

    /// Reopens a conversation and replays what the client showed, so the thread
    /// reappears as it was.
    public func loadSession(_ request: LoadSessionRequest) async throws -> LoadSessionResponse {
        try requireAvailability("session/load")
        let session = restore(request.sessionId, cwd: request.cwd, method: "loaded")
        await client.replay(request.sessionId)
        await reportUsage(session, id: request.sessionId)
        return LoadSessionResponse(modes: ReasoningMode.modeState(current: session.mode), configOptions: configOptions(session))
    }

    /// Reopens a conversation without replaying it.
    public func resumeSession(_ request: ResumeSessionRequest) throws -> ResumeSessionResponse {
        try requireAvailability("session/resume")
        let session = restore(request.sessionId, cwd: request.cwd, method: "resumed")
        return ResumeSessionResponse(modes: ReasoningMode.modeState(current: session.mode), configOptions: configOptions(session))
    }

    /// The session for `id`: already open, restored from the `SessionStore`, or, if
    /// nothing was saved (or it's been pruned), a fresh one under the same ID whose
    /// next turn says the model has lost the earlier messages.
    private func restore(_ id: SessionID, cwd: String, method: String) -> ChatSession {
        if let session = sessions[id] {
            return session
        }
        let saved = store.load(id)
        let session = makeSession(id: id, cwd: cwd, saved: saved)
        if let saved {
            client.restore(saved.history, session: id)
        } else {
            session.notice = "_Earlier messages in this thread aren't available to the model, so it's starting fresh._\n\n"
        }
        log.notice(
            "session \(id) \(method) in \(cwd) on \(session.model.rawValue) (\(saved == nil ? "nothing saved; starting fresh" : "\(session.tokenCount) tokens, \(saved?.history.count ?? 0) history entries restored"))"
        )
        return session
    }

    public func closeSession(_ request: CloseSessionRequest) {
        client.forget(request.sessionId)
        guard let session = sessions.removeValue(forKey: request.sessionId) else { return }
        session.cancelRequested = true
        session.turn?.cancel()
        log.notice("session \(request.sessionId) closed")
    }

    private func save(_ session: ChatSession, id: SessionID) {
        store.save(session.saved(history: client.entries(for: id)), id: id)
        session.isSaved = true
    }

    private func requireAvailability(_ method: String) throws {
        if let problem = unavailabilityMessage {
            log.notice("\(method) refused: \(problem)")
            throw ACPError.authRequired(problem)
        }
    }

    /// Builds a session's tools and model session, from `saved` if there is one,
    /// and registers it under `id`.
    /// A saved session keeps its model unless that model isn't ready now; new
    /// sessions start on PCC when it's ready.
    private func makeSession(id: SessionID, cwd: String, saved: SavedSession?) -> ChatSession {
        let budget = TurnBudget()
        let preferred = models.preferred ?? .pcc
        var model = saved?.model.flatMap(AgentModel.init(rawValue:)) ?? preferred
        if models.unavailabilityMessage(model) != nil {
            model = preferred
        }
        let outputCap = OutputCapSetting(model.outputCap)
        let tools = makeTools(
            ToolContext(
                client: client,
                session: id,
                root: ProjectRoot(cwd: cwd),
                permissions: PermissionGate(),
                budget: budget,
                outputCap: outputCap
            ))
        let session: ChatSession
        if let saved {
            session = ChatSession(model: model, languageModel: models.languageModel(model), tools: tools, saved: saved, cwd: cwd, budget: budget, outputCap: outputCap)
        } else {
            let instructions = SessionInstructions.make(cwd: cwd, toolNames: Set(tools.map(\.name)))
            session = ChatSession(
                model: model, languageModel: models.languageModel(model), tools: tools, instructions: instructions, cwd: cwd, budget: budget, outputCap: outputCap)
        }
        sessions[id] = session
        return session
    }

    private func configOptions(_ session: ChatSession) -> [SessionConfigOption] {
        SessionConfig.options(model: session.model, mode: session.mode, models: models)
    }

    /// Tools that go through the client (file I/O, terminals) are offered only if it advertised them.
    private func makeTools(_ context: ToolContext) -> [any Tool] {
        var tools: [any Tool] = []
        if clientCapabilities.fs.readTextFile {
            tools.append(ReadFileTool(context: context))
        }
        tools.append(ListDirectoryTool(context: context))
        tools.append(SearchTool(context: context))
        if clientCapabilities.fs.readTextFile, clientCapabilities.fs.writeTextFile {
            tools.append(EditFileTool(context: context))
        }
        if clientCapabilities.fs.writeTextFile {
            tools.append(WriteFileTool(context: context))
        }
        if clientCapabilities.terminal {
            tools.append(RunCommandTool(context: context))
        }
        return tools
    }

    public func setMode(_ request: SetSessionModeRequest) throws {
        try setMode(request.modeId, in: request.sessionId)
    }

    public func setConfigOption(_ request: SetSessionConfigOptionRequest) async throws -> SetSessionConfigOptionResponse {
        let id = request.sessionId
        switch request.configId {
        case SessionConfig.modeID:
            try setMode(request.value, in: id)
        case SessionConfig.modelID:
            try await setModel(request.value, in: id)
        default:
            throw ACPError.invalidParams("unknown config option \"\(request.configId)\"")
        }
        return SetSessionConfigOptionResponse(configOptions: configOptions(try session(id)))
    }

    private func session(_ id: SessionID) throws -> ChatSession {
        guard let session = sessions[id] else {
            throw ACPError(code: -32002, message: "Unknown session \(id)")
        }
        return session
    }

    private func setMode(_ value: String, in id: SessionID) throws {
        let session = try session(id)
        guard let mode = ReasoningMode(rawValue: value) else {
            throw ACPError.invalidParams("unknown mode \"\(value)\"")
        }
        session.mode = mode
        if session.isSaved {
            save(session, id: id)
        }
        log.notice("session \(id) mode → \(mode.rawValue) (reasoning level \(String(describing: models.reasoningLevel(mode, for: session.model))))")
    }

    /// Moves the conversation to another model. The transcript carries over; if it's
    /// too long for the new model's context, the next turn compacts it first.
    private func setModel(_ value: String, in id: SessionID) async throws {
        let session = try session(id)
        guard let model = AgentModel(rawValue: value) else {
            throw ACPError.invalidParams("unknown model \"\(value)\"")
        }
        guard model != session.model else { return }
        if let problem = models.unavailabilityMessage(model) {
            throw ACPError.invalidParams(problem)
        }
        guard session.turn == nil else {
            throw ACPError.invalidRequest("Wait for the current response to finish before switching models.")
        }
        let previous = session.model
        session.switchModel(to: model, languageModel: models.languageModel(model), keepReasoning: models.supportsReasoning(model))
        if session.isSaved {
            save(session, id: id)
        }
        log.notice("session \(id) model \(previous.rawValue) → \(model.rawValue) at \(session.tokenCount) tokens")
        await reportUsage(session, id: id)
    }

    // MARK: - Turns

    public func prompt(_ request: PromptRequest) async throws -> PromptResponse {
        guard let session = sessions[request.sessionId] else {
            throw ACPError(code: -32002, message: "Unknown session \(request.sessionId)")
        }
        guard session.turn == nil else {
            throw ACPError.invalidRequest("A prompt is already running in this session")
        }

        let text = PromptText.make(from: request.prompt)
        client.recordPrompt(request.prompt, session: request.sessionId)
        await session.budget.reset()
        let turn = Task { try await self.runTurn(text, in: session, id: request.sessionId) }
        session.turn = turn
        session.cancelRequested = false
        defer { session.turn = nil }

        let stopReason: StopReason
        do {
            // The turn is its own task so `cancel` can reach it; forward cancellation of
            // this request too (e.g. the connection closing).
            stopReason = try await withTaskCancellationHandler {
                try await turn.value
            } onCancel: {
                turn.cancel()
            }
        } catch  where session.cancelRequested || error is CancellationError {
            // Per ACP, aborts surface as the `cancelled` stop reason, never as an error.
            stopReason = .cancelled
        } catch {
            // The turn may have streamed before failing (e.g. a network error), so the
            // meter would otherwise keep the previous turn's usage.
            await reportUsage(session, id: request.sessionId)
            throw error
        }
        let contextSize = await contextSize(session.model)
        let toolCalls = await session.budget.used
        if sessions[request.sessionId] === session {
            save(session, id: request.sessionId)
        }
        await reportUsage(session, id: request.sessionId)
        log.notice(
            "turn in \(request.sessionId) ended: \(stopReason.rawValue) (\(session.model.rawValue), mode \(session.mode.rawValue), \(session.tokenCount)/\(contextSize) tokens, \(session.lastReasoningTokens) reasoning, \(toolCalls) tool calls)"
        )
        return PromptResponse(stopReason: stopReason)
    }

    public func cancel(_ notification: CancelNotification) {
        guard let session = sessions[notification.sessionId], let turn = session.turn else {
            return
        }
        log.info("cancelling turn in \(notification.sessionId)")
        session.cancelRequested = true
        turn.cancel()
    }

    /// One turn: quota and budget checks, then the model response streamed as
    /// `agent_message_chunk`s (and `agent_thought_chunk`s for any visible reasoning).
    private func runTurn(_ text: String, in session: ChatSession, id: SessionID) async throws -> StopReason {
        await waitUntilIdle(session)

        if let notice = session.notice {
            session.notice = nil
            await say(notice, in: id)
        }

        if session.model == .pcc, let message = quotaExhaustedMessage() {
            log.notice("prompt in \(id) skipped: quota limit reached")
            await say(message, in: id)
            return .endTurn
        }

        let contextSize = await contextSize(session.model)
        if Double(session.tokenCount) >= Double(contextSize) * Compactor.threshold {
            try await compact(session, id: id, contextSize: contextSize)
        }

        let stream = session.languageModelSession.streamResponse(
            to: text,
            contextOptions: ContextOptions(reasoningLevel: models.reasoningLevel(session.mode, for: session.model))
        )
        var sent = ""
        var sentThought = ""
        var lastEntries: ArraySlice<Transcript.Entry> = []
        defer { Self.logReasoning(in: lastEntries, id: id) }
        do {
            for try await snapshot in stream {
                try Task.checkCancellation()
                session.tokenCount = snapshot.usage.totalTokenCount
                session.lastReasoningTokens = snapshot.usage.output.reasoningTokenCount
                lastEntries = snapshot.transcriptEntries

                let thought = Self.reasoningText(in: snapshot.transcriptEntries)
                if let delta = Self.delta(from: sentThought, to: thought) {
                    await client.sessionUpdate(.agentThoughtChunk(.text(delta)), session: id)
                    sentThought = thought
                }

                // Snapshots are cumulative; send only what's new since the last one.
                let full = snapshot.content
                if let delta = Self.delta(from: sent, to: full) {
                    await client.sessionUpdate(.agentMessageChunk(.text(delta)), session: id)
                    sent = full
                }
            }
        } catch {
            if session.cancelRequested || Self.isCancellation(error) {
                throw CancellationError()
            }
            let separator = sent.isEmpty || sent.hasSuffix("\n") ? "" : "\n\n"
            if Self.isTurnLimit(error) {
                await say(separator + "Stopped after \(TurnBudget.limit) tool calls in one turn. Say “continue” if you want me to keep going.", in: id)
                return .maxTurnRequests
            }
            log.error("model error in \(id): \(error)")
            let outcome = ModelFailure(error)
            if case LanguageModelError.contextSizeExceeded = error {
                // Make room now so the next prompt works.
                try await compact(session, id: id, contextSize: contextSize)
            }
            if let message = outcome.userMessage {
                await say(separator + message, in: id)
            }
            if let stopReason = outcome.stopReason {
                return stopReason
            }
            throw ACPError.internalError(outcome.userMessage ?? "The model request failed.")
        }
        // A cancelled stream may simply finish rather than throw.
        if session.cancelRequested || Task.isCancelled {
            throw CancellationError()
        }
        return .endTurn
    }

    // MARK: - Context budget

    /// Replaces the session's model session with a fresh one seeded with a summary,
    /// keeping the same tools (and so the same "always allowed" permissions).
    ///
    /// Clients that advertise `session.compaction` (ACP's native compaction UI) get
    /// `compaction_update`s: in progress while summarizing, then completed with the
    /// summary. Others get the one-line "Compacted conversation" message instead.
    private func compact(_ session: ChatSession, id: SessionID, contextSize: Int) async throws {
        let before = session.tokenCount
        let native = clientCapabilities.compaction
        session.compactions += 1
        let compactionID = "compaction-\(session.compactions)"
        if native {
            await client.sessionUpdate(.compactionUpdate(compactionId: compactionID, status: .inProgress), session: id)
        }

        let summary: String?
        do {
            summary = try await Compactor.summarize(
                session.languageModelSession.transcript,
                model: models.languageModel(session.model),
                reasoningLevel: models.reasoningLevel(.light, for: session.model),
                contextSize: contextSize
            )
            try Task.checkCancellation()
        } catch {
            if native {
                await client.sessionUpdate(.compactionUpdate(compactionId: compactionID, status: .cancelled), session: id)
            }
            throw error
        }
        session.languageModelSession = ChatSession.makeLanguageModelSession(
            model: models.languageModel(session.model),
            tools: session.tools,
            instructions: Compactor.seededInstructions(base: session.instructions, summary: summary)
        )
        session.tokenCount = 0
        log.notice("compacted \(id) at \(before)/\(contextSize) tokens (\(summary == nil ? "no summary" : "summary kept"), \(native ? "compaction_update" : "message notice"))")

        if native {
            await client.sessionUpdate(
                .compactionUpdate(
                    compactionId: compactionID,
                    status: .completed,
                    summary: summary.map { [.text($0)] }
                ), session: id)
        } else {
            await say("_Compacted conversation._\n\n", in: id)
        }
    }

    /// Tells the client how full the session's context is, for its context meter.
    /// Skipped if, while the context size was looked up, the session was closed or
    /// moved to another model (whose own report is then the current one).
    private func reportUsage(_ session: ChatSession, id: SessionID) async {
        let model = session.model
        let size = await contextSize(model)
        guard sessions[id] === session, session.model == model else { return }
        await client.sessionUpdate(.usageUpdate(used: session.tokenCount, size: size), session: id)
    }

    /// The model's context size, cached; `FM_ACP_CONTEXT_SIZE` overrides it for testing.
    private func contextSize(_ model: AgentModel) async -> Int {
        if let override = DebugOverrides.contextSize {
            return override
        }
        if let cached = cachedContextSizes[model] {
            return cached
        }
        let size = await models.contextSize(model)
        cachedContextSizes[model] = size
        return size
    }

    // MARK: - Quota

    /// An explanation for the user if the PCC quota is used up; `nil` otherwise.
    private func quotaExhaustedMessage() -> String? {
        let quota = models.pcc.quotaUsage
        guard DebugOverrides.simulateQuotaExhausted || quota.isLimitReached else {
            return nil
        }
        var message = "You've reached your Private Cloud Compute usage limit, so I can't respond right now."
        if let resetDate = quota.resetDate {
            message += " It resets \(resetDate.formatted(.relative(presentation: .named)))."
        } else {
            message += " Try again later."
        }
        return message
    }

    // MARK: - Helpers

    private func say(_ text: String, in id: SessionID) async {
        await client.sessionUpdate(.agentMessageChunk(.text(text)), session: id)
    }

    /// The new text since `sent`, or `nil` if there's none. A snapshot that doesn't
    /// extend `sent` (e.g. a new segment after a tool call) is streamed as fresh text.
    private static func delta(from sent: String, to full: String) -> String? {
        let delta: String
        if full.utf8.starts(with: sent.utf8) {
            delta = String(decoding: full.utf8.dropFirst(sent.utf8.count), as: UTF8.self)
        } else {
            delta = (sent.isEmpty || full.isEmpty ? "" : "\n\n") + full
        }
        return delta.isEmpty ? nil : delta
    }

    /// Visible reasoning text in this response so far. PCC may expose only an opaque
    /// signature, in which case this stays empty and nothing is shown.
    private static func reasoningText(in entries: ArraySlice<Transcript.Entry>) -> String {
        entries.compactMap { entry -> String? in
            guard case .reasoning(let reasoning) = entry else { return nil }
            let text = reasoning.segments.compactMap { segment -> String? in
                if case .text(let text) = segment { text.content } else { nil }
            }.joined()
            return text.isEmpty ? nil : text
        }.joined(separator: "\n\n")
    }

    /// Debug aid: what reasoning, if any, the response carried.
    private static func logReasoning(in entries: ArraySlice<Transcript.Entry>, id: SessionID) {
        let reasoning = entries.compactMap { entry -> Transcript.Reasoning? in
            if case .reasoning(let reasoning) = entry { reasoning } else { nil }
        }
        let details = reasoning.map { "\($0.segments.count) segments, signature \($0.signature?.count ?? 0) bytes" }
        Log(category: "agent").debug("response in \(id): \(entries.count) entries, \(reasoning.count) reasoning [\(details.joined(separator: "; "))]")
    }

    /// Cancellation, possibly wrapped by the framework because a tool threw it
    /// (e.g. a permission prompt resolved as `cancelled`).
    private static func isCancellation(_ error: any Error) -> Bool {
        if error is CancellationError { return true }
        if let toolError = error as? LanguageModelSession.ToolCallError {
            return isCancellation(toolError.underlyingError)
        }
        return false
    }

    private static func isTurnLimit(_ error: any Error) -> Bool {
        if error is TurnBudget.Exhausted { return true }
        if let toolError = error as? LanguageModelSession.ToolCallError {
            return isTurnLimit(toolError.underlyingError)
        }
        return false
    }

    /// After a cancelled turn the framework may still be winding down its request;
    /// starting another one too early fails with `concurrentRequests`.
    private func waitUntilIdle(_ session: ChatSession) async {
        for _ in 0..<100 where session.languageModelSession.isResponding {
            try? await Task.sleep(for: .milliseconds(50))
        }
    }

    private static let version =
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.1.0"
}

/// Per-session state. Only touched from the `FMAgent` actor.
final class ChatSession {
    /// Replaced when the conversation is compacted.
    var languageModelSession: LanguageModelSession
    let tools: [any Tool]
    let instructions: String
    let cwd: String
    let budget: TurnBudget
    private(set) var model: AgentModel
    /// Shared with the tools, so their results shrink for a smaller model.
    let outputCap: OutputCapSetting
    /// Kept while the model can't reason, for when the session moves back to one that can.
    var mode = ReasoningMode.default
    /// Tokens in the transcript as of the last response.
    var tokenCount = 0
    var lastReasoningTokens = 0
    /// Compactions so far, for unique `compaction_update` IDs.
    var compactions = 0
    var turn: Task<StopReason, any Error>?
    var cancelRequested = false
    /// Whether the session has a file in the `SessionStore` to keep current.
    var isSaved = false
    /// Said at the start of the next turn.
    var notice: String?

    init(model: AgentModel, languageModel: any LanguageModel, tools: [any Tool], instructions: String, cwd: String, budget: TurnBudget, outputCap: OutputCapSetting) {
        self.model = model
        self.tools = tools
        self.instructions = instructions
        self.cwd = cwd
        self.budget = budget
        self.outputCap = outputCap
        languageModelSession = Self.makeLanguageModelSession(model: languageModel, tools: tools, instructions: instructions)
    }

    /// Restores a session saved by an earlier process. The transcript keeps the
    /// original instructions; the tools are rebuilt for `cwd` (the client's, which
    /// wins if the project moved), so "always allow" choices reset.
    init(model: AgentModel, languageModel: any LanguageModel, tools: [any Tool], saved: SavedSession, cwd: String, budget: TurnBudget, outputCap: OutputCapSetting) {
        self.model = model
        self.tools = tools
        self.instructions = saved.instructions
        self.cwd = cwd
        self.budget = budget
        self.outputCap = outputCap
        mode = ReasoningMode(rawValue: saved.mode) ?? .default
        tokenCount = saved.tokenCount
        isSaved = true
        let reasons = languageModel.capabilities.contains(.reasoning)
        languageModelSession = LanguageModelSession(
            model: languageModel,
            tools: tools,
            transcript: Self.transcript(saved.transcript, keepingReasoning: reasons)
        )
        languageModelSession.transcriptErrorHandlingPolicy = .preserveTranscript
    }

    /// Continues the same transcript on another model.
    func switchModel(to model: AgentModel, languageModel: any LanguageModel, keepReasoning: Bool) {
        self.model = model
        outputCap.set(model.outputCap)
        languageModelSession = LanguageModelSession(
            model: languageModel,
            tools: tools,
            transcript: Self.transcript(languageModelSession.transcript, keepingReasoning: keepReasoning)
        )
        languageModelSession.transcriptErrorHandlingPolicy = .preserveTranscript
    }

    /// A model that can't reason rejects a transcript holding another model's reasoning.
    static func transcript(_ transcript: Transcript, keepingReasoning: Bool) -> Transcript {
        guard !keepingReasoning else { return transcript }
        return Transcript(
            entries: transcript.filter { entry in
                if case .reasoning = entry { false } else { true }
            })
    }

    func saved(history: [JSONValue]) -> SavedSession {
        SavedSession(
            cwd: cwd,
            mode: mode.rawValue,
            model: model.rawValue,
            instructions: instructions,
            tokenCount: tokenCount,
            transcript: languageModelSession.transcript,
            history: history
        )
    }

    static func makeLanguageModelSession(model: any LanguageModel, tools: [any Tool], instructions: String) -> LanguageModelSession {
        let session = LanguageModelSession(model: model, tools: tools, instructions: instructions)
        // Keep a turn's prompt and tool results when it ends early (turn limit, cancel),
        // so "continue" has something to continue from.
        session.transcriptErrorHandlingPolicy = .preserveTranscript
        return session
    }
}
