import ACPWire
import Foundation

/// Builds a session's instructions: the base instructions plus the project's
/// `AGENTS.md`, read once when the session starts.
enum SessionInstructions {
    /// Rough cap for `AGENTS.md`: ~2K tokens at ~4 characters per token.
    static let agentsFileCharacterLimit = 8_000

    private static let log = Log(category: "instructions")

    static func make(cwd: String, toolNames: Set<String>) -> String {
        var sections = [base(cwd: cwd, toolNames: toolNames)]
        if let agents = agentsFile(in: cwd) {
            sections.append(
                """
                The project's AGENTS.md follows. Follow it unless the user says otherwise.

                \(agents)
                """)
        }
        return sections.joined(separator: "\n\n")
    }

    private static func base(cwd: String, toolNames: Set<String>) -> String {
        var lines = [
            "You are a coding assistant working inside the user's project in the Zed editor. The project root is \(cwd)."
        ]
        // Only describe tools the session actually has, so the model never reaches for a missing one.
        if toolNames.contains("read_file") || toolNames.contains("search") {
            lines.append("Use the tools to look before you answer: read the files you need, search when you don't know where something is.")
        }
        if toolNames.contains("edit_file") {
            lines.append("Make changes with `edit_file`, replacing the smallest unique span that does the job; use `write_file` only for new files.")
            lines.append("If the user rejects a change, don't retry it; ask what they'd like instead.")
        }
        if toolNames.contains("run_command") {
            lines.append("Use `run_command` for shell commands such as git, builds, and tests, not to read or edit files; the user approves each command.")
        }
        lines.append("Keep answers short and specific to this codebase.")
        if !toolNames.isEmpty {
            lines.append("When a tool result says it was truncated, read a narrower range rather than guessing.")
        }
        lines.append("If you're unsure what the user wants, ask one question.")
        return lines.joined(separator: " ")
    }

    /// The contents of `<cwd>/AGENTS.md`, truncated at a line boundary if it's too long.
    private static func agentsFile(in cwd: String) -> String? {
        // Read from disk (the client doesn't know the session yet), so it takes a folder grant.
        guard FolderGrants.covers(cwd) else { return nil }
        let url = URL(filePath: cwd, directoryHint: .isDirectory).appending(path: "AGENTS.md")
        guard let text = try? String(contentsOf: url, encoding: .utf8) else {
            return nil
        }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        guard trimmed.count > agentsFileCharacterLimit else {
            log.info("loaded AGENTS.md (\(trimmed.count) characters)")
            return trimmed
        }
        var kept = String(trimmed.prefix(agentsFileCharacterLimit))
        if let lastNewline = kept.lastIndex(of: "\n") {
            kept = String(kept[..<lastNewline])
        }
        log.info("loaded AGENTS.md truncated to \(kept.count) of \(trimmed.count) characters")
        return kept + "\n[AGENTS.md truncated]"
    }
}
