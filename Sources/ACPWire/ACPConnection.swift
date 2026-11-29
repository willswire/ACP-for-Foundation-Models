import Foundation

/// Owns the stdio transport: newline-delimited JSON-RPC 2.0 framing, routing of
/// incoming requests to an `ACPAgent`, and the `ACPClient` side (requests the agent
/// sends to the client, matched to their responses).
public final class ACPConnection: Sendable {
    private let input: FileHandle
    private let state: ConnectionState
    private let agent: any ACPAgent
    private let log = Log(category: "wire")

    /// - Parameter agent: Builds the agent, given the client it may call back into.
    public init(input: FileHandle, output: FileHandle, agent makeAgent: (any ACPClient) -> any ACPAgent) {
        self.input = input
        self.state = ConnectionState(output: output)
        self.agent = makeAgent(PeerClient(state: state))
    }

    /// Reads messages until `input` reaches end of file, then cancels in-flight
    /// requests, waits for their handlers to finish, and returns.
    public func run() async throws {
        // A closed stdout must surface as a write error, not kill the process.
        signal(SIGPIPE, SIG_IGN)

        var readError: (any Error)?
        await withDiscardingTaskGroup { group in
            do {
                for try await line in LineReader.lines(from: input) {
                    await handle(line: line, group: &group)
                }
            } catch {
                readError = error
            }
            log.info("input closed; cancelling in-flight requests")
            // No response can arrive any more: fail outstanding client requests now so
            // handlers waiting on them can finish, then cancel the handlers themselves.
            await state.failAllPending()
            group.cancelAll()
        }
        if let readError {
            throw readError
        }
    }

    // MARK: - Incoming

    private func handle(line: Data, group: inout DiscardingTaskGroup) async {
        var line = line
        if line.last == UInt8(ascii: "\r") {
            line.removeLast()
        }
        if line.allSatisfy({ $0 == UInt8(ascii: " ") || $0 == UInt8(ascii: "\t") }) {
            return
        }

        let json: JSONValue
        do {
            json = try JSONCoding.decoder.decode(JSONValue.self, from: line)
        } catch {
            log.error("unparseable input line (\(line.count) bytes)")
            await state.write(OutgoingError(id: nil, error: .parseError()))
            return
        }

        let message: IncomingMessage
        do {
            message = try IncomingMessage.classify(json)
        } catch {
            log.error("invalid message: \(error.error.message)")
            await state.write(OutgoingError(id: error.id, error: error.error))
            return
        }

        switch message {
        case .request(let id, let method, let params):
            log.debug("→ request \(id) \(method)")
            // Immediate tasks start synchronously, so handlers begin in arrival order.
            group.addImmediateTask {
                await self.dispatch(id: id, method: method, params: params)
            }
        case .notification(let method, let params):
            log.debug("→ notification \(method)")
            group.addImmediateTask {
                await self.dispatch(notification: method, params: params)
            }
        case .response(let id, let result):
            log.debug("→ response \(id)")
            await state.resolve(id: id, with: result)
        }
    }

    private func dispatch(id: RequestID, method: String, params: JSONValue?) async {
        let params = params ?? .object([:])
        do {
            switch method {
            case "initialize":
                let response = try await agent.initialize(params.decode())
                await state.write(OutgoingResult(id: id, result: response))
            case "authenticate":
                try await agent.authenticate(params.decode())
                await state.write(OutgoingResult(id: id, result: EmptyObject()))
            case "session/new":
                let response = try await agent.newSession(params.decode())
                await state.write(OutgoingResult(id: id, result: response))
            case "session/load":
                let response = try await agent.loadSession(params.decode())
                await state.write(OutgoingResult(id: id, result: response))
            case "session/resume":
                let response = try await agent.resumeSession(params.decode())
                await state.write(OutgoingResult(id: id, result: response))
            case "session/close":
                try await agent.closeSession(params.decode())
                await state.write(OutgoingResult(id: id, result: EmptyObject()))
            case "session/set_mode":
                try await agent.setMode(params.decode())
                await state.write(OutgoingResult(id: id, result: EmptyObject()))
            case "session/set_config_option":
                let response = try await agent.setConfigOption(params.decode())
                await state.write(OutgoingResult(id: id, result: response))
            case "session/prompt":
                let response = try await agent.prompt(params.decode())
                await state.write(OutgoingResult(id: id, result: response))
            default:
                throw ACPError.methodNotFound(method)
            }
        } catch let error as ACPError {
            await state.write(OutgoingError(id: id, error: error))
        } catch let error as DecodingError {
            await state.write(OutgoingError(id: id, error: .invalidParams(error.readableDescription)))
        } catch is CancellationError {
            await state.write(OutgoingError(id: id, error: ACPError(code: -32800, message: "Request cancelled")))
        } catch {
            log.error("\(method) failed: \(error)")
            await state.write(OutgoingError(id: id, error: .internalError(String(describing: error))))
        }
    }

