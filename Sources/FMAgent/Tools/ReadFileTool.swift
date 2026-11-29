import ACPWire
import Foundation
import FoundationModels

/// Reads a text file through the client (`fs/read_text_file`), so it sees unsaved editor buffers.
struct ReadFileTool: Tool {
    let name = "read_file"
    let description = """
        Read a text file in the project, starting at startLine. Long files are truncated; \
        read the part you need with startLine and lineCount.
        """

    let context: ToolContext

    @Generable
    struct Arguments {
        @Guide(description: "Path of the file, relative to the project root")
        var path: String
        @Guide(description: "1-based line to start reading at. Defaults to 1.")
        var startLine: Int?
        @Guide(description: "Maximum number of lines to read. Defaults to as many as fit.")
        var lineCount: Int?
    }

    func call(arguments: Arguments) async throws -> String {
        let startLine = max(arguments.startLine ?? 1, 1)
        let cap = context.outputCap.current
        let lineCount = min(max(arguments.lineCount ?? cap.maxLines, 1), cap.maxLines)
        var rawInput: [String: JSONValue] = ["path": .string(arguments.path)]
        if let line = arguments.startLine { rawInput["startLine"] = .int(line) }
        if let count = arguments.lineCount { rawInput["lineCount"] = .int(count) }

        // Resolve before announcing so the title and location are accurate; an outside
        // path still gets a (failed) tool call so the user sees what was attempted.
        let location: ProjectRoot.Location
        do {
            location = try context.root.resolve(arguments.path)
        } catch {
            return try await context.run(tool: name, title: "Read \(arguments.path)", kind: .read, rawInput: .object(rawInput)) {
                throw error
            }
        }

        let title = startLine > 1 ? "Read \(location.relative) from line \(startLine)" : "Read \(location.relative)"
        return try await context.run(
            tool: name,
            title: title,
            kind: .read,
            locations: [ToolCallLocation(path: location.absolute, line: startLine)],
            rawInput: .object(rawInput)
        ) {
            let content = try await context.client.readTextFile(
                ReadTextFileRequest(
                    sessionId: context.session,
                    path: location.absolute,
                    line: startLine > 1 ? startLine : nil
                ))
            return Self.format(content, path: location.relative, startLine: startLine, lineCount: lineCount, cap: cap)
        }
    }

    static func format(_ content: String, path: String, startLine: Int, lineCount: Int, cap: OutputCap = .standard) -> ToolResult {
        let lines = content.lines
        guard !lines.isEmpty else {
            let text = startLine > 1 ? "\(path) has no lines at or after line \(startLine)." : "\(path) is empty."
            return ToolResult(text: text, display: nil)
        }
        let (kept, dropped) = cap.fit(lines, maxLines: lineCount)
        let lastLine = startLine + kept.count - 1
        let totalLines = startLine - 1 + lines.count
        var text = "\(path), lines \(startLine)–\(lastLine) of \(totalLines):\n" + kept.joined(separator: "\n")
        if dropped > 0 {
            text += "\n[truncated: \(dropped) more lines. Call read_file with startLine: \(lastLine + 1) to continue.]"
        }
        let summary =
            dropped > 0
            ? "Read lines \(startLine)–\(lastLine) of \(totalLines) (truncated)"
            : "Read lines \(startLine)–\(lastLine) of \(totalLines)"
        return ToolResult(text: text, display: [.content(.text(summary))])
    }
}
