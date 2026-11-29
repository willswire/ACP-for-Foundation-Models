import ACPWire
import Foundation
import FoundationModels

/// Runs a shell command in the project root, after the user approves it. The command
/// runs in Zed's terminal (`terminal/create`), outside the app's sandbox, and Zed
/// shows its live output in the tool call.
struct RunCommandTool: Tool {
    let name = "run_command"
    let description = """
        Run a shell command in the project root, such as git status, git commit, a build, \
        or the tests, and get its output and exit code. The user approves each command. \
        Don't use it to read, search, or edit files; use the file tools for that.
        """

    let context: ToolContext

    /// Commands still running after this long are stopped.
    static let timeout = Duration.seconds(120)

    @Generable
    struct Arguments {
        @Guide(description: "The command line to run with /bin/sh, e.g. git status")
        var command: String
    }

    static let rejectionMessage = "The user declined to run this command. Do not retry it or a variation of it; tell the user and ask what they would like instead."

    func call(arguments: Arguments) async throws -> String {
        let command = arguments.command.trimmingCharacters(in: .whitespacesAndNewlines)
        return try await context.run(
            tool: name,
            title: command.isEmpty ? "Run command" : command,
            kind: .execute,
            rawInput: ["command": .string(arguments.command)],
            startsImmediately: false
        ) { call in
            guard !command.isEmpty else {
                throw ToolFailure("command is empty. Pass the command line to run, e.g. git status.")
            }
            let preview = [ToolCallContent.content(.text("Run in \(context.root.path):\n\n```sh\n\(command)\n```"))]
            guard try await call.requestPermission(showing: preview) == .allowed else {
                return ToolResult(text: Self.rejectionMessage, display: preview, status: .failed)
            }
            await call.start()
            try Task.checkCancellation()

            let terminal = try await context.client.createTerminal(
                CreateTerminalRequest(
                    sessionId: context.session,
                    command: "/bin/sh",
                    args: ["-c", command],
                    cwd: context.root.path,
                    outputByteLimit: context.outputCap.current.maxCharacters
                ))
            let request = TerminalRequest(sessionId: context.session, terminalId: terminal)
            await call.show([.terminal(terminal)])
            do {
                let exit = try await waitForExit(request)
                if exit == nil {
                    try await context.client.killTerminal(request)
                }
                let output = try await context.client.terminalOutput(request)
                await release(request)
                return Self.format(output, exit: exit ?? output.exitStatus, timedOut: exit == nil, terminal: terminal, cap: context.outputCap.current)
            } catch {
                // Releasing kills the command, so a cancelled turn stops it too.
                await release(request)
                throw error
            }
        }
    }

    /// Waits for the command to end; `nil` if it's still running after `timeout`.
    private func waitForExit(_ request: TerminalRequest) async throws -> TerminalExitStatus? {
        let client = context.client
        return try await withThrowingTaskGroup(of: TerminalExitStatus?.self) { group in
            group.addTask { try await client.waitForTerminalExit(request) }
            group.addTask {
                try await Task.sleep(for: Self.timeout)
                return nil
            }
            defer { group.cancelAll() }
            return try await group.next() ?? nil
        }
    }

    /// Releases the terminal even when the turn was cancelled: an unstructured task
    /// doesn't inherit the cancellation that would stop the request being sent.
    private func release(_ request: TerminalRequest) async {
        let client = context.client
        await Task {
            try? await client.releaseTerminal(request)
        }.value
    }

    /// What the model reads: how the command ended, then the end of its output
    /// (the tail holds the errors and the summary lines).
    static func format(_ output: TerminalOutput, exit: TerminalExitStatus?, timedOut: Bool, terminal: TerminalID, cap: OutputCap = .standard) -> ToolResult {
        let header: String
        var succeeded = false
        if timedOut {
            header = "The command was still running after \(timeout.components.seconds) seconds and was stopped."
        } else if let code = exit?.exitCode {
            header = "Exit code \(code)."
            succeeded = code == 0
        } else if let signal = exit?.signal {
            header = "The command was killed by \(signal)."
        } else {
            header = "The command ended."
        }

        let lines = stripEscapes(output.output).lines
        let (keptReversed, dropped) = cap.fit(lines.reversed())
        var text = header
        if lines.isEmpty {
            text += "\n(no output)"
        } else {
            if dropped > 0 || output.truncated {
                text += "\n[truncated: earlier output omitted; showing the last \(keptReversed.count) lines]"
            }
            text += "\n" + keptReversed.reversed().joined(separator: "\n")
        }
        return ToolResult(text: text, display: [.terminal(terminal)], status: succeeded ? .completed : .failed)
    }

    /// Removes ANSI escape sequences (colors, cursor movement) the model can't use.
    static func stripEscapes(_ text: String) -> String {
        text.replacing(/\u{1B}\[[0-9;?]*[ -\/]*[@-~]/, with: "")
    }
}