    private func dispatch(notification method: String, params: JSONValue?) async {
        switch method {
        case "session/cancel":
            do {
                await agent.cancel(try (params ?? .object([:])).decode())
            } catch {
                log.error("ignoring malformed session/cancel: \(error)")
            }
        default:
            // Unknown notifications (including `$/cancel_request`) are ignored, per JSON-RPC.
            log.debug("ignoring notification \(method)")
        }
    }
}

// MARK: - State

/// Serializes writes to the output and tracks requests awaiting a response.
private actor ConnectionState {
    private let output: FileHandle
    private var nextID = 0
    private var pending: [RequestID: CheckedContinuation<JSONValue, any Error>] = [:]
    private let log = Log(category: "wire")

    init(output: FileHandle) {
        self.output = output
    }

    func write(_ message: some Encodable) {
        do {
            var data = try JSONCoding.encoder.encode(message)
            data.append(UInt8(ascii: "\n"))
            try output.write(contentsOf: data)
        } catch {
            log.error("failed to write message: \(error)")
        }
    }

    /// Sends a request to the client and waits for its response.
    /// Throws `CancellationError` if the calling task is cancelled first.
    func request(method: String, params: some Encodable & Sendable) async throws -> JSONValue {
        try Task.checkCancellation()
        let id = RequestID.int(nextID)
        nextID += 1
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                pending[id] = continuation
                log.debug("← request \(id) \(method)")
                write(OutgoingRequest(id: id, method: method, params: params))
            }
        } onCancel: {
            Task { await self.resolve(id: id, with: .failure(CancellationError())) }
        }
    }

    func resolve(id: RequestID, with result: Result<JSONValue, some Error>) {
        guard let continuation = pending.removeValue(forKey: id) else {
            log.debug("response \(id) matches no pending request; ignoring")
            return
        }
        continuation.resume(with: result.mapError { $0 as any Error })
    }

    /// Fails every outstanding request; called when the connection closes.
    func failAllPending() {
        let waiting = pending
        pending.removeAll()
        for continuation in waiting.values {
            continuation.resume(throwing: ACPError.internalError("Connection closed"))
        }
    }
}

// MARK: - Client

private struct PeerClient: ACPClient {
    let state: ConnectionState

    func sessionUpdate(_ update: SessionUpdate, session: SessionID) async {
        await state.write(
            OutgoingNotification(
                method: "session/update",
                params: SessionNotification(sessionId: session, update: update)
            ))
    }

    func requestPermission(_ request: RequestPermissionRequest) async throws -> RequestPermissionOutcome {
        let response = try await state.request(method: "session/request_permission", params: request)
        return try response.decode(as: RequestPermissionResponse.self).outcome
    }

    func readTextFile(_ request: ReadTextFileRequest) async throws -> String {
        let response = try await state.request(method: "fs/read_text_file", params: request)
        return try response.decode(as: ReadTextFileResponse.self).content
    }

    func writeTextFile(_ request: WriteTextFileRequest) async throws {
        _ = try await state.request(method: "fs/write_text_file", params: request)
    }

    func createTerminal(_ request: CreateTerminalRequest) async throws -> TerminalID {
        let response = try await state.request(method: "terminal/create", params: request)
        return try response.decode(as: CreateTerminalResponse.self).terminalId
    }

    func terminalOutput(_ request: TerminalRequest) async throws -> TerminalOutput {
        try await state.request(method: "terminal/output", params: request).decode(as: TerminalOutput.self)
    }

    func waitForTerminalExit(_ request: TerminalRequest) async throws -> TerminalExitStatus {
        try await state.request(method: "terminal/wait_for_exit", params: request).decode(as: TerminalExitStatus.self)
    }

    func killTerminal(_ request: TerminalRequest) async throws {
        _ = try await state.request(method: "terminal/kill", params: request)
    }

    func releaseTerminal(_ request: TerminalRequest) async throws {
        _ = try await state.request(method: "terminal/release", params: request)
    }
}

// MARK: - Helpers

extension DecodingError {
    /// A short, human-readable reason, e.g. `missing field "cwd"`.
    var readableDescription: String {
        func path(_ context: Context, appending key: (any CodingKey)? = nil) -> String {
            let keys = context.codingPath + (key.map { [$0] } ?? [])
            return keys.map { $0.intValue.map(String.init) ?? $0.stringValue }.joined(separator: ".")
        }
        switch self {
        case .keyNotFound(let key, let context):
            return "missing field \"\(path(context, appending: key))\""
        case .typeMismatch(_, let context), .valueNotFound(_, let context):
            return "wrong type for \"\(path(context))\""
        case .dataCorrupted(let context):
            return context.codingPath.isEmpty ? context.debugDescription : "invalid value for \"\(path(context))\""
        @unknown default:
            return String(describing: self)
        }
    }
}
