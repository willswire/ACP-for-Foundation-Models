import Foundation

/// What the agent implements. `ACPConnection` decodes each incoming request,
/// calls the matching method, and encodes the result (or thrown `ACPError`) as the response.
///
/// Requests are dispatched concurrently and in arrival order, so `cancel` can
/// arrive while `prompt` is still running.
public protocol ACPAgent: Sendable {
    func initialize(_ request: InitializeRequest) async throws -> InitializeResponse
    func authenticate(_ request: AuthenticateRequest) async throws
    func newSession(_ request: NewSessionRequest) async throws -> NewSessionResponse
    /// Restores a session from an earlier process and replays its conversation;
    /// every `sessionUpdate` awaited before returning precedes the response. Only
    /// called if `initialize` advertised `loadSession`.
    func loadSession(_ request: LoadSessionRequest) async throws -> LoadSessionResponse
    /// Restores a session from an earlier process without replaying it. Only called if `initialize`
    /// advertised `sessionCapabilities.resume`.
    func resumeSession(_ request: ResumeSessionRequest) async throws -> ResumeSessionResponse
    /// Cancels any running turn and frees the session's resources. Closing an unknown
    /// session succeeds. Only called if `initialize` advertised `sessionCapabilities.close`.
    func closeSession(_ request: CloseSessionRequest) async throws
    func setMode(_ request: SetSessionModeRequest) async throws
    /// Changes one config option and returns them all, since one change can change others.
    func setConfigOption(_ request: SetSessionConfigOptionRequest) async throws -> SetSessionConfigOptionResponse
    /// Returns once the turn is over. Every `sessionUpdate` awaited before returning
    /// is written to the client before this response.
    func prompt(_ request: PromptRequest) async throws -> PromptResponse
    func cancel(_ notification: CancelNotification) async
}

/// What the agent may call back into. Implemented by `ACPConnection`.
public protocol ACPClient: Sendable {
    /// Sends a `session/update` notification. Returns once it's written.
    func sessionUpdate(_ update: SessionUpdate, session: SessionID) async
    /// Sends `session/request_permission` and waits for the user's choice.
    func requestPermission(_ request: RequestPermissionRequest) async throws -> RequestPermissionOutcome
    /// Sends `fs/read_text_file`. Only valid if the client advertised `fs.readTextFile`.
    func readTextFile(_ request: ReadTextFileRequest) async throws -> String
    /// Sends `fs/write_text_file`. Only valid if the client advertised `fs.writeTextFile`.
    func writeTextFile(_ request: WriteTextFileRequest) async throws
    /// Sends `terminal/create` and returns the new terminal's ID; the command keeps
    /// running in the client. Only valid if the client advertised `terminal`.
    func createTerminal(_ request: CreateTerminalRequest) async throws -> TerminalID
    /// Sends `terminal/output`: the output so far, and the exit status once it has exited.
    func terminalOutput(_ request: TerminalRequest) async throws -> TerminalOutput
    /// Sends `terminal/wait_for_exit` and waits for the command to end.
    func waitForTerminalExit(_ request: TerminalRequest) async throws -> TerminalExitStatus
    /// Sends `terminal/kill`; the terminal stays valid until released.
    func killTerminal(_ request: TerminalRequest) async throws
    /// Sends `terminal/release`, killing the command if it's still running.
    func releaseTerminal(_ request: TerminalRequest) async throws
}
